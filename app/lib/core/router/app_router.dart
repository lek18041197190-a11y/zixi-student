import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/pages/login_page.dart';
import '../navigation/root_navigator_key.dart';

/// 路由路径常量（与 GoRouter 注册的 path 严格一致；
/// auth_provider 通知跳转/会话失效均按此寻址）
class RouteName {
  static const String login = '/login';
  static const String home = '/home';
}

/// 学生端首页占位（M1 起替换为自习室/家长真实功能首页）
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('云习习')),
      body: const Center(child: Text('M1 功能开发中')),
    );
  }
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
    ],
  );
});
