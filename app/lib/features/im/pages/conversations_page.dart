import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/im_provider.dart';
import 'chat_page.dart';

/// 会话列表页（消息入口）
/// - listConversations 拉取 + WS message.new 实时更新未读/最后一条消息
/// - 点击进入 ChatPage；进入会话清零未读并上报已读（ChatPage 内处理）
/// - 入口：ConversationsPage.open(context)（后续「我的」页接线）
class ConversationsPage extends ConsumerStatefulWidget {
  const ConversationsPage({super.key});

  /// 页面入口：直接 Navigator push（不依赖路由表）
  static Future<void> open(BuildContext context) {
    return Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ConversationsPage()),
    );
  }

  @override
  ConsumerState<ConversationsPage> createState() => _ConversationsPageState();
}

class _ConversationsPageState extends ConsumerState<ConversationsPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 打开页面即挂载全局 WS 监听（幂等）：保证列表与「我的」页红点实时更新
      final im = ref.read(imProvider.notifier);
      im.attach();
      im.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(imProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('消息')),
      body: RefreshIndicator(
        onRefresh: () => ref.read(imProvider.notifier).refresh(),
        child: _buildBody(state),
      ),
    );
  }

  Widget _buildBody(ImState state) {
    if (state.loading && state.list.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.list.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 120),
          Center(
            child: Text(
              state.error ?? '暂无消息',
              style:
                  const TextStyle(color: AppTheme.text3, fontSize: 14),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      itemCount: state.list.length,
      itemBuilder: (context, index) => _buildTile(context, state.list[index]),
    );
  }

  Widget _buildTile(BuildContext context, ImConversation conv) {
    final name = conv.name;
    final isGroup = conv.isGroup;
    final unread = conv.unreadCount;
    return InkWell(
      onTap: () => _openChat(conv),
      child: Container(
        height: 72,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _buildAvatar(name, isGroup, unread),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatListTime(conv),
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.text3),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _previewText(conv),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, color: AppTheme.text3),
                        ),
                      ),
                      if (isGroup) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${conv.item.memberCount ?? 0}人',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.text3),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar(String name, bool isGroup, int unread) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: AppTheme.brandLight,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: isGroup
              ? const Icon(Icons.groups, color: AppTheme.brand, size: 24)
              : Text(
                  name.substring(0, 1),
                  style: const TextStyle(
                    color: AppTheme.brand,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
        if (unread > 0)
          Positioned(
            top: -4,
            right: -4,
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              constraints: const BoxConstraints(minWidth: 18),
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppTheme.danger,
                borderRadius: BorderRadius.all(Radius.circular(9)),
              ),
              child: Text(
                unread > 99 ? '99+' : '$unread',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _openChat(ImConversation conv) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatPage(
          conversationId: conv.id,
          // 单聊 peerId 会话列表拿不到 → 传 0，聊天页从消息历史自动推断；
          // 其他入口（老师卡片/课程表）可传入真实 peer_id
          peerId: 0,
          peerName: conv.name,
          isGroup: conv.isGroup,
        ),
      ),
    );
  }

  String _formatListTime(ImConversation conv) {
    final t = conv.sortTime;
    if (t.millisecondsSinceEpoch <= 0) return '';
    final now = DateTime.now();
    final hm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return hm;
    }
    if (t.year == now.year) return '${t.month}/${t.day} $hm';
    return '${t.year}/${t.month}/${t.day} $hm';
  }

  String _previewText(ImConversation conv) {
    final last = conv.lastMessage;
    if (last == null) return '暂无消息';
    switch (last.type) {
      case 2:
        return '[图片]';
      case 3:
        final name = last.fileName ?? '';
        return name.isNotEmpty ? '[文件] $name' : '[文件]';
      case 4:
        return last.content;
      case 5:
        return '[视频]';
      case 6:
        return '[会议录像]';
      case 7:
        return '[通话记录]';
      default:
        return last.content;
    }
  }
}
