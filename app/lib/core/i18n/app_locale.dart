import 'dart:ui';

/// 应用支持的语言
///
/// 设计说明：
/// - 语言代码与语言包文件名、后端 /public/i18n 接口一致
/// - nativeName 为各语言原生名（设置页展示，无需翻译）
enum AppLocale {
  /// 跟随系统语言
  system('system', null, 'System'),

  /// 中文（默认/回退语言）
  zh('zh', Locale('zh'), '中文'),

  /// 英语
  en('en', Locale('en'), 'English'),

  /// 俄语
  ru('ru', Locale('ru'), 'Русский'),

  /// 法语
  fr('fr', Locale('fr'), 'Français'),

  /// 意大利语
  it('it', Locale('it'), 'Italiano'),

  /// 德语
  de('de', Locale('de'), 'Deutsch');

  const AppLocale(this.code, this.locale, this.nativeName);

  /// 语言代码（语言包标识）
  final String code;

  /// Flutter Locale（system 为 null，MaterialApp 跟随平台）
  final Locale? locale;

  /// 语言原生名称
  final String nativeName;

  /// 按代码解析（未知代码回退 system）
  static AppLocale fromCode(String? code) {
    if (code == null) return AppLocale.system;
    return AppLocale.values.firstWhere(
      (l) => l.code == code,
      orElse: () => AppLocale.system,
    );
  }

  /// 可手动选择的语言（不含"跟随系统"）
  static List<AppLocale> get selectable =>
      values.where((l) => l != AppLocale.system).toList();

  /// MaterialApp supportedLocales
  static List<Locale> get supportedLocales =>
      selectable.map((l) => l.locale!).toList();
}
