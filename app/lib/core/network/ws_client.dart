import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../constants/app_constants.dart';
import '../storage/server_config.dart';
import '../storage/token_storage.dart';
import 'dio_client.dart';

/// WebSocket 连接状态
enum WsStatus { disconnected, connecting, connected, reconnecting }

/// WebSocket 事件回调
typedef WsEventHandler = void Function(Map<String, dynamic> data);

/// WebSocket 客户端 — 对齐 docs/api/websocket-protocol.md
/// 功能：连接/认证/心跳/重连/事件分发/半开连接自愈
class WsClient {
  final TokenStorage _tokenStorage;
  WebSocketChannel? _channel;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;

  int _reconnectAttempts = 0;
  bool _manualClose = false;
  WsStatus _status = WsStatus.disconnected;
  final Random _random = Random();

  /// 最近一次收到服务端数据的时间（心跳 ack/任意事件都刷新）。
  /// 半开连接检测的基准：写 socket 成功 ≠ 连接存活（NAT 超时/网络切换后
  /// TCP 假活，本端写入缓冲区恒成功，onDone/onError 可能数分钟不触发），
  /// 必须以"服务端是否还回话"为准
  DateTime _lastServerActivityAt = DateTime.now();

  /// 曾成功连接过（用于区分首连与断线重连）
  bool _wasEverConnected = false;

  /// 事件订阅：event name -> handlers
  final Map<String, Set<WsEventHandler>> _handlers = {};

  /// 状态变更回调
  void Function(WsStatus)? onStatusChange;

  /// 断线后重连成功回调（供上层补拉掉线期间的消息/状态）
  void Function()? onReconnected;

  WsClient(this._tokenStorage);

  WsStatus get status => _status;

  /// 是否已连接（可发送消息）
  bool get isConnected => _status == WsStatus.connected;

  void _setStatus(WsStatus s) {
    _status = s;
    onStatusChange?.call(s);
  }

  /// 连接 WebSocket
  Future<void> connect() async {
    if (_status == WsStatus.connecting || _status == WsStatus.connected) {
      return;
    }
    // 连接前确保 token 未临期/过期：WS 不走 Dio 拦截器，过期 token
    // 只会陷入"握手被 401 拒绝 → 退避重连 → 再失败"死循环
    await _ensureFreshToken();

    final token = _tokenStorage.accessToken;
    if (token == null || token.isEmpty) {
      _setStatus(WsStatus.disconnected);
      return;
    }

    _manualClose = false;
    _setStatus(WsStatus.connecting);

    try {
      // 通过 query 携带 token 进行连接认证
      final uri = Uri.parse(
        '${ServerConfig.instance.wsBaseUrl}?token=$token',
      );
      _channel = WebSocketChannel.connect(uri);
      // 10s 连接超时：网络黑洞时 ready 可能长时间 pending（TCP 层
      // 超时长达数十秒），期间状态卡 connecting——心跳停发、
      // checkLiveness 又跳过 connecting 态，连接死循环无法自愈。
      // 超时后主动关闭并走重连退避，保证 WS 通路始终有出路
      await _channel!.ready.timeout(const Duration(seconds: 10));

      _setStatus(WsStatus.connected);
      _reconnectAttempts = 0;
      _lastServerActivityAt = DateTime.now();
      final isReconnect = _wasEverConnected;
      _wasEverConnected = true;
      _startHeartbeat();
      _listenMessages();
      // 断线重连成功：通知上层补拉掉线期间漏掉的消息（HTTP 兜底）。
      // 用事件多播（会话列表 + 各聊天页都需要补拉），单播回调仅作兼容保留
      if (isReconnect) {
        onReconnected?.call();
        _dispatch('ws.reconnected', {});
      }
    } catch (e) {
      // 清理残留的 pending channel（超时后若底层稍后 ready 也不会泄漏）。
      // 必须非阻塞（见 _abandonChannel 注释）
      _abandonChannel();
      _setStatus(WsStatus.disconnected);
      _scheduleReconnect();
    }
  }

  /// 连接前 token 预检：临期（≤90s）/已过期先主动刷新。
  /// 刷新失败不阻断连接——仍用旧 token 试连，由服务端裁决
  Future<void> _ensureFreshToken() async {
    final token = _tokenStorage.accessToken;
    if (token == null || token.isEmpty) return;
    final exp = _jwtExp(token);
    // 非 JWT / 解析失败：交给服务端校验（后端签发的是标准 JWT，
    // 解析失败通常意味着旧版本 token 或异常数据，不预判）
    if (exp == null) return;
    final remaining = exp - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (remaining > 90) return;
    await refreshAccessToken(_tokenStorage);
  }

  /// 解析 JWT payload 中的 exp（Unix 秒）。仅做临期预判，
  /// 不验签（真实验权仍在服务端）；解析失败返回 null
  int? _jwtExp(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    final payload = parts[1];
    if (payload.isEmpty) return null;
    try {
      // JWT 的 base64url 编码不带 padding，需补齐才能 decode
      final normalized = payload + '=' * ((4 - payload.length % 4) % 4);
      final json = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (json is Map<String, dynamic>) {
        final exp = json['exp'];
        if (exp is num) return exp.toInt();
      }
    } catch (_) {}
    return null;
  }

  /// 放弃并清理当前 channel（非阻塞）。
  /// 不能 await sink.close()：握手被服务端拒绝（token 过期 401）等异常态下
  /// close 握手可能永不完成，await 会把调用方永久卡死——connect() 的
  /// catch 块一旦卡死，状态停在 connecting，状态守卫将挡死所有后续
  /// 连接请求，WS 通路彻底死亡且无法自愈（2026-08-26 修复）。
  /// close 的结果无关紧要：引用已置空，底层 socket 由 GC/Dart runtime 回收
  void _abandonChannel() {
    _heartbeatTimer?.cancel();
    final ch = _channel;
    _channel = null;
    if (ch == null) return;
    try {
      unawaited(ch.sink.close().catchError((_) {}));
    } catch (_) {}
  }

