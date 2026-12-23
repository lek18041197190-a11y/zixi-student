import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../../shared/utils/zx_date.dart';

/// 通知中心（/notifications 路由）：分页列表 + 全部/未读过滤 +
/// 单条已读/全部已读；WS 'zixi.notify' 到达自动刷新列表
class NotificationCenterPage extends ConsumerStatefulWidget {
  const NotificationCenterPage({super.key});

  @override
  ConsumerState<NotificationCenterPage> createState() =>
      _NotificationCenterPageState();
}

class _NotificationCenterPageState
    extends ConsumerState<NotificationCenterPage> {
  /// 通知类型 → (图标, 中文名)
  static const Map<String, (IconData, String)> _typeMap = {
    'schedule_changed': (Icons.event_note, '课表调整'),
    'approval': (Icons.fact_check, '审批通知'),
    'missed_call': (Icons.phone_missed, '未接来电'),
    'child_room': (Icons.meeting_room, '孩子入房'),
    'course_soon': (Icons.alarm, '临近上课'),
  };

  int _tab = 0; // 0=全部 1=未读
  int _page = 1;
  int _total = 0;
  List<NotificationItem> _items = [];
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  final _scroll = ScrollController();
  WsClient? _ws;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _ws = ref.read(wsClientProvider);
    _ws!.on('zixi.notify', _onNotify);
    _reload();
  }

  @override
  void dispose() {
    _ws?.off('zixi.notify', _onNotify);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 400) _loadMore();
  }

  void _onNotify(Map<String, dynamic> _) => _reload();

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pageData = await getNotifications(
        ref.read(dioProvider),
        page: 1,
        unread: _tab == 1 ? 1 : null,
      );
      if (!mounted) return;
      setState(() {
        _items = pageData?.list ?? [];
        _total = pageData?.total ?? 0;
        _page = 1;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '通知加载失败，请重试';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _items.length >= _total) return;
    setState(() => _loadingMore = true);
    try {
      final next = _page + 1;
      final pageData = await getNotifications(
        ref.read(dioProvider),
        page: next,
        unread: _tab == 1 ? 1 : null,
      );
      if (!mounted) return;
      setState(() {
        _items = [..._items, ...(pageData?.list ?? [])];
        _total = pageData?.total ?? _total;
        _page = next;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _markRead(NotificationItem item) async {
    if (item.isRead) return;
    final err = await markNotificationsRead(ref.read(dioProvider), [item.id]);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    setState(() {
      _items = [
        for (final it in _items)
          if (it.id == item.id)
            NotificationItem(
              id: it.id,
              type: it.type,
              title: it.title,
              content: it.content,
              isRead: true,
              createdAt: it.createdAt,
            )
          else
            it,
      ];
      // 未读过滤下：标记已读后从列表移除
      if (_tab == 1) {
        _items = _items.where((it) => it.id != item.id).toList();
        _total = _total > 0 ? _total - 1 : 0;
      }
    });
  }

  Future<void> _markAllRead() async {
    final err = await markNotificationsRead(ref.read(dioProvider), []);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已全部标记为已读')));
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('通知中心'),
        actions: [
          TextButton(
            onPressed: _markAllRead,
            child: const Text('全部已读'),
          ),
        ],
      ),
      body: Column(
        children: [
          _filterBar(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _filterBar() {
    return Container(
      color: AppTheme.surface,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      alignment: Alignment.centerLeft,
      child: SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 0, label: Text('全部')),
          ButtonSegment(value: 1, label: Text('未读')),
        ],
        selected: {_tab},
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onSelectionChanged: (s) {
          if (s.first == _tab) return;
          setState(() => _tab = s.first);
          _reload();
        },
      ),
    );
  }

  Widget _body() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppTheme.text3)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 120),
            Center(
              child: Text('暂无通知',
                  style: TextStyle(color: AppTheme.text3, fontSize: 14)),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: _items.length + 1, // 末尾：加载中/无更多
        itemBuilder: (context, i) {
          if (i == _items.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child:
                            CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        _items.length >= _total ? '没有更多了' : '',
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.text3),
                      ),
              ),
            );
          }
          return _NotificationCard(
            item: _items[i],
            onTap: () => _markRead(_items[i]),
          );
        },
      ),
    );
  }
}

/// 单条通知卡片：未读高亮，点击标记已读
class _NotificationCard extends StatelessWidget {
  final NotificationItem item;
  final VoidCallback onTap;
  const _NotificationCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final meta = _NotificationCenterPageState._typeMap[item.type] ??
        (Icons.notifications_outlined, '通知');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(
            color: item.isRead ? AppTheme.border : AppTheme.brandLight),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: item.isRead
                    ? AppTheme.surface3
                    : AppTheme.brandLight,
                shape: BoxShape.circle,
              ),
              child: Icon(
                meta.$1,
                size: 18,
                color: item.isRead ? AppTheme.text3 : AppTheme.brand,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${meta.$2}${item.title.isEmpty ? '' : ' · ${item.title}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: item.isRead
                                ? FontWeight.w500
                                : FontWeight.w600,
                            color: AppTheme.text,
                          ),
                        ),
                      ),
                      if (!item.isRead)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: AppTheme.danger,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  if (item.content.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.content,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.text2,
                          height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    ZxDate.ts(item.createdAt),
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.text3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
