import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../shared/api/zixi_api.dart';
import '../../auth/providers/auth_provider.dart';

// ============================================================
// 消息 IM 状态 — 学生/家长端（师生单聊可发言 + 班级群只读）
// 数据面：REST listConversations / listMessages / sendChat（zixi_api）
// 实时面：WS 'message.new' 全局单点监听 + 'message.read' 已读上报
// 对齐 H5 RoomPage.vue 聊天抽屉逻辑（L540-L640）
// ============================================================

/// 会话条目：直接复用 zixi_api.ConversationItem（避免重复建模），
/// 仅补充本地未读数与最后一条消息（/conversations 不返回未读数，
/// 由 WS message.new 本地累积；进入会话清零）
class ImConversation {
  final ConversationItem item;
  final int unreadCount;
  final ChatMessage? lastMessage;

  const ImConversation({
    required this.item,
    this.unreadCount = 0,
    this.lastMessage,
  });

  int get id => item.id;

  String get name {
    final n = (item.name ?? '').trim();
    return n.isEmpty ? '未命名会话' : n;
  }

  /// 班级群：type=2（群聊）或成员数>2（单聊固定 2 人）
  bool get isGroup => (item.type ?? 1) == 2 || (item.memberCount ?? 0) > 2;

  /// 排序时间：最后一条消息时间 > last_message_at > 纪元
  DateTime get sortTime =>
      DateTime.tryParse(lastMessage?.createdAt ?? '') ??
      DateTime.tryParse(item.lastMessageAt ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0);

  ImConversation copyWith({
    ConversationItem? item,
    int? unreadCount,
    ChatMessage? lastMessage,
  }) {
    return ImConversation(
      item: item ?? this.item,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessage: lastMessage ?? this.lastMessage,
    );
  }
}

/// 会话列表状态
class ImState {
  final List<ImConversation> list;
  final bool loading;
  final String? error;

  const ImState({this.list = const [], this.loading = false, this.error});

  /// 未读总数（「我的」页红点，见 imTotalUnreadProvider）
  int get totalUnread => list.fold(0, (sum, c) => sum + c.unreadCount);

  ImState copyWith({
    List<ImConversation>? list,
    bool? loading,
    String? error,
  }) {
    return ImState(
      list: list ?? this.list,
      loading: loading ?? this.loading,
      error: error,
    );
  }
}

/// 全局单例 Notifier：会话列表状态 + WS message.new 监听 +
/// 当前打开聊天页的注册路由（静态回调机制）
class ImNotifier extends Notifier<ImState> {
  // ===== 当前打开的聊天页注册（静态路由回调）=====
  static int _openConvId = 0;
  static void Function(ChatMessage)? _chatSink;

  /// 聊天页进入时注册当前会话：命中会话的 message.new 转发给回调并自动上报已读
  static void openChat(int conversationId, void Function(ChatMessage) onMsg) {
    _openConvId = conversationId;
    _chatSink = onMsg;
  }

  /// 聊天页退出时注销
  static void closeChat(int conversationId) {
    if (_openConvId == conversationId) {
      _openConvId = 0;
      _chatSink = null;
    }
  }

  late final WsEventHandler _newMsgHandler;
  late final WsEventHandler _reconnectHandler;
  bool _attached = false;
  Timer? _refreshDebounce;

  @override
  ImState build() => const ImState(); // 不自动挂载 WS，由 init(ref)/attach() 显式接线

  /// 全局初始化入口（供「我的」页/启动流程后续接线；重复调用幂等）。
  /// WidgetRef 场景（页面内）直接调用 ref.read(imProvider.notifier).attach()
  static void init(Ref ref) => ref.read(imProvider.notifier).attach();

  /// 挂载 WS 监听（幂等）
  void attach() {
    if (_attached) return;
    _attached = true;
    final ws = ref.read(wsClientProvider);
    _newMsgHandler = _onMessageNew;
    ws.on('message.new', _newMsgHandler);
    // 断线重连补拉：兜底掉线期间漏掉的消息/未读数
    _reconnectHandler = (_) => refresh();
    ws.on('ws.reconnected', _reconnectHandler);
  }