  /// 连接活性检查（app 回前台时调用）：
  /// 后台被系统省电冻结期间心跳定时器停摆、连接可能已死，
  /// 回前台立即检测并自愈，而不是等下个心跳周期才发现
  void checkLiveness() {
    if (_status == WsStatus.connected) {
      if (_isSilenceTimeout()) {
        _forceReconnect();
      }
    } else if (_status != WsStatus.connecting) {
      // 未连接（后台冻结时重连定时器也停了）→ 立即发起连接
      _reconnectTimer?.cancel();
      unawaited(connect());
    }
  }

  /// 服务端静默是否超时（超过 2.5 个心跳周期没有任何下行数据）
  bool _isSilenceTimeout() =>
      DateTime.now().difference(_lastServerActivityAt) >
      const Duration(milliseconds: AppConstants.wsSilenceTimeoutMs);

  /// 强制断开并立即重连（半开连接自愈）
  void _forceReconnect() {
    _abandonChannel();
    _setStatus(WsStatus.disconnected);
    _scheduleReconnect();
  }

  /// 监听服务端消息并分发
  void _listenMessages() {
    _channel?.stream.listen(
      (data) {
        // 任何下行数据都证明连接活着（心跳 ack / 业务事件均刷新）
        _lastServerActivityAt = DateTime.now();
        try {
          final json = jsonDecode(data as String) as Map<String, dynamic>;
          final event = json['event'] as String?;
          final payload = (json['data'] as Map<String, dynamic>?) ?? {};
          if (event != null) {
            _dispatch(event, payload);
          }
        } catch (_) {
          // 忽略非 JSON 帧
        }
      },
      onError: (Object _) {
        _setStatus(WsStatus.disconnected);
        _scheduleReconnect();
      },
      onDone: () {
        _setStatus(WsStatus.disconnected);
        if (!_manualClose) _scheduleReconnect();
      },
      cancelOnError: true,
    );
  }

  /// 分发事件给订阅者
  void _dispatch(String event, Map<String, dynamic> data) {
    final handlers = _handlers[event];
    if (handlers != null) {
      for (final h in Set<WsEventHandler>.from(handlers)) {
        try {
          h(data);
        } catch (_) {}
      }
    }
    // 通配符 '*' 订阅所有事件
    final wildcard = _handlers['*'];
    if (wildcard != null) {
      for (final h in Set<WsEventHandler>.from(wildcard)) {
        try {
          h({'event': event, ...data});
        } catch (_) {}
      }
    }
  }

  /// 订阅事件
  void on(String event, WsEventHandler handler) {
    _handlers.putIfAbsent(event, () => <WsEventHandler>{}).add(handler);
  }

  /// 取消订阅
  void off(String event, WsEventHandler handler) {
    _handlers[event]?.remove(handler);
  }

  /// 发送事件给服务端
  /// 返回 false 表示当前未连接，消息未能发出（调用方可据此提示/重试）
  bool send(String event, [Map<String, dynamic>? data]) {
    if (_channel == null || _status != WsStatus.connected) return false;
    final frame = jsonEncode({
      'event': event,
      'data': data ?? {},
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    _channel!.sink.add(frame);
    return true;
  }

  /// 启动心跳（20s 周期 + 半开连接检测）
  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      Duration(seconds: AppConstants.wsHeartbeatInterval),
      (_) {
        // 半开连接检测：静默超时说明连接已死（本地 sink 写入恒"成功"但
        // 服务端早已收不到，典型场景：网络切换/NAT 超时/后台省电断网），
        // 主动断开立即重连，而不是傻等永远不会来的 onDone
        if (_isSilenceTimeout()) {
          _forceReconnect();
          return;
        }
        // 心跳发送失败：状态已漂移（连接实际死亡但 onDone 未触发），
        // 立即重连而不是傻等静默超时——半开死连接期间所有信令
        // （来电/消息）都会丢失
        if (!send('heartbeat')) {
          _forceReconnect();
        }
      },
    );
  }

  /// 调度重连（指数退避 1/2/4/8/16/30s + 随机抖动，最长约 31 秒）
  void _scheduleReconnect() {
    _heartbeatTimer?.cancel();
    if (_manualClose) return;
    _reconnectAttempts++;
    // 指数退避：2^(n-1)，封顶 30s；加 0~1s 抖动避免大量客户端同时重连打爆服务端
    final exp = 1 << (_reconnectAttempts - 1);
    final base = exp > 30 ? 30 : exp;
    final jitter = _random.nextDouble(); // 0~1 秒抖动
    final delay = base + jitter;
    _setStatus(WsStatus.reconnecting);
    _reconnectTimer?.cancel();
    _reconnectTimer =
        Timer(Duration(milliseconds: (delay * 1000).round()), () => connect());
  }

  /// 主动关闭（登出时调用）。
  /// 非阻塞：连接处于异常态时 close 握手可能永不完成，
  /// await 会把登出流程/Provider dispose 永久卡死（同 _abandonChannel）
  Future<void> close() async {
    _manualClose = true;
    _wasEverConnected = false;
    _reconnectTimer?.cancel();
    _abandonChannel();
    _setStatus(WsStatus.disconnected);
  }
}

/// WebSocket Provider（全局单例）
final wsClientProvider = Provider<WsClient>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);
  final client = WsClient(tokenStorage);
  ref.onDispose(() => client.close());
  return client;
});
