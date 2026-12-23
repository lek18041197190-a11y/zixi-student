import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/i18n/app_locale.dart';
import '../../../core/i18n/error_localization.dart';
import '../../../core/i18n/i18n_core.dart';
import '../../../core/i18n/locale_provider.dart';
import '../../../core/navigation/root_navigator_key.dart';
import '../../../core/network/api_response.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/notification/notification_service.dart';
import '../../../core/push/push_service.dart';
import '../../../core/window/window_geometry.dart';
import '../../../core/storage/server_config.dart';
import '../../../core/storage/token_storage.dart';
import '../../../shared/models/user_model.dart';

/// 认证状态
class AuthState {
  final bool isLoggedIn;
  final bool isLoading;
  final UserModel? user;
  final String? error;

  AuthState({
    this.isLoggedIn = false,
    this.isLoading = false,
    this.user,
    this.error,
  });

  AuthState copyWith({
    bool? isLoggedIn,
    bool? isLoading,
    UserModel? user,
    String? error,
  }) {
    return AuthState(
      isLoggedIn: isLoggedIn ?? this.isLoggedIn,
      isLoading: isLoading ?? this.isLoading,
      user: user ?? this.user,
      error: error,
    );
  }
}

/// 认证状态管理（riverpod 3.x Notifier）
class AuthNotifier extends Notifier<AuthState> {
  late final Dio _dio;
  late final TokenStorage _tokenStorage;
  late final WsClient _wsClient;

  @override
  AuthState build() {
    _dio = ref.read(dioProvider);
    _tokenStorage = ref.read(tokenStorageProvider);
    _wsClient = ref.read(wsClientProvider);

    // 启动时检查登录状态
    if (_tokenStorage.isLoggedIn) {
      _loadProfile();
      _wsClient.connect();
      _registerWsNotify();
    }
    return AuthState();
  }

  /// 登录
  Future<bool> login(String username, String password) async {
    state = state.copyWith(isLoading: true, error: null);
    // 刷新 Dio baseUrl（用户可能在登录页修改了服务器地址）
    _dio.options.baseUrl = ServerConfig.instance.apiBaseUrl;
    try {
      final resp = await postRequest<Map<String, dynamic>>(
        _dio,
        '/auth/login',
        // [zixi-m2] 终端准入：服务端当前对 student/parent 仅放行 h5 入口
        // （app 标识返回 20003「学生/家长账号请使用网页端登录」）。
        // M1 以 h5 标识登录（同一账号同一 token，WS/REST 全兼容）；
        // 服务端准入白名单加入 app 后切回 'app' 即可
        data: {'username': username, 'password': password, 'client_type': 'h5'},
        fromJsonT: (d) => d as Map<String, dynamic>,
      );
      if (resp.isSuccess && resp.data != null) {
        final result = LoginResult.fromJson(resp.data!);
        await _tokenStorage.saveTokens(result.accessToken, result.refreshToken);
        state = AuthState(
          isLoggedIn: true,
          user: result.user,
        );
        // 账号语言跟随：其他端（H5）设置过语言偏好则本端跟随
        await _applyAccountLanguage(result.user?.language);
        // 登录成功后连接 WebSocket
        _wsClient.connect();
        _registerWsNotify();
        // L2 预留：上报推送 token（M1 无厂商 SDK，内部静默跳过）
        unawaited(PushService.instance.register(_dio));
        // 登录（前台）即启动常驻保活服务：前台启动前台服务必成功，
        // 之后切后台只需补持 WakeLock（见 NotificationService.appPaused）
        unawaited(NotificationService.instance.startKeepAlive());
        return true;
      }
      state = state.copyWith(
          isLoading: false, error: errMessage(resp.code, resp.message));
      return false;
    } on DioException catch (e) {
      final msg = e.response?.data?['message'] as String? ?? tr('common.networkError');
      state = state.copyWith(isLoading: false, error: msg);
      return false;
    } catch (e) {
      state = state.copyWith(
          isLoading: false, error: tr('auth.loginFailed', [e]));
      return false;
    }
  }

  /// 账号语言跟随：language 非空且与当前选择不同 → 切换（触发整树重建）。
  /// 本端 set() 时已上报服务端，登录读到的一般就是自己上次的选择；
  /// 读到不同值说明其他端（H5）改过 → 跟随。
  Future<void> _applyAccountLanguage(String? language) async {
    if (language == null || language.isEmpty) return;
    final target = AppLocale.fromCode(language);
    if (target == AppLocale.system) return; // 未知代码回退 system，不跟随
    final current = ref.read(localeProvider);
    if (current != target) {
      await ref.read(localeProvider.notifier).set(target);
    }
  }

  /// 获取个人资料（启动时校验登录态有效性）
  ///
  /// 后端鉴权失败是 HTTP 200 + 业务码（见 TokenInterceptor 头注释），
  /// 拦截器对 20002 已尝试刷新；走到这里仍是被拒 → 会话失效回登录页
  Future<void> _loadProfile() async {
    try {
      final resp = await getRequest<Map<String, dynamic>>(
        _dio,
        '/auth/profile',
        fromJsonT: (d) => d as Map<String, dynamic>,
      );
      if (resp.isSuccess && resp.data != null) {
        final profile = ProfileResult.fromJson(resp.data!);
        state = AuthState(
          isLoggedIn: true,
          user: profile.user,
        );
        return;
      }
      // 鉴权类业务码：token 无效/过期（刷新失败已清）/账号禁用锁定 → 登录页
      if (const [20001, 20002, 20004, 20005, 20006].contains(resp.code)) {
        await _sessionExpired();
      }
      // 其他业务失败：静默，保留登录态
    } on DioException catch (e) {
      // 真实 HTTP 401 / 拦截器已清 token：会话失效 → 登录页
      if (e.response?.statusCode == 401 || !_tokenStorage.isLoggedIn) {
        await _sessionExpired();
        return;
      }
      // 其他网络错误（离线/超时）：静默，保留登录态
    } catch (_) {
      // 静默失败，保留登录态
    }
  }