  /// WS message.new：payload 即 ChatMessage 字段
  void _onMessageNew(Map<String, dynamic> data) {
    final meId = ref.read(authProvider).user?.id ?? 0;
    if (meId <= 0) return; // 未登录：忽略推送
    final msg = ChatMessage.fromJson(data);
    if (msg.id <= 0 || msg.conversationId <= 0) return;
    final isSelf = msg.senderId == meId;

    final existing =
        state.list.where((c) => c.id == msg.conversationId).firstOrNull;
    // 班级群通话记录消息丢弃（列表与聊天页都不展示）
    if (existing != null && existing.isGroup && msg.type == 7) return;

    // 正打开对应聊天页：转发给页面（按 id 去重）并上报已读，不累计未读
    if (_openConvId == msg.conversationId) {
      _chatSink?.call(msg);
      _sendRead(msg.conversationId, msg.id);
    } else if (existing == null) {
      // 未知会话（新单聊/被拉入新群）：推送可能先于列表数据到达，延迟合并刷新
      _scheduleRefresh();
    }

    if (existing == null) return;
    state = state.copyWith(
      list: [
        for (final c in state.list)
          if (c.id == msg.conversationId)
            c.copyWith(
              lastMessage: msg,
              unreadCount: (!isSelf && _openConvId != msg.conversationId)
                  ? c.unreadCount + 1
                  : c.unreadCount,
            )
          else
            c,
      ]..sort(_compareNewest),
    );
  }

  /// 已读上报（客户端 → 服务端；班级群也上报，服务端记已读回执）
  void _sendRead(int conversationId, int lastMsgId) {
    if (conversationId <= 0 || lastMsgId <= 0) return;
    ref.read(wsClientProvider).send('message.read', {
      'conversation_id': conversationId,
      'last_read_msg_id': lastMsgId,
    });
  }

  static int _compareNewest(ImConversation a, ImConversation b) =>
      b.sortTime.compareTo(a.sortTime);

  /// 未知会话刷新防抖：连续多条新会话消息只触发一次列表拉取
  void _scheduleRefresh() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
      refresh();
    });
  }

  /// 拉取会话列表（保留本地已累积的未读数与最后一条消息）
  Future<void> refresh() async {
    _refreshDebounce?.cancel();
    state = state.copyWith(loading: true, error: null);
    try {
      final items = await listConversations(ref.read(dioProvider));
      final prev = {for (final c in state.list) c.id: c};
      final merged = [
        for (final it in items)
          prev.containsKey(it.id)
              ? prev[it.id]!.copyWith(item: it)
              // 新拉取的会话：用服务端 last_msg/unread_count 初始化
              // 预览与未读（WS 仅在在线期间增量推送，冷启动靠它）
              : ImConversation(
                  item: it,
                  unreadCount: it.unreadCount ?? 0,
                  lastMessage: it.serverLastPreview,
                ),
      ]..sort(_compareNewest);
      state = ImState(list: merged);
    } catch (_) {
      state = state.copyWith(loading: false, error: '加载失败，请检查网络后重试');
    }
  }

  /// 清除某会话未读数（仅本地清零）
  void clearUnread(int conversationId) {
    if (!state.list.any((c) => c.id == conversationId && c.unreadCount > 0)) {
      return;
    }
    state = state.copyWith(
      list: [
        for (final c in state.list)
          if (c.id == conversationId) c.copyWith(unreadCount: 0) else c,
      ],
    );
  }

  /// 进入会话/在会话内推进已读水位线：本地清零 + WS 上报
  void markRead(int conversationId, int lastMsgId) {
    clearUnread(conversationId);
    _sendRead(conversationId, lastMsgId);
  }
}

/// 全局会话列表 Provider（单例；init(ref) 接线前状态为空）
final imProvider = NotifierProvider<ImNotifier, ImState>(ImNotifier.new);

/// 未读总数 Provider（「我的」页红点接线用）
final imTotalUnreadProvider =
    Provider<int>((ref) => ref.watch(imProvider).totalUnread);
