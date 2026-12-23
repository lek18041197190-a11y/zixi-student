import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/navigation/root_navigator_key.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/notification/notification_service.dart';
import '../../../core/storage/server_config.dart';
import '../../../shared/api/zixi_api.dart';
import '../../auth/providers/auth_provider.dart';
import '../pages/call_page.dart';
import '../widgets/call_rating_modal.dart';
import '../widgets/whiteboard_layer.dart' show kWbTopicState;

// ============================================================
// 一对一通话控制器（学生端） — 对齐 H5 src/stores/call.ts 状态机
// REST /zixi/calls 发起 + WS call.* 信令 + 独立 LiveKit 房间
// 学生↔老师双向；家长不参与（服务端校验）
// ============================================================

/// 通话类型
class CallType {
  CallType._();
  static const int audio = 1; // 语音通话
  static const int video = 2; // 视频通话
}

/// 通话阶段（客户端状态机）
/// calling  : 主叫已发起，等待对方接听
/// ringing  : 被叫收到来电，等待本人接听/拒绝
/// connecting: 被叫已按接听，等待接通回执
/// active   : 通话中（计时）
/// ended    : 已结束（展示结束原因后自动关闭）
enum CallPhase { idle, calling, ringing, connecting, active, ended }

/// 通话对方（或主叫）用户摘要
class CallPeer {
  final int userId;
  final String name;
  final String avatarUrl;

  const CallPeer({required this.userId, this.name = '', this.avatarUrl = ''});

  factory CallPeer.fromJson(Map<String, dynamic> json) => CallPeer(
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        name: json['name'] as String? ?? '',
        avatarUrl: json['avatar_url'] as String? ?? '',
      );
}

/// 待评分请求（接通且 duration>0 的通话结束后触发，仅学生）
class PendingRating {
  final int callId;
  final String peerName;

  const PendingRating({required this.callId, required this.peerName});
}

/// 通话状态（CallController 持有）
class CallState {
  final CallPhase phase;
  final bool outgoing; // 我是主叫
  final int callId;
  final int conversationId;
  final int type; // 1语音 2视频
  final CallPeer peer; // 对方（主叫视角=被叫，被叫视角=主叫）
  final String context; // 呼叫附言（一句话问题，来电卡片展示）
  final String endReason; // 结束原因文案（ended 阶段展示）
  final int acceptedAt; // 接通计时锚点（毫秒；主叫=call.accepted，被叫=call.accept.ack）
  final int elapsedSeconds; // 通话计时（active 阶段按锚点每秒刷新）
  final bool micEnabled;
  final bool camEnabled;
  final bool whiteboardOpen; // 白板开关（本地/远端 wb-state 共同驱动）
  final VideoTrack? remoteVideoTrack; // 远端视频轨（屏幕共享优先于摄像头）
  final VideoTrack? localVideoTrack; // 本地摄像头轨（画中画预览）
  final Room? room; // LiveKit Room（白板 DataChannel 用）
  final int roomVersion; // 轨道/参与者变更计数（驱动视频视图重建）
  final PendingRating? pendingRating; // 通话结束后待评分

  const CallState({
    this.phase = CallPhase.idle,
    this.outgoing = true,
    this.callId = 0,
    this.conversationId = 0,
    this.type = CallType.audio,
    this.peer = const CallPeer(userId: 0),
    this.context = '',
    this.endReason = '',
    this.acceptedAt = 0,
    this.elapsedSeconds = 0,
    this.micEnabled = true,
    this.camEnabled = false,
    this.whiteboardOpen = false,
    this.remoteVideoTrack,
    this.localVideoTrack,
    this.room,
    this.roomVersion = 0,
    this.pendingRating,
  });

  bool get isVideo => type == CallType.video;
  bool get inCall =>
      phase == CallPhase.calling ||
      phase == CallPhase.ringing ||
      phase == CallPhase.connecting ||
      phase == CallPhase.active;

