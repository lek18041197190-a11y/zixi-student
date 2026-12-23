import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../../shared/models/user_model.dart';
import '../../../shared/utils/zx_date.dart';
import '../../auth/providers/auth_provider.dart';
import '../../call/pages/teacher_picker_page.dart';
import '../../im/pages/conversations_page.dart';
import '../../im/providers/im_provider.dart';

/// 我的页（首页 tab 直嵌）：头像/身份信息 + 功能入口（消息/一对一辅导/
/// 通知中心/修改密码/家庭成员/排队留言记录）+ 退出登录。
/// 未读数红点：getUnreadCount + WS 'zixi.notify' 到达自动刷新。
class MinePage extends ConsumerStatefulWidget {
  const MinePage({super.key});

  @override
  ConsumerState<MinePage> createState() => _MinePageState();
}

class _MinePageState extends ConsumerState<MinePage> {
  int _unread = 0;
  WsClient? _ws;

  @override
  void initState() {
    super.initState();
    _ws = ref.read(wsClientProvider);
    _ws!.on('zixi.notify', _onNotify);
    _refreshUnread();
  }

  @override
  void dispose() {
    _ws?.off('zixi.notify', _onNotify);
    super.dispose();
  }

  void _onNotify(Map<String, dynamic> _) => _refreshUnread();

  Future<void> _refreshUnread() async {
    try {
      final n = await getUnreadCount(ref.read(dioProvider));
      if (!mounted) return;
      setState(() => _unread = n);
    } catch (_) {
      // 静默失败：红点保持上次值
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final typeLabel = switch (user?.userType) {
      'student' => '学生',
      'parent' => '家长',
      'teacher' => '老师',
      _ => '成员',
    };
    // 家庭成员入口：家长或已加入家庭（familyId>0）的用户可见
    final showFamily =
        user != null && (user.userType == 'parent' || user.familyId > 0);
    // 一对一辅导入口：仅学生（呼叫老师家长不参与，服务端校验）
    final isStudent = user?.userType == 'student';
    final imUnread = ref.watch(imTotalUnreadProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _profileCard(user, typeLabel),
          const SizedBox(height: 12),
          _menuCard([
            if (user != null) ...[
              _tile(
                Icons.chat_bubble_outline,
                '消息',
                badge: imUnread,
                onTap: () => ConversationsPage.open(context),
              ),
              _divider(),
            ],
            if (isStudent) ...[
              _tile(
                Icons.support_agent_outlined,
                '一对一辅导',
                onTap: () => TeacherPickerPage.open(context),
              ),
              _divider(),
            ],
            _tile(
              Icons.notifications_outlined,
              '通知中心',
              badge: _unread,
              onTap: _openNotifications,
            ),
            _divider(),
            _tile(
              Icons.lock_outline,
              '修改密码',
              onTap: () => context.push(RouteName.changePassword),
            ),
            if (showFamily) ...[
              _divider(),
              _tile(
                Icons.family_restroom_outlined,
                '家庭成员',
                onTap: () => context.push(RouteName.family),
              ),
            ],
            _divider(),
            _tile(
              Icons.forum_outlined,
              '排队留言记录',
              onTap: _openQueueMessages,
            ),
          ]),
          const SizedBox(height: 12),
          _menuCard([
            _tile(
              Icons.logout,
              '退出登录',
              red: true,
              onTap: _confirmLogout,
            ),
          ]),
        ],
      ),
    );
  }

  // ---- 头部资料卡 ----

  Widget _profileCard(UserModel? user, String typeLabel) {
    final name = user?.displayName ?? '';
    final avatar = user?.avatarUrl ?? '';
    final initial = name.isEmpty ? '?' : name.substring(0, 1);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundImage:
                avatar.isNotEmpty ? NetworkImage(avatar) : null,
            child: avatar.isEmpty
                ? Text(
                    initial,
                    style: const TextStyle(
                        fontSize: 20, color: AppTheme.brand),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name.isEmpty ? '未登录' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.brandLight,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        typeLabel,
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.brand),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '账号：${user?.username ?? '-'}',
                  style:
                      const TextStyle(fontSize: 12, color: AppTheme.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---- 菜单 ----

  Widget _menuCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _divider() =>
      const Divider(height: 1, indent: 56, color: AppTheme.border);

  Widget _tile(
    IconData icon,
    String title, {
    required VoidCallback onTap,
    int badge = 0,
    bool red = false,
  }) {
    final color = red ? AppTheme.danger : AppTheme.text;
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: red
              ? AppTheme.danger.withValues(alpha: 0.1)
              : AppTheme.brandLight,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 18, color: red ? AppTheme.danger : AppTheme.brand),
      ),
      title: Text(
        title,
        style: TextStyle(fontSize: 14, color: color),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (badge > 0) _unreadBadge(badge),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, size: 18, color: AppTheme.text3),
        ],
      ),
    );
  }

  Widget _unreadBadge(int count) {
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: const BoxDecoration(
        color: AppTheme.danger,
        borderRadius: BorderRadius.all(Radius.circular(999)),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 10,
          color: Colors.white,
          height: 1.2,
        ),
      ),
    );
  }

  // ---- 交互 ----

  Future<void> _openNotifications() async {
    await context.push(RouteName.notifications);
    if (mounted) _refreshUnread();
  }

  Future<void> _openQueueMessages() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _QueueMessagesSheet(dio: ref.read(dioProvider)),
    );
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('确定要退出当前账号吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await ref.read(authProvider.notifier).logout();
    }
  }
}

