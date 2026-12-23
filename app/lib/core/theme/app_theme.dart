import 'dart:io' show Platform;

import 'package:flutter/material.dart';

/// Flutter 3.44 起移除了 material 内置的 NoTransitionsBuilder（2025 转场重构），
/// 本地等价实现：页面切换直接呈现子页面，无任何转场动画（微信 PC 式）。
class NoTransitionsBuilder extends PageTransitionsBuilder {
  const NoTransitionsBuilder();

  /// 转场时长归零：路由推入/弹出即刻完成
  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

/// 应用主题 — 对齐 demo 配色
/// 银行系统风格：深蓝侧边栏 + 浅色内容区，稳重专业
class AppTheme {
  AppTheme._();

  /// Windows 端显式指定中文字体。
  /// 默认字体（Segoe UI）不含汉字，引擎逐字回退选字体时，「通/会」等
  /// 中日共用字会命中日文字体（Yu Gothic 等），而「讯/录/议」等简体
  /// 专用字走微软雅黑，导致同一文本内字形粗细、大小不一致。
  /// 统一指定微软雅黑后整段文本来自同一字体，观感一致。
  static final String? cjkFontFamily =
      Platform.isWindows ? 'Microsoft YaHei' : null;

  // === 响应式断点（统一标准）===
  static const double breakpointMobile = 600;   // 手机
  static const double breakpointTablet = 900;   // 平板/小桌面
  static const double breakpointDesktop = 1200; // 桌面
  static const double breakpointWide = 1600;    // 宽屏

  // === 字号缩放系数（用户可在设置中调整）===
  // 0.85=紧凑 / 1.0=标准 / 1.15=舒适 / 1.3=大字
  static double textScaleFactor = 1.0;

  // 品牌色 — 腾讯会议配色
  static const Color brand = Color(0xFF2F6BFF);        // 腾讯会议主蓝
  static const Color brandDark = Color(0xFF1B2531);     // 腾讯会议侧边栏深蓝
  static const Color brandLight = Color(0xFFE8F0FF);    // 主色浅
  static const Color brandHover = Color(0xFF1E5AE5);    // 悬停态

  // 背景与表面
  static const Color bg = Color(0xFFF5F6F8);            // 主背景（微灰）
  static const Color surface = Color(0xFFFFFFFF);       // 表面白
  static const Color surface2 = Color(0xFFF7F8FA);      // 次表面
  static const Color surface3 = Color(0xFFEFF1F4);      // 第三级表面

  // 文字
  static const Color text = Color(0xFF1A1A1A);          // 主文字（近黑）
  static const Color text2 = Color(0xFF555555);         // 次文字
  static const Color text3 = Color(0xFF999999);         // 辅助文字

  // 边框
  static const Color border = Color(0xFFE5E6EB);        // 边框灰
  static const Color border2 = Color(0xFFD4D6DD);       // 深边框

  // 语义色
  static const Color success = Color(0xFF10B981);
  static const Color danger = Color(0xFFF56C6C);
  static const Color warning = Color(0xFFE6A23C);

  // 圆角（腾讯会议更圆滑）
  static const double radius = 10.0;
  static const double radiusLg = 16.0;

  /// 浅色主题（唯一主题，强制浅色：不跟随系统深色模式）
  static ThemeData get light => ThemeData(
        useMaterial3: true,
        fontFamily: cjkFontFamily,
        colorScheme: ColorScheme.fromSeed(
          seedColor: brand,
          primary: brand,
          secondary: brandDark,
          surface: surface,
          error: danger,
        ),
        scaffoldBackgroundColor: bg,
        appBarTheme: const AppBarTheme(
          backgroundColor: surface,
          foregroundColor: text,
          elevation: 0,
          centerTitle: true,
          titleTextStyle: TextStyle(
            color: text,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: surface3,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: const BorderSide(color: border, width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: const BorderSide(color: brand, width: 1.5),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: brand,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        cardTheme: CardThemeData(
          color: surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
          ),
        ),
        dividerTheme: const DividerThemeData(
          color: border,
          thickness: 1,
          space: 1,
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: surface,
          selectedItemColor: brand,
          unselectedItemColor: text2,
          selectedLabelStyle: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600),
          unselectedLabelStyle: TextStyle(fontSize: 12),
          selectedIconTheme: IconThemeData(size: 26),
          unselectedIconTheme: IconThemeData(size: 24),
          type: BottomNavigationBarType.fixed,
          elevation: 0,
        ),
        navigationRailTheme: NavigationRailThemeData(
          backgroundColor: surface,
          indicatorColor: brandLight,
          selectedIconTheme: const IconThemeData(color: brand, size: 26),
          unselectedIconTheme: const IconThemeData(color: text3, size: 22),
          selectedLabelTextStyle: const TextStyle(color: brand, fontSize: 13, fontWeight: FontWeight.w600),
          unselectedLabelTextStyle: const TextStyle(color: text3, fontSize: 12),
        ),
        // PC 端减动画：页面切换即时呈现（微信式），无缩放/渐变转场
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.windows: NoTransitionsBuilder(),
            TargetPlatform.macOS: NoTransitionsBuilder(),
            TargetPlatform.linux: NoTransitionsBuilder(),
          },
        ),
      );

  /// 根据屏幕宽度判断设备类型
  static bool isMobile(double width) => width < breakpointTablet;
  static bool isTablet(double width) =>
      width >= breakpointTablet && width < breakpointDesktop;
  static bool isDesktop(double width) => width >= breakpointDesktop;
  static bool isWide(double width) => width >= breakpointWide;

  /// 根据屏幕宽度返回合适的视频宫格列数
  static int videoGridCrossAxisCount(double width) {
    if (width >= breakpointWide) return 6;
    if (width >= breakpointDesktop) return 5; // PC 端标准 5×4
    if (width >= breakpointTablet) return 3;
    return 2; // 移动端
  }
}
