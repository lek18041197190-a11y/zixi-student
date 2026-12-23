import 'package:dio/dio.dart';

import '../storage/server_config.dart';
import 'i18n_core.dart';

/// 外挂语言包更新服务
///
/// 数据流：
///   GET /api/v1/public/i18n/languages          → 语言清单+版本（无需登录）
///   GET /api/v1/public/i18n/packages/{lang}    → 语言包内容（无需登录）
///
/// 版本策略：本地缓存版本 ≠ 服务端版本即下载（版本号由 admin 单调递增）。
/// 静默执行：任何失败忽略（内置包始终保底）。
/// 返回是否更新了包；调用方据此 bump i18nRevisionProvider 触发 UI 重建。
class I18nUpdateService {
  I18nUpdateService._();
  static final I18nUpdateService instance = I18nUpdateService._();

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 30),
  ));

  /// 本地外挂包版本缓存 key：i18n_pack_version_{lang}
  static String _versionKey(String lang) => 'i18n_pack_version_$lang';

  /// 检查并更新语言包（静默）。调用时机：启动后 / 语言切换后 / 设置页手动触发
  Future<bool> checkAndUpdate() async {
    var changed = false;
    try {
      final base = ServerConfig.instance.apiBaseUrl;
      final resp = await _dio.get('$base/public/i18n/languages');
      final body = resp.data;
      if (body is! Map || body['code'] != 0) return false;
      final list = body['data'];
      if (list is! List) return false;

      for (final item in list) {
        if (item is! Map) continue;
        final lang = item['code']?.toString();
        final version = item['version']?.toString();
        final enabled = item['enabled'] == true;
        if (lang == null || version == null || !enabled) continue;

        final local = I18n.instance.prefs.getString(_versionKey(lang));
        if (local == version) continue;

        // 版本有更新 → 下载语言包
        final packResp = await _dio.get('$base/public/i18n/packages/$lang');
        final packBody = packResp.data;
        if (packBody is! Map || packBody['code'] != 0) continue;
        final data = packBody['data'];
        final content = data is Map ? data['content'] : null;
        if (content is! Map<String, dynamic> || content.isEmpty) continue;

        await I18n.instance.applyRemotePack(lang, content);
        await I18n.instance.prefs.setString(_versionKey(lang), version);
        changed = true;
      }
    } catch (_) {
      // 静默失败：离线/服务端未部署时内置包保底
    }
    return changed;
  }
}