/// 排队留言记录弹层（status: pending 待回复 / done 已回复）。
/// 注：getQueueMessages 封装暂缺于 zixi_api（文件禁改），此处直接走
/// getRequest('/zixi/queue-messages')，复用 QueueMessageItem 模型
class _QueueMessagesSheet extends StatefulWidget {
  final Dio dio;
  const _QueueMessagesSheet({required this.dio});

  @override
  State<_QueueMessagesSheet> createState() => _QueueMessagesSheetState();
}

class _QueueMessagesSheetState extends State<_QueueMessagesSheet> {
  List<QueueMessageItem>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final resp =
          await getRequest<dynamic>(widget.dio, '/zixi/queue-messages');
      final list = <QueueMessageItem>[];
      final data = resp.data;
      // 兼容两种返回：裸数组 或 {list: [...]}
      List<dynamic>? raw;
      if (data is List) {
        raw = data;
      } else if (data is Map<String, dynamic>) {
        raw = data['list'] as List?;
      }
      if (raw != null) {
        for (final e in raw) {
          if (e is Map<String, dynamic>) list.add(QueueMessageItem.fromJson(e));
        }
      }
      if (!mounted) return;
      setState(() => _items = list);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '加载失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7),
      color: AppTheme.surface2,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text('排队留言记录',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text)),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _list() {
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppTheme.text3)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_items == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items!.isEmpty) {
      return const Center(
        child: Text('暂无留言记录',
            style: TextStyle(color: AppTheme.text3, fontSize: 14)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _items!.length,
      itemBuilder: (context, i) {
        final m = _items![i];
        final done = m.status == 'done';
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(AppTheme.radius),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      m.student,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.text,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: done
                          ? AppTheme.success.withValues(alpha: 0.12)
                          : AppTheme.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      done ? '已回复' : '待回复',
                      style: TextStyle(
                          fontSize: 11,
                          color:
                              done ? AppTheme.success : AppTheme.warning),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                m.content,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.text2, height: 1.4),
              ),
              const SizedBox(height: 6),
              Text(
                ZxDate.ts(m.createdAt),
                style:
                    const TextStyle(fontSize: 11, color: AppTheme.text3),
              ),
            ],
          ),
        );
      },
    );
  }
}