  CallState copyWith({
    CallPhase? phase,
    bool? outgoing,
    int? callId,
    int? conversationId,
    int? type,
    CallPeer? peer,
    String? context,
    String? endReason,
    int? acceptedAt,
    int? elapsedSeconds,
    bool? micEnabled,
    bool? camEnabled,
    bool? whiteboardOpen,
    VideoTrack? remoteVideoTrack,
    VideoTrack? localVideoTrack,
    Room? room,
    bool clearRoom = false,
    bool clearTracks = false,
    bool clearRemoteTrack = false,
    bool clearLocalTrack = false,
    int? roomVersion,
    PendingRating? pendingRating,
    bool clearRating = false,
  }) {
    return CallState(
      phase: phase ?? this.phase,
      outgoing: outgoing ?? this.outgoing,
      callId: callId ?? this.callId,
      conversationId: conversationId ?? this.conversationId,
      type: type ?? this.type,
      peer: peer ?? this.peer,
      context: context ?? this.context,
      endReason: endReason ?? this.endReason,
      acceptedAt: acceptedAt ?? this.acceptedAt,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      micEnabled: micEnabled ?? this.micEnabled,
      camEnabled: camEnabled ?? this.camEnabled,
      whiteboardOpen: whiteboardOpen ?? this.whiteboardOpen,
      remoteVideoTrack:
          clearTracks || clearRemoteTrack ? null : (remoteVideoTrack ?? this.remoteVideoTrack),
      localVideoTrack:
          clearTracks || clearLocalTrack ? null : (localVideoTrack ?? this.localVideoTrack),
      room: clearRoom ? null : (room ?? this.room),
      roomVersion: roomVersion ?? this.roomVersion,
      pendingRating:
          clearRating ? null : (pendingRating ?? this.pendingRating),
    );
  }
}

