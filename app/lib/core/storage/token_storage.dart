import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';

/// Token 存储 Provider
final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return TokenStorage();
});

/// Token 本地存储（基于 SharedPreferences）
class TokenStorage {
  static late SharedPreferences _prefs;

  /// 由 main() 在启动时调用，注入已初始化的 SharedPreferences 实例
  static void init(SharedPreferences prefs) {
    _prefs = prefs;
  }

  String? get accessToken => _prefs.getString(AppConstants.keyAccessToken);

  String? get refreshToken => _prefs.getString(AppConstants.keyRefreshToken);

  Future<void> saveTokens(String accessToken, String refreshToken) async {
    await _prefs.setString(AppConstants.keyAccessToken, accessToken);
    await _prefs.setString(AppConstants.keyRefreshToken, refreshToken);
  }

  Future<void> clear() async {
    await _prefs.remove(AppConstants.keyAccessToken);
    await _prefs.remove(AppConstants.keyRefreshToken);
    await _prefs.remove(AppConstants.keyUserInfo);
  }

  bool get isLoggedIn => accessToken != null && accessToken!.isNotEmpty;
}
