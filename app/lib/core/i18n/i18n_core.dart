import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全局取词入口（不依赖 context，任何位置可用）
///
/// 用法：tr('login.title')、tr('meeting.memberCount', [5])
/// 占位符格式：{0} {1} ...
String tr(String key, [List<Object>? args]) => I18n.instance.tr(key, args);

/// i18n 核心：内置语言包 + 外挂语言包 + 回退链
///
/// 加载优先级（取词）：外挂包(当前语言) → 内置包(当前语言) → 内置包(中文) → key 本身
/// - 内置包随 APK/EXE 发布（assets/i18n/{lang}.json），离线保底
/// - 外挂包由服务端下发（admin 上传），缓存到本地按 key 覆盖内置包，
///   实现不发版更新翻译/新增语言
class I18n {
  I18n._();
  static final I18n instance = I18n._();

  static const String prefKey = 'app_locale';
  static const String fallbackLang = 'zh';

  /// 支持的语言代码（与 assets/i18n 文件一一对应）
  static const List<String> supportedLangs = ['zh', 'en', 'ru', 'fr', 'it', 'de'];

  late SharedPreferences _prefs;

  /// 暴露给外挂包更新服务存储版本号
  SharedPreferences get prefs => _prefs;

  /// 用户持久化的选择（'system' 或语言代码）
  String savedCode = 'system';

  /// 实际生效语言代码（system 时已解析为具体语言）
  String _lang = fallbackLang;

  /// 内置语言包
  final Map<String, Map<String, String>> _builtin = {};

  /// 外挂语言包（按 key 覆盖内置包）
  final Map<String, Map<String, String>> _remote = {};

  /// 语言包修订号：外挂包热更新后自增，配合 i18nRevisionProvider 触发整树重建
  int revision = 0;

  String get lang => _lang;

  /// main() 启动时调用：读取语言偏好 + 加载全部语言包（内置 + 外挂缓存）
  ///
  /// [systemLang] 平台语言代码（如 zh / en-US），仅 savedCode=='system' 时用于解析
  Future<void> init(SharedPreferences prefs, {String? systemLang}) async {
    _prefs = prefs;
    savedCode = prefs.getString(prefKey) ?? 'system';
    _lang = _resolve(savedCode, systemLang);

    for (final l in supportedLangs) {
      _builtin[l] = await _loadBuiltin(l);
    }
    for (final l in supportedLangs) {
      await _loadCachedRemote(l);
    }
  }

  /// 解析实际生效语言：显式选择 > 系统语言 > 中文
  String _resolve(String saved, String? systemLang) {
    if (saved != 'system' && supportedLangs.contains(saved)) return saved;
    if (systemLang == null || systemLang.isEmpty) return fallbackLang;
    final base = systemLang.split('-').first.split('_').first.toLowerCase();
    return supportedLangs.contains(base) ? base : fallbackLang;
  }

  Future<Map<String, String>> _loadBuiltin(String lang) async {
    try {
      final raw = await rootBundle.loadString('assets/i18n/$lang.json');
      return _parse(raw);
    } catch (_) {
      return {}; // 资产缺失时静默，取词走回退链
    }
  }

  Map<String, String> _parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded.map((k, v) => MapEntry(k, v.toString()));
      }
    } catch (_) {}
    return {};
  }

  /// 外挂包缓存路径（{appSupport}/i18n/{lang}.json），目录不存在则创建
  Future<String> remotePackPath(String lang) async {
    final dir = await getApplicationSupportDirectory();
    final i18nDir = Directory('${dir.path}${Platform.pathSeparator}i18n');
    if (!await i18nDir.exists()) {
      await i18nDir.create(recursive: true);
    }
    return '${i18nDir.path}${Platform.pathSeparator}$lang.json';
  }

  Future<void> _loadCachedRemote(String lang) async {
    try {
      final f = File(await remotePackPath(lang));
      if (await f.exists()) {
        _remote[lang] = _parse(await f.readAsString());
      }
    } catch (_) {}
  }

  /// 取词：外挂包 → 内置包 → 中文回退 → key 本身；支持 {0}/{1} 参数插值
  /// 空字符串视为未命中（避免空值覆盖正确译文后显示空白）
  String tr(String key, [List<Object>? args]) {
    var v = _nonEmpty(_remote[_lang]?[key]) ??
        _nonEmpty(_builtin[_lang]?[key]) ??
        _nonEmpty(_builtin[fallbackLang]?[key]) ??
        _nonEmpty(_remote[fallbackLang]?[key]) ??
        key;
    if (args != null && args.isNotEmpty) {
      for (var i = 0; i < args.length; i++) {
        v = v.replaceAll('{$i}', args[i].toString());
      }
    }
    return v;
  }

  /// 空串归一为 null（回退链跳过）
  static String? _nonEmpty(String? v) => (v == null || v.isEmpty) ? null : v;

  /// 切换语言：持久化选择 + 立即生效
  Future<void> setLocale(String code) async {
    final normalized = code == 'system' || supportedLangs.contains(code)
        ? code
        : 'system';
    savedCode = normalized;
    await _prefs.setString(prefKey, normalized);
    _lang = _resolve(normalized, _systemLang);
    revision++;
  }

  /// 平台语言代码（如 zh / en-US）
  String get _systemLang => PlatformDispatcher.instance.locales.isEmpty
      ? ''
      : PlatformDispatcher.instance.locales.first.toString();

  /// 系统语言变化（含 Android 13+ per-app language）：
  /// "跟随系统"模式下重新解析生效语言；显式选择则忽略
  ///
  /// 返回是否发生变化（变化时调用方需 bump revision 触发重建）
  bool handleSystemLocaleChanged() {
    if (savedCode != 'system') return false;
    final newLang = _resolve(savedCode, _systemLang);
    if (newLang == _lang) return false;
    _lang = newLang;
    revision++;
    return true;
  }

  /// 应用外挂包（下载完成后调用）：覆盖内存 + 落盘缓存
  Future<void> applyRemotePack(String lang, Map<String, dynamic> content) async {
    _remote[lang] = content.map((k, v) => MapEntry(k, v.toString()));
    try {
      final f = File(await remotePackPath(lang));
      await f.writeAsString(jsonEncode(content), flush: true);
    } catch (_) {}
    revision++;
  }
}
