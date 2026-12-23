import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as fwebrtc;
import 'package:shared_preferences/shared_preferences.dart';

import 'core/i18n/app_locale.dart';
import 'core/i18n/i18n_core.dart';
import 'core/i18n/i18n_update_service.dart';
import 'core/i18n/locale_provider.dart';
import 'core/navigation/root_navigator_key.dart';
import 'core/network/dio_client.dart';
import 'core/network/ws_client.dart';
import 'core/notification/notification_service.dart';
import 'core/router/app_router.dart';
import 'core/storage/server_config.dart';
import 'core/storage/token_storage.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/providers/auth_provider.dart';

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // 存储与登录态提前初始化（保持登录态：token 持久化，重启后直达主界面）
    final prefs = await SharedPreferences.getInstance();
    TokenStorage.init(prefs);

    // WebRTC 初始化：Android 禁用硬件 AEC/NS（部分机型内置 AEC 不可靠，
    // 会导致回声循环啸叫），改用软件 APM 回声消除——教师端实证配置。
    // 必须在任何 WebRTC/LiveKit 使用前调用
    if (!kIsWeb && Platform.isAndroid) {
      await fwebrtc.WebRTC.initialize(options: {
        'androidUseHardwareAudioProcessing': false,
      });
    }

    ServerConfig.init(prefs);
    // SSL 信任所有证书（私有化部署自签/IP 访问场景）——必须在任何 HTTP 请求前注入
    installSslTrustAll();

    // 本地通知（Android 通知栏 + ohos 直连 MethodChannel，
    // 见 ohos_notification_channel.dart 双兼容实现）
    NotificationService.instance.navigatorKey = rootNavigatorKey;
    await NotificationService.instance.init();

    // 多语言：读取语言偏好 + 加载语言包（内置 assets 保底 + 外挂缓存）
    await I18n.instance.init(
      prefs,
      systemLang: PlatformDispatcher.instance.locales.isEmpty
          ? null
          : PlatformDispatcher.instance.locales.first.toString(),
    );

    runApp(const ProviderScope(child: ZixiStudentApp()));
  }, (error, stack) {
    debugPrint('Unhandled error: $error');
    debugPrint('Stack: $stack');
  });
}

class ZixiStudentApp extends ConsumerStatefulWidget {
  const ZixiStudentApp({super.key});

  @override
  ConsumerState<ZixiStudentApp> createState() => _ZixiStudentAppState();
}

class _ZixiStudentAppState extends ConsumerState<ZixiStudentApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 后台静默检查外挂语言包更新（失败忽略，内置包保底）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      I18nUpdateService.instance.checkAndUpdate().then((changed) {
        if (changed) ref.read(i18nRevisionProvider.notifier).bump();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    switch (state) {
      // Android：paused=切后台 → 启动前台服务保活 WS；resumed=回前台 → 停止
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        NotificationService.instance.appPaused();
        break;
      case AppLifecycleState.resumed:
        NotificationService.instance.appResumed();
        // 后台省电冻结期间 WS 连接可能已死（心跳停摆、TCP 假活），
        // 回前台立即检测自愈，而不是等下个心跳周期才发现消息收不到
        ref.read(wsClientProvider).checkLiveness();
        break;
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    // 语言选择 + 语言包修订号（外挂包热更新后触发整树重建，tr() 重新取词）
    final locale = ref.watch(localeProvider).locale;
    // ignore: unused_local_variable
    ref.watch(i18nRevisionProvider);
    // 登录态下尽早实例化 AuthNotifier：触发 WS 连接 + 拉取资料
    ref.watch(authProvider);
    // 强制浅色主题：不跟随系统深色模式，避免背景变黑（教师端同款）
    return MaterialApp.router(
      title: '行知数学',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      routerConfig: router,
      // 多语言：null → 跟随系统；Material 组件（日期/对话框等）同步本地化
      locale: locale,
      supportedLocales: AppLocale.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}