/// 秒数 → "mm:ss"
String fmtDur(int sec) {
  final m = sec ~/ 60;
  final s = sec % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// 一对一通话控制器 — 全局单例（home 页挂载后常驻，页面关闭不销毁）
///
/// 职责：
/// - WS 通话信令（call.invited/accept.ack/accepted/rejected/cancelled/ended）
/// - LiveKit Room 连接/轨道发布（麦克风始终开、视频通话开摄像头 640x360@15）
/// - 来电铃声（原生通道）/来电通知/拉前台、通话计时、远端视频轨重算
/// - 通话页路由跳转（root navigator 全屏）、结束后学生评分弹层
class CallController extends Notifier<CallState> {
  late final WsClient _ws;

  /// 已注册的 WS 事件处理器（init 注册 / hostDisposed 注销）
  final Map<String, WsEventHandler> _handlers = {};
  bool _inited = false;

  /// 通话页是否已打开（防重复 push；页面 initState/dispose 回写）
  bool _pageOpen = false;

  Room? _room;
  Timer? _durationTimer;
  Timer? _endTimer;
  Timer? _syncTimer; // 远端视频轨 2s 兜底重算
  Timer? _connectWatchdog; // connecting 看门狗
  PendingRating? _ratingReq; // 本次通话结束后的待评分请求
  bool _cameraFront = true; // 当前摄像头朝向（翻转用）

  @override
  CallState build() {
    _ws = ref.read(wsClientProvider);
    ref.onDispose(_releaseAll);
    return const CallState();
  }

  // ============ App 级挂载（home_page initState 调用；幂等） ============

  void init() {
    if (_inited) return;
    _inited = true;
    _handlers['call.invited'] = _onInvited;
    _handlers['call.accept.ack'] = _onAcceptAck;
    _handlers['call.accepted'] = _onAccepted;
    _handlers['call.rejected'] = _onRejected;
    _handlers['call.cancelled'] = _onCancelled;
    _handlers['call.ended'] = _onEnded;
    // WS 断线重连成功：服务端在掉线时已结束本端通话，call.ended 随旧
    // 连接丢失。本地若仍停留在 ringing/connecting/active，后续来电会被
    // inCall 守卫吞掉——立即清理僵尸状态
    _handlers['ws.reconnected'] = _onWsReconnected;
    _handlers.forEach((e, h) => _ws.on(e, h));
  }

  /// 框架页销毁（home_page dispose 调用；登出回登录页时释放信令与媒体）
  void hostDisposed() {
    if (!_inited) return;
    _inited = false;
    _handlers.forEach((e, h) => _ws.off(e, h));
    _handlers.clear();
    _releaseAll();
    state = const CallState();
  }

  void _releaseAll() {
    _stopRing();
    _cancelTimers();
    _teardownMedia();
    _ratingReq = null;
    _pageOpen = false;
  }

  // ============ 主叫流程 ============

  /// 发起呼叫（TeacherPicker 卡片调用）。
  /// REST 先建呼叫记录（忙线/师生关系校验在服务端），返回 LiveKit 连接
  /// 信息后主叫先入房发布轨道，对方接通即媒体可用
  Future<bool> startCall(int calleeId, int type, String fallbackName,
      {String context = ''}) async {
    if (state.inCall) {
      _toast('当前有通话进行中');
      return false;
    }
    // 拨打前请求运行时权限：麦克风必需；视频另请摄像头
    // （摄像头被拒不阻断——媒体开启失败时自动降级为语音通话）
    if (!await _requestMicPermission()) {
      _toast('未授权麦克风，无法发起通话');
      return false;
    }
    if (type == CallType.video) {
      await _requestCamPermission();
    }
    final (res, err) =
        await initiateCall(ref.read(dioProvider), calleeId, type, context: context);
    if (res == null) {
      _toast((err != null && err.isNotEmpty) ? err : '呼叫失败，请稍后重试');
      return false;
    }
    final finalType = res.type == 0 ? type : res.type;
    _cancelEndTimer();
    state = CallState(
      phase: CallPhase.calling,
      outgoing: true,
      callId: res.callId,
      conversationId: res.conversationId,
      type: finalType,
      peer: res.callee.userId != 0
          ? CallPeer(
              userId: res.callee.userId,
              name: res.callee.name,
              avatarUrl: res.callee.avatarUrl ?? '')
          : CallPeer(userId: calleeId, name: fallbackName),
    );
    _openCallPage();
    if (res.livekitToken.isEmpty) {
      _endLocal('通话连接失败，请检查网络');
      return true;
    }
    // 主叫先进房发布轨道，对方接通后媒体立即可用
    unawaited(_connectMedia(res.livekitUrl, res.livekitToken, finalType));
    return true;
  }

  /// 主叫取消（等待页挂断按钮）
  void cancelOutgoing() {
    if (state.phase != CallPhase.calling || !state.outgoing) return;
    _ws.send('call.cancel', {'call_id': state.callId});
    _endLocal('');
  }

  // ============ 被叫流程 ============

  /// call.invited：收到来电（已有通话时忽略——多端重复推送防护）
  void _onInvited(Map<String, dynamic> d) {
    final callId = (d['call_id'] as num?)?.toInt() ?? 0;
    if (callId == 0) return;
    if (state.inCall) {
      // 页面在场才是真实通话进行中；页面已销毁但 phase 仍卡在
      // calling/active（上次异常断链未收到 call.ended 等）是状态残留，
      // 不复位会永远吞掉后续所有来电
      if (_pageOpen) return;
      _endLocal('');
    }
    final caller = d['caller'] as Map<String, dynamic>?;
    if (caller == null) return;
    _cancelEndTimer();
    _stopRing();
    NotificationService.instance.cancelIncomingCall();
    state = CallState(
      phase: CallPhase.ringing,
      outgoing: false,
      callId: callId,
      conversationId: (d['conversation_id'] as num?)?.toInt() ?? 0,
      type: (d['type'] as num?)?.toInt() ?? CallType.video,
      peer: CallPeer.fromJson(caller),
      context: d['context'] as String? ?? '',
    );
    _openCallPage();
    // 后台时拉前台显示接听页（悬浮窗权限未授权静默降级）+ 弹来电通知
    if (NotificationService.instance.isAppInBackground) {
      unawaited(NotificationService.instance.bringToFront());
    }
    unawaited(NotificationService.instance.onIncomingCall(
      title: state.peer.name,
      body: state.isVideo ? '邀请你进行视频通话' : '邀请你进行语音通话',
    ));
    // 原生铃声 + 循环震动（通道失败静默：无应用内铃声资源可回退）
    unawaited(_SystemRingtone.start());
  }

  /// 被叫接听（来电页绿色按钮）。
  /// 先请求麦克风权限再确认接听：顺序颠倒会让主叫先开始计时而本端
  /// 还停在权限弹窗上，双方状态错位
  Future<void> accept() async {
    if (state.phase != CallPhase.ringing || state.callId == 0) return;
    _stopRing();
    NotificationService.instance.cancelIncomingCall();
    if (!await _requestMicPermission()) {
      _endLocal('麦克风权限被拒绝，无法接听');
      return;
    }
    if (state.phase != CallPhase.ringing) return; // 权限弹窗期间通话已结束
    state = state.copyWith(phase: CallPhase.connecting);
    _startConnectWatchdog();
    if (!_ws.send('call.accept', {'call_id': state.callId})) {
      _endLocal('网络不可用，请稍后重试');
    }
  }

  /// 被叫拒绝（来电页红色按钮）
  void reject() {
    if (state.phase != CallPhase.ringing) return;
    _stopRing();
    NotificationService.instance.cancelIncomingCall();
    _ws.send('call.reject', {'call_id': state.callId});
    _endLocal('');
  }

  /// call.accept.ack：被叫接通回执（含 LiveKit 连接信息）。
  /// 计时锚点直接取 ack（服务端接通时刻）：call.accepted 仅广播给主叫，
  /// 被叫若等 accepted 补锚点会永远停在 00:00
  void _onAcceptAck(Map<String, dynamic> d) {
    final callId = (d['call_id'] as num?)?.toInt() ?? 0;
    if (callId == 0 || callId != state.callId || state.outgoing) return;
    if (state.phase != CallPhase.ringing &&
        state.phase != CallPhase.connecting) {
      return;
    }
    _cancelConnectWatchdog();
    state = state.copyWith(
      phase: CallPhase.active,
      acceptedAt: DateTime.now().millisecondsSinceEpoch,
      elapsedSeconds: 0,
      micEnabled: true,
      camEnabled: false,
    );
    _startDurationTimer();
    unawaited(_connectMedia(
      d['livekit_url'] as String? ?? '',
      d['livekit_token'] as String? ?? '',
      state.type,
    ));
  }

  /// call.accepted：通话已接通
  /// - 主叫端：calling → active（计时锚点=此刻）
  /// - 被叫端：ack 未先到时补计时锚点（兜底）
  void _onAccepted(Map<String, dynamic> d) {
    final callId = (d['call_id'] as num?)?.toInt() ?? 0;
    if (callId == 0 || callId != state.callId) return;
    if (state.outgoing) {
      if (state.phase == CallPhase.calling) {
        _stopRing();
        NotificationService.instance.cancelIncomingCall();
        state = state.copyWith(
          phase: CallPhase.active,
          acceptedAt: DateTime.now().millisecondsSinceEpoch,
          elapsedSeconds: 0,
        );
        _startDurationTimer();
      }
    } else if (state.phase == CallPhase.active && state.acceptedAt == 0) {
      state = state.copyWith(acceptedAt: DateTime.now().millisecondsSinceEpoch);
      _startDurationTimer();
    }
  }

  // ============ 结束流程 ============

  /// call.rejected：对方已拒绝（主叫）
  void _onRejected(Map<String, dynamic> d) {
    final callId = (d['call_id'] as num?)?.toInt() ?? 0;
    if (callId == 0 || !state.outgoing || callId != state.callId) return;
    _endLocal('对方已拒绝');
    _toast('对方已拒绝');
  }

  /// call.cancelled：对方已取消（被叫来电消失）
  void _onCancelled(Map<String, dynamic> d) {
    final callId = (d['call_id'] as num?)?.toInt() ?? 0;
    if (callId == 0 || state.outgoing || callId != state.callId) return;
    if (state.phase != CallPhase.ringing) return;
    _stopRing();
    NotificationService.instance.cancelIncomingCall();
    _cancelTimers();
    _teardownMedia();
    state = const CallState(); // 立即复位（通话页随 idle 自动关闭）
    _toast('对方已取消');
  }

  /// call.ended：通话结束（挂断/超时/掉线）
  void _onEnded(Map<String, dynamic> d) {
    final callId = (d['call_id'] as num?)?.toInt() ?? 0;
    final curId = state.callId;
    if (callId == 0 || curId == 0 || callId != curId) return;
    if (state.phase == CallPhase.ended || state.phase == CallPhase.idle) return;
    final reason = d['reason'] as String? ?? '';
    final duration = (d['duration'] as num?)?.toInt() ?? 0;
    String text;
    if (reason == 'timeout') {
      text = '对方未接听';
    } else if (reason == 'offline') {
      text = '对方已离线，通话结束';
    } else if (duration > 0) {
      text = '通话已结束 · ${fmtDur(duration)}';
    } else {
      text = '通话已结束';
    }
    // 接通且有时长的通话 → 学生身份弹评分层（服务端校验仅接通可评）
    final peerName = state.peer.name;
    if (duration > 0 && callId > 0 && _isStudent()) {
      _ratingReq = PendingRating(callId: callId, peerName: peerName);
    }
    _endLocal(text);
    _toast(text);
  }

  /// ws.reconnected：断线重连成功（详见 init 内注释）
  void _onWsReconnected(Map<String, dynamic> d) {
    if (!state.inCall) return;
    _endLocal('网络中断，通话已结束');
  }

  /// 任一阶段挂断（通话页红色按钮：calling→取消 / ringing→拒绝 / 其余→挂断）
  void hangup() {
    switch (state.phase) {
      case CallPhase.calling:
        cancelOutgoing();
        return;
      case CallPhase.ringing:
        reject();
        return;
      case CallPhase.connecting:
      case CallPhase.active:
        _ws.send('call.hangup', {'call_id': state.callId});
        _endLocal('');
        return;
      default:
        return;
    }
  }

  /// 本地结束：停止铃声/计时/断开媒体，进入 ended（短暂展示原因后回 idle）。
  /// 1.6s 后复位；复位后若有待评分请求则弹出评分层
  void _endLocal(String reason) {
    _stopRing();
    _cancelTimers();
    _teardownMedia();
    state = state.copyWith(
      phase: CallPhase.ended,
      endReason: reason.isEmpty ? '通话已结束' : reason,
      clearRoom: true,
      clearTracks: true,
      whiteboardOpen: false,
      roomVersion: state.roomVersion + 1,
    );
    _endTimer = Timer(const Duration(milliseconds: 1600), () {
      _endTimer = null;
      if (state.phase == CallPhase.ended) {
        state = const CallState();
      }
      final req = _ratingReq;
      _ratingReq = null;
      // 期间已有新通话进入：本次评分作废（避免弹层盖住接听页）
      if (req != null && !state.inCall) {
        state = state.copyWith(pendingRating: req);
        unawaited(_showRatingDialog());
      }
    });
  }

  void _cancelTimers() {
    _durationTimer?.cancel();
    _durationTimer = null;
    _endTimer?.cancel();
    _endTimer = null;
    _connectWatchdog?.cancel();
    _connectWatchdog = null;
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  void _cancelEndTimer() {
    _endTimer?.cancel();
    _endTimer = null;
  }

  void _cancelConnectWatchdog() {
    _connectWatchdog?.cancel();
    _connectWatchdog = null;
  }

  /// 接听后连接看门狗：connecting 超过 20s 未进入 active/ended 视为失败。
  /// 防两层坑：call.accept.ack 因网络丢失时 state 永卡 connecting，
  /// 后续来电全被 inCall 守卫吞掉
  void _startConnectWatchdog() {
    _connectWatchdog?.cancel();
    _connectWatchdog = Timer(const Duration(seconds: 20), () {
      if (state.phase == CallPhase.connecting) {
        _ws.send('call.hangup', {'call_id': state.callId});
        _endLocal('连接超时，请检查网络');
      }
    });
  }

  // ============ 通话中控制 ============

  /// 切换麦克风
  Future<void> toggleMic() async {
    final room = _room;
    if (room == null || state.phase != CallPhase.active) return;
    final next = !state.micEnabled;
    try {
      await room.localParticipant?.setMicrophoneEnabled(next);
      state = state.copyWith(micEnabled: next);
    } catch (_) {
      _toast('麦克风切换失败');
    }
  }

  /// 切换摄像头（仅视频通话）
  Future<void> toggleCam() async {
    final room = _room;
    if (room == null || state.phase != CallPhase.active || !state.isVideo) {
      return;
    }
    final next = !state.camEnabled;
    try {
      await room.localParticipant?.setCameraEnabled(next);
      state = state.copyWith(camEnabled: next);
      _syncLocalVideo();
    } catch (_) {
      _toast('摄像头切换失败');
    }
  }

  /// 翻转摄像头（独立按钮；多摄设备按 facingMode 重新采集——与 H5
  /// flipCam 的 user/environment 轮换一致，底层 restartTrack 换源）
  Future<void> flipCamera() async {
    final room = _room;
    if (room == null || !state.isVideo || !state.camEnabled) return;
    final pub = room.localParticipant?.getTrackPublicationBySource(TrackSource.camera);
    final track = pub?.track;
    if (track is! LocalVideoTrack) return;
    final next = _cameraFront ? CameraPosition.back : CameraPosition.front;
    try {
      await track.setCameraPosition(next);
      _cameraFront = !_cameraFront;
      _syncLocalVideo();
    } catch (_) {
      _toast('翻转摄像头失败，请重试');
    }
  }

  /// 白板开关（本地按钮/远端 wb-state 均走此入口）。
  /// 打开/关闭经 DataChannel 广播 wb-state，对方实时显示/隐藏白板层
  void setWhiteboardOpen(bool open) {
    if (state.whiteboardOpen == open) return;
    state = state.copyWith(whiteboardOpen: open);
    _sendWhiteboardState(open);
  }

  void _sendWhiteboardState(bool open) {
    final room = _room;
    if (room == null) return;
    final msg = <String, dynamic>{
      'uid': _myUid(room),
      'uname': '',
      'open': open,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    try {
      room.localParticipant?.publishData(
        utf8.encode(jsonEncode(msg)),
        topic: kWbTopicState,
        reliable: true,
      );
    } catch (_) {}
  }

  /// 白板权威初始态：接通后按 GET /zixi/calls/:id/whiteboard 初始化
  /// （wb-state 是即时消息，中途进房/重连收不到历史广播）
  Future<void> _initWhiteboard(int callId) async {
    try {
      final open = await getCallWhiteboard(ref.read(dioProvider), callId);
      if (open && state.callId == callId && state.inCall && !state.whiteboardOpen) {
        state = state.copyWith(whiteboardOpen: true);
      }
    } catch (_) {
      // 拉取失败按关闭处理，wb-state 仍可实时同步
    }
  }

  // ============ LiveKit 连接 ============

  /// 连接 LiveKit 房间并发布轨道（主叫/被叫共用；权限已在拨打/接听前请求）
  Future<void> _connectMedia(String url, String token, int type) async {
    final callId = state.callId;
    if (token.isEmpty) {
      _toast('通话连接失败，请检查网络');
      _endLocal('');
      return;
    }
    try {
      final room = Room(
        roomOptions: const RoomOptions(
          adaptiveStream: true, // 按可见渲染器实际尺寸收流
          dynacast: true,
        ),
      );
      _attachRoomEvents(room, callId);
      _room = room;
      state = state.copyWith(
        room: room,
        clearTracks: true,
        whiteboardOpen: false,
        roomVersion: state.roomVersion + 1,
      );
      // 30s 连接超时兜底：LiveKit 服务器不可达时 room.connect 可能
      // 长时间 pending 不抛错，state 卡住会吞掉后续所有通话
      await room
          .connect(_normalizeLiveKitUrl(url), token, connectOptions: _connectOptions)
          .timeout(const Duration(seconds: 30));
      if (state.callId != callId || !state.inCall) {
        room.disconnect(); // 通话已结束/更换：丢弃本次连接
        return;
      }
      await room.localParticipant?.setMicrophoneEnabled(true);
      state = state.copyWith(micEnabled: true);
      if (type == CallType.video) {
        try {
          // 640x360@15 前置摄像头（对齐 H5 connectMedia）
          await room.localParticipant?.setCameraEnabled(
            true,
            cameraCaptureOptions: const CameraCaptureOptions(
              params: VideoParametersPresets.h360_169,
              maxFrameRate: 15,
              cameraPosition: CameraPosition.front,
            ),
          );
          _cameraFront = true;
          state = state.copyWith(camEnabled: true);
        } catch (_) {
          _toast('摄像头开启失败，已转为语音通话');
          state = state.copyWith(camEnabled: false);
        }
      }
      _syncLocalVideo();
      _syncRemoteVideo(callId);
      // 兜底重算：覆盖轨道事件竞态（pub.track 晚于事件到达等）
      _syncTimer?.cancel();
      _syncTimer = Timer.periodic(
          const Duration(seconds: 2), (_) => _syncRemoteVideo(callId));
      unawaited(_initWhiteboard(callId));
    } catch (e) {
      debugPrint('[Call] LiveKit 连接失败: $e');
      if (state.callId == callId && state.inCall) {
        _toast('通话连接失败，请检查网络');
        _endLocal('');
      }
    }
  }

  /// 通话/会议连接用的 ConnectOptions（对齐教师端基线：NAT VPS 下 TCP ICE
  /// 较慢，连接等待放宽到 25 秒，避免 connect() 在 ICE 完成前抛错触发全量重连）
  static const ConnectOptions _connectOptions = ConnectOptions(
    autoSubscribe: true, // 1对1 房间仅双方：自动订阅全部轨道
    timeouts: Timeouts(
      connection: Duration(seconds: 25),
      debounce: Duration(milliseconds: 20),
      publish: Duration(seconds: 10),
      subscribe: Duration(seconds: 10),
      peerConnection: Duration(seconds: 25),
      iceRestart: Duration(seconds: 25),
    ),
  );

  void _attachRoomEvents(Room room, int callId) {
    void recalc() => _syncRemoteVideo(callId);
    // 远端视频轨状态统一重算（对齐 H5：vendor unpublish 只发
    // TrackUnpublished 且已把 pub 从列表删除，不做重算会停在已死画面）
    room.events.on<TrackSubscribedEvent>((e) {
      // 音频轨由 SDK 自动播放，仅视频轨需要重算渲染源
      if (e.track.kind == TrackType.VIDEO) recalc();
    });
    room.events.on<TrackPublishedEvent>((_) => recalc());
    room.events.on<TrackUnpublishedEvent>((_) => recalc());
    room.events.on<TrackUnsubscribedEvent>((e) {
      if (e.track.kind == TrackType.VIDEO) recalc();
    });
    room.events.on<TrackMutedEvent>((_) => recalc());
    room.events.on<TrackUnmutedEvent>((_) => recalc());
    room.events.on<ParticipantConnectedEvent>((_) => recalc());
    room.events.on<ParticipantDisconnectedEvent>((_) {
      // 对方离开：清空远端视频
      if (state.callId == callId && state.inCall) {
        state = state.copyWith(
            clearRemoteTrack: true, roomVersion: state.roomVersion + 1);
      }
    });
    // 对方断网：LiveKit 自动重连失败后触发，本地先兜底结束（服务端
    // call.ended 若随后到达，_endLocal 幂等）
    room.events.on<RoomDisconnectedEvent>((_) {
      if (state.callId == callId && state.phase == CallPhase.active) {
        _endLocal('网络中断，通话已结束');
      }
    });
    // 白板开关状态（wb-state）：笔画数据由 WhiteboardLayer 自行监听
    room.events.on<DataReceivedEvent>(_onRoomData);
  }

  /// DataChannel 白板开关消息（topic=wb-state）
  void _onRoomData(DataReceivedEvent e) {
    if (e.topic != kWbTopicState) return;
    try {
      final json = jsonDecode(utf8.decode(e.data));
      if (json is Map<String, dynamic>) {
        final open = json['open'] == true;
        if (state.whiteboardOpen != open) {
          state = state.copyWith(whiteboardOpen: open);
        }
      }
    } catch (_) {}
  }

  /// 重算远端视频轨（屏幕共享优先于摄像头；1对1仅一个远端参与者）
  void _syncRemoteVideo(int callId) {
    if (state.callId != callId || !state.inCall) return;
    final room = _room;
    VideoTrack? track;
    if (room != null && room.remoteParticipants.isNotEmpty) {
      final rp = room.remoteParticipants.values.first;
      RemoteTrackPublication<RemoteVideoTrack>? pick(TrackSource src) {
        for (final pub in rp.videoTrackPublications) {
          if (pub.source == src && !pub.muted && pub.track != null) return pub;
        }
        return null;
      }

      track = pick(TrackSource.screenShareVideo)?.track ??
          pick(TrackSource.camera)?.track;
    }
    if (identical(state.remoteVideoTrack, track)) return;
    state = state.copyWith(
      remoteVideoTrack: track,
      clearRemoteTrack: track == null,
      roomVersion: state.roomVersion + 1,
    );
  }

  /// 同步本地摄像头轨（画中画预览）
  void _syncLocalVideo() {
    final lp = _room?.localParticipant;
    LocalVideoTrack? track;
    if (lp != null) {
      final pub = lp.getTrackPublicationBySource(TrackSource.camera);
      final t = pub?.track;
      if (pub != null && !pub.muted && t is LocalVideoTrack) track = t;
    }
    if (identical(state.localVideoTrack, track)) return;
    state = state.copyWith(
      localVideoTrack: track,
      clearLocalTrack: track == null,
      roomVersion: state.roomVersion + 1,
    );
  }

  /// 通话计时（锚点 acceptedAt，每秒刷新 elapsedSeconds）
  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (state.phase == CallPhase.active && state.acceptedAt > 0) {
        final sec =
            ((DateTime.now().millisecondsSinceEpoch - state.acceptedAt) ~/ 1000)
                .clamp(0, 24 * 3600);
        if (sec != state.elapsedSeconds) {
          state = state.copyWith(elapsedSeconds: sec);
        }
      }
    });
  }

  /// LiveKit url：wss:// 开头直接用，否则回退编译时配置的同域反代地址
  String _normalizeLiveKitUrl(String url) {
    if (url.startsWith('wss://')) return url;
    return ServerConfig.instance.livekitUrl;
  }

  // ============ 权限 / 铃声 / 页面协作 ============

  /// 移动端运行时（含鸿蒙；平台判断统一用 Platform.operatingSystem）
  bool get _isMobileRuntime =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || Platform.operatingSystem == 'ohos');

  Future<bool> _requestMicPermission() async {
    if (!_isMobileRuntime) return true;
    try {
      return (await Permission.microphone.request()).isGranted;
    } catch (_) {
      return true; // 权限插件异常放行，由系统自行处理
    }
  }

  Future<bool> _requestCamPermission() async {
    if (!_isMobileRuntime) return true;
    try {
      return (await Permission.camera.request()).isGranted;
    } catch (_) {
      return true;
    }
  }

  void _stopRing() {
    unawaited(_SystemRingtone.stop());
  }

  void _teardownMedia() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _connectWatchdog?.cancel();
    _connectWatchdog = null;
    _durationTimer?.cancel();
    _durationTimer = null;
    _stopRing();
    NotificationService.instance.cancelIncomingCall();
    final room = _room;
    _room = null;
    if (room != null) {
      // LiveKit 断开加 5s 超时保护：释放音频设备/轨道时可能长时间
      // 挂起，不设超时会拖住调用链，影响下一次通话
      unawaited(room.disconnect().timeout(
        const Duration(seconds: 5),
        onTimeout: () => debugPrint('[Call] disconnect 超时，放弃等待'),
      ).catchError((Object e) {
        debugPrint('[Call] disconnect 异常: $e');
      }));
    }
  }

  bool _isStudent() => ref.read(authProvider).user?.userType == 'student';

  int _myUid(Room room) {
    final identity = room.localParticipant?.identity ?? '';
    if (identity.startsWith('u-')) {
      return int.tryParse(identity.substring(2)) ?? 0;
    }
    return 0;
  }

  void _toast(String msg) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    ScaffoldMessenger.of(ctx)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
  }

  Future<void> _showRatingDialog() async {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (_) => const CallRatingModal(),
    );
  }

  /// 清空待评分（评分弹层跳过/提交后调用；跳过不再弹）
  void clearPendingRating() {
    if (state.pendingRating != null) {
      state = state.copyWith(clearRating: true);
    }
  }

  // ============ 页面协作 ============

  /// 通话页挂载（防重复 push / 供页面生命周期回写）
  void pageOpened() => _pageOpen = true;

  /// 通话页销毁
  void pageClosed() => _pageOpen = false;

  void _openCallPage() {
    // _pageOpen 与实际路由栈脱节的兜底：正常流程页面 dispose 回写 false，
    // 但 pop 动画期间 _pageOpen 仍为 true，此时新来电若只看标记会跳过
    // push——挂起中（非 inCall/ended）一律允许重新 push
    if (_pageOpen && (state.inCall || state.phase == CallPhase.ended)) {
      return;
    }
    _pageOpen = true;
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) {
      _pageOpen = false;
      return;
    }
    try {
      unawaited(Navigator.of(ctx, rootNavigator: true)
          .push(MaterialPageRoute(builder: (_) => const CallPage())));
    } catch (e) {
      debugPrint('[Call] 打开通话页失败: $e');
      _pageOpen = false;
    }
  }
}

/// 来电铃声 — MethodChannel 直驱原生 MediaPlayer（系统铃声 + 循环震动）。
/// 'start' 返回 true 表示已启动；false/异常静默（无应用内铃声资源可回退）。
/// 非 Android/鸿蒙平台调用为 no-op（通道不存在，异常已吞）。
class _SystemRingtone {
  _SystemRingtone._();

  static const MethodChannel _channel = MethodChannel('com.zixi.student/ringtone');

  static Future<bool> start() async {
    try {
      final ok = await _channel.invokeMethod<bool>('start');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}

/// 通话控制器 Provider（全局，非 autoDispose；home_page initState 挂载）
final callProvider = NotifierProvider<CallController, CallState>(CallController.new);
