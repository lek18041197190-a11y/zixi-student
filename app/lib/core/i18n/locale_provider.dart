import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/dio_client.dart';
import '../tray/tray_service.dart';
import 'app_locale.dart';
import 'i18n_core.dart';

/// 语言包修订号：外挂包热更新 / 语言切换后自增，MaterialApp watch 后触发整树重建
class I18nRevisionNotifier extends Notifier<int> {
  @override
  int build() => I18n.instance.revision;

  void bump() => state++;
}

final i18nRevisionProvider =
    NotifierProvider<I18nRevisionNotifier, int>(I18nRevisionNotifier.new);

/// 当前语言选择（含"跟随系统"）
///
/// MaterialApp 使用方式：
///   locale: ref.watch(localeProvider).locale  // system → null → 跟随平台
class LocaleNotifier extends Notifier<AppLocale> {
  @override
  AppLocale build() => AppLocale.fromCode(I18n.instance.savedCode);

  /// 切换语言：持久化 + 立即生效 + 触发重建
  Future<void> set(AppLocale locale) async {
    if (state == locale) return;
    await I18n.instance.setLocale(locale.code);
    state = locale;
    ref.read(i18nRevisionProvider.notifier).bump();
    _reportToServer(locale);
    // 托盘菜单文案热更（切语言后立即生效）
    await TrayService.instance.refreshMenu();
  }

  /// 多窗口场景：设置子窗口切换语言后，主窗口应用相同选择。
  /// （desktop_multi_window 各 engine 的 I18n 内存不共享，需显式同步；
  /// 持久化由子窗口完成，此处主窗口 engine 同步内存并重建整树）
  Future<void> applyExternal(String code) async {
    await I18n.instance.setLocale(code);
    final locale = AppLocale.fromCode(code);
    if (state != locale) state = locale;
    ref.read(i18nRevisionProvider.notifier).bump();
    // 托盘菜单文案热更（切语言后立即生效）
    await TrayService.instance.refreshMenu();
  }

  /// 语言偏好上报（账号级，跨端跟随：H5 登录后读取）。
  /// 未登录/失败静默忽略，不阻塞本地切换。system → 上报空串（未设置=跟随设备）。
  void _reportToServer(AppLocale locale) {
    final code = locale == AppLocale.system ? '' : locale.code;
    Future(() async {
      try {
        await putRequest(ref.read(dioProvider), '/auth/language',
            data: {'language': code});
      } catch (_) {
        // 未登录 / 网络异常：忽略，下次切换或登录后再同步
      }
    });
  }
}

final localeProvider =
    NotifierProvider<LocaleNotifier, AppLocale>(LocaleNotifier.new);