  bool _wsNotifyRegistered = false;

  /// 注册站内通知 WS 监听（zixi.notify → L1 本地通知，幂等）。
  /// app 在后台时 NotificationService 弹本地通知；前台由通知中心页消费。
  void _registerWsNotify() {
    if (_wsNotifyRegistered) return;
    _wsNotifyRegistered = true;
    _wsClient.on('zixi.notify', (data) {
      unawaited(NotificationService.instance.onZixiNotify(data));
    });
  }

  /// 会话失效（token 被服务器拒绝）：清理本地登录态并回登录页
  ///
  /// 保持登录态设计的闭环：启动时校验，失效即登出。
  /// 典型场景：换机器登录顶号/账号被禁用/token 过期后重启应用
  Future<void> _sessionExpired() async {
    await _wsClient.close();
    await _tokenStorage.clear();
    state = AuthState();
    final ctx = rootNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) {
      ctx.go('/login');
    }
  }

  /// 登出
  Future<void> logout() async {
    // 注销推送 token（L2 预留；M1 内部静默跳过）
    unawaited(PushService.instance.unregister(_dio));
    // 先关闭 WebSocket
    await _wsClient.close();
    try {
      await postRequest(_dio, '/auth/logout');
    } catch (_) {}
    await _tokenStorage.clear();
    state = AuthState();
    // 🔧 跳回登录页（之前漏了这一步）
    final ctx = rootNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) {
      ctx.go('/login');
    }
    // PC 端：主窗缩回登录小窗（微信 PC 同款观感）
    shrinkWindowToLogin();
  }

  /// 修改密码
  Future<(bool, String?)> changePassword(
      String oldPassword, String newPassword) async {
    try {
      final resp = await putRequest(
        _dio,
        '/auth/password',
        data: {
          'old_password': oldPassword,
          'new_password': newPassword,
        },
      );
      if (resp.isSuccess) {
        return (true, null);
      }
      return (false, errMessage(resp.code, resp.message));
    } on DioException catch (e) {
      final msg = e.response?.data?['message'] as String? ?? tr('common.networkError');
      return (false, msg);
    } catch (e) {
      return (false, tr('auth.changeFailed', [e]));
    }
  }

  /// 更新个人资料（姓名、手机号）
  /// 调用 PUT /users/{userId}，普通用户仅能修改 name/phone
  Future<(bool, String?)> updateMyProfile({
    required String name,
    required String phone,
  }) async {
    final userId = state.user?.id;
    if (userId == null || userId == 0) {
      return (false, tr('auth.noUserInfo'));
    }
    try {
      final resp = await putRequest<Map<String, dynamic>>(
        _dio,
        '/users/$userId',
        data: {'name': name, 'phone': phone},
        fromJsonT: (d) => d as Map<String, dynamic>,
      );
      if (resp.isSuccess) {
        // 本地同步更新用户信息
        final updated = UserModel(
          id: state.user!.id,
          username: state.user!.username,
          name: name,
          phone: phone,
          avatarUrl: state.user!.avatarUrl,
          deptId: state.user!.deptId,
          roleId: state.user!.roleId,
          language: state.user!.language,
          status: state.user!.status,
          lastLoginAt: state.user!.lastLoginAt,
          department: state.user!.department,
          role: state.user!.role,
        );
        state = AuthState(isLoggedIn: true, user: updated);
        return (true, null);
      }
      return (false, errMessage(resp.code, resp.message));
    } on DioException catch (e) {
      final msg = e.response?.data?['message'] as String? ?? tr('common.networkError');
      return (false, msg);
    } catch (e) {
      return (false, tr('auth.updateFailed', [e]));
    }
  }

  /// 上传头像
  /// 调用 POST /users/{userId}/avatar，字段名 file
  Future<(bool, String?)> uploadAvatar(MultipartFile file) async {
    final userId = state.user?.id;
    if (userId == null || userId == 0) {
      return (false, tr('auth.noUserInfo'));
    }
    try {
      final form = FormData.fromMap({'file': file});
      final resp = await _dio.post(
        '/users/$userId/avatar',
        data: form,
        options: Options(contentType: 'multipart/form-data'),
      );
      final apiResp = ApiResponse.fromJson(
        resp.data,
        (d) => d as Map<String, dynamic>,
      );
      if (apiResp.isSuccess && apiResp.data != null) {
        final avatarUrl = apiResp.data!['avatar_url'] as String? ?? '';
        // 本地同步更新头像
        final updated = UserModel(
          id: state.user!.id,
          username: state.user!.username,
          name: state.user!.name,
          phone: state.user!.phone,
          avatarUrl: avatarUrl,
          deptId: state.user!.deptId,
          roleId: state.user!.roleId,
          language: state.user!.language,
          status: state.user!.status,
          lastLoginAt: state.user!.lastLoginAt,
          department: state.user!.department,
          role: state.user!.role,
        );
        state = AuthState(isLoggedIn: true, user: updated);
        return (true, avatarUrl);
      }
      return (false, errMessage(apiResp.code, apiResp.message));
    } on DioException catch (e) {
      final msg = e.response?.data?['message'] as String? ?? tr('common.networkError');
      return (false, msg);
    } catch (e) {
      return (false, tr('auth.uploadFailed', [e]));
    }
  }

  /// 刷新用户信息
  Future<void> refreshProfile() async {
    await _loadProfile();
  }
}

/// 认证 Provider（riverpod 3.x NotifierProvider）
final authProvider = NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);
