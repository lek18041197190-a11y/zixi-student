import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/pages/login_page.dart';
import '../../features/family/pages/family_page.dart';
import '../../features/home/home_page.dart';
import '../../features/mine/pages/change_password_page.dart';
import '../../features/mine/pages/notification_center_page.dart';
import '../../features/org/pages/org_intro_page.dart';
import '../../features/room/pages/room_page.dart';
import '../../features/room/providers/room_provider.dart';
import '../../features/stats/pages/stats_page.dart';
import '../navigation/root_navigator_key.dart';

/// 路由路径常量（与 GoRouter 注册的 path 严格一致；
/// auth_provider 通知跳转/会话失效均按此寻址）
class RouteName {
  static const String login = '/login';
  static const String home = '/home';

  // M1 页面路由（进房/通话/聊天详情为全屏 push，不在底部 tab 内）
  static const String room = '/room';
  static const String schedule = '/schedule';
  static const String stats = '/stats';
  static const String family = '/family';
  static const String notifications = '/notifications';
  static const String changePassword = '/change-password';

  /// 机构介绍（登录前后均可查看）
  static const String orgIntro = '/org-intro';
}

/// 学生端路由表：登录 → 首页，保持登录态时启动直达 home
/// （保持登录态逻辑在 auth_provider 启动校验，见 auth_provider.dart）
final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: RouteName.login,
    routes: [
      GoRoute(
        path: RouteName.login,
        builder: (_, _) => const LoginPage(),
      ),
      GoRoute(
        path: RouteName.home,
        builder: (_, _) => const HomePage(),
      ),
      // 机构介绍（登录前后均可查看）
      GoRoute(
        path: RouteName.orgIntro,
        builder: (_, _) => const OrgIntroPage(),
      ),
      // 自习室房间页（列表页 push；extra 传 RoomArgs 携带老师信息，
      // query roomId 兜底支持直接 URL 进入）
      GoRoute(
        path: RouteName.room,
        builder: (_, state) {
          final extra = state.extra;
          if (extra is RoomArgs) {
            return RoomPage(
              roomId: extra.roomId,
              teacherId: extra.teacherId,
              teacherName: extra.teacherName,
            );
          }
          final q = state.uri.queryParameters;
          return RoomPage(
            roomId: int.tryParse(q['roomId'] ?? '') ?? 0,
            teacherId: int.tryParse(q['teacherId'] ?? '') ?? 0,
          );
        },
      ),
      // ---- M1 业务页面（学习统计/家庭/通知中心/修改密码）----
      GoRoute(
        path: RouteName.stats,
        builder: (_, _) => const StatsPage(),
      ),
      GoRoute(
        path: RouteName.family,
        builder: (_, _) => const FamilyPage(),
      ),
      GoRoute(
        path: RouteName.notifications,
        builder: (_, _) => const NotificationCenterPage(),
      ),
      GoRoute(
        path: RouteName.changePassword,
        builder: (_, _) => const ChangePasswordPage(),
      ),
    ],
  );
});
