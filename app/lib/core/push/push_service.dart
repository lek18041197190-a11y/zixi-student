import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../network/dio_client.dart';

/// 离线推送 token 注册（设计文档 §10.2，L2 预留）
///
/// M1 只做 L1（应用内 WS + 本地通知）+ 本接口预留：
/// - Android：首期空实现（厂商通道 SDK 随资质到位逐家接入）
/// - ohos：M2 接华为 Push Kit（ArkTS 插件获取 pushToken 后接入）
/// - iOS：M3 接 APNs（客户证书阶段）
///
/// 注册接口：POST /zixi/push/register {platform, vendor, token}（JWT 鉴权）
/// 仅在拿到真实 token 时才上报——M1 无厂商 SDK，恒为空 → 不发请求，
/// 避免 404 噪音；后端 push 模块上线后无需改客户端流程。
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  /// 当前平台标识（device_tokens.platform）
  String get _platform {
    if (kIsWeb) return 'web';
    if (Platform.operatingSystem == 'ohos') return 'ohos';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    return 'other';
  }

  /// 获取平台推送 token；M1 无厂商 SDK → 返回 null（上层跳过注册）
  Future<String?> getPlatformToken() async {
    // Android 首期：待接入厂商通道 SDK（华为/小米/OPPO/vivo/荣耀）后
    // 在此获取厂商 token；M1 恒 null。
    // ohos（M2）：MethodChannel 调 ArkTS Push Kit 插件获取 token。
    // iOS（M3）：APNs token。
    return null;
  }

  /// 登录成功后调用：上报推送 token（无 token 静默跳过）
  Future<void> register(Dio dio) async {
    try {
      final token = await getPlatformToken();
      if (token == null || token.isEmpty) return;
      await postRequest(dio, '/zixi/push/register', data: {
        'platform': _platform,
        'vendor': _defaultVendor,
        'token': token,
      });
    } catch (e) {
      debugPrint('[Push] 注册推送 token 失败: $e');
    }
  }

  /// 登出时调用：注销 token（服务端按 JWT 定位用户）
  Future<void> unregister(Dio dio) async {
    try {
      final token = await getPlatformToken();
      if (token == null || token.isEmpty) return;
      await postRequest(dio, '/zixi/push/unregister', data: {
        'platform': _platform,
        'vendor': _defaultVendor,
        'token': token,
      });
    } catch (_) {
      // 注销失败静默：服务端 token 有 updated_at 过期机制
    }
  }

  /// 厂商标识（device_tokens.vendor）；M1 无厂商 SDK，占位
  String get _defaultVendor {
    if (Platform.isAndroid) return 'fcm_stub';
    if (Platform.operatingSystem == 'ohos') return 'huawei';
    if (Platform.isIOS) return 'apns';
    return 'none';
  }
}
