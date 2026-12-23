import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notification/notification_service.dart';
import '../../core/theme/app_theme.dart';
import '../im/providers/im_provider.dart';
import '../mine/pages/mine_page.dart';
import '../room/pages/rooms_page.dart';
import '../schedule/pages/schedule_page.dart';
import '../stats/pages/stats_page.dart';
import '../call/providers/call_provider.dart';

/// 底部导航 tab（对齐 H5 AppLayout 实际顺序：课表/自习室/统计/我的）
/// 统计为独立 tab；消息（IM）入口在「我的」页；
/// 房间详情/通话/聊天详情均为 push 的全屏路由，不在 tab 内
enum HomeTab { schedule, rooms, stats, mine }

/// 主框架页：底部 tab + IndexedStack（切 tab 不丢各页状态）
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  HomeTab _current = HomeTab.rooms;

  // 全局通话控制器（riverpod 3.x dispose 后不可用 ref，先存字段）
  CallController? _callCtrl;

  @override
  void initState() {
    super.initState();
    final ctrl = ref.read(callProvider.notifier);
    ctrl.init();
    _callCtrl = ctrl;
    // IM 全局监听接线（幂等）：WS message.new → 未读/会话列表/通知
    ref.read(imProvider.notifier).attach();
    // 未读总数 → 桌面图标角标（微信式）
    ref.listen<int>(imTotalUnreadProvider, (_, count) {
      NotificationService.instance.updateBadge(count);
    });
  }

  @override
  void dispose() {
    _callCtrl?.hostDisposed();
    _callCtrl = null;
    super.dispose();
  }

  static const _tabs = [
    (tab: HomeTab.schedule, icon: Icons.event_note_outlined, activeIcon: Icons.event_note, label: '课表'),
    (tab: HomeTab.rooms, icon: Icons.meeting_room_outlined, activeIcon: Icons.meeting_room, label: '自习室'),
    (tab: HomeTab.stats, icon: Icons.bar_chart_outlined, activeIcon: Icons.bar_chart, label: '统计'),
    (tab: HomeTab.mine, icon: Icons.person_outline, activeIcon: Icons.person, label: '我的'),
  ];

  @override
  Widget build(BuildContext context) {
    // 4 个 tab 页（IndexedStack 保持各页状态）
    final pages = <Widget>[
      const SchedulePage(),
      const RoomsPage(),
      const StatsPage(),
      const MinePage(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _tabs.indexWhere((t) => t.tab == _current),
        children: pages,
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _tabs.indexWhere((t) => t.tab == _current),
        selectedItemColor: AppTheme.brand,
        unselectedItemColor: AppTheme.text3,
        selectedFontSize: 11,
        unselectedFontSize: 11,
        onTap: (i) => setState(() => _current = _tabs[i].tab),
        items: [
          for (final t in _tabs)
            BottomNavigationBarItem(
              icon: Icon(t.icon),
              activeIcon: Icon(t.activeIcon),
              label: t.label,
            ),
        ],
      ),
    );
  }
}
