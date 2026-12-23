import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../navigation/root_navigator_key.dart';
import '../storage/server_config.dart';
import '../storage/token_storage.dart';
import '../utils/diag_log.dart';
import '../window/window_geometry.dart';
import 'api_response.dart';

/// SSL 全局信任：私有化部署场景，用户自填服务器地址（IP 或域名），
/// 证书可能是自签、内网 CA 签发、或 IP 访问导致 Hostname mismatch，
/// 严格校验会导致所有 HTTPS 请求静默失败（PC/Android 均受影响）。
/// 信任所有证书是业界私有化部署的标准做法（桌面端 WebView/electron 同理）。
class _TrustAllCertificates extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
  }
}

/// 应用启动时注入（main() 中调用）
void installSslTrustAll() {
  HttpOverrides.global = _TrustAllCertificates();
}

/// 单飞刷新锁（模块级）：并发触发时共享同一次刷新请求。
/// 注意：并发 refresh 会使先返回的新 access token 被后返回的顶掉，
/// 必须全局收敛为一把锁——HTTP 拦截器与 WS 客户端共用同一实现，
/// 各自为政会导致两把锁互不感知、互相顶 token（2026-08-26 修复）
Future<bool>? _refreshingAccessToken;

/// 刷新 access token（单飞）：HTTP 拦截器与 WS 客户端共用。
/// WS 不经过 Dio 拦截器（token 走 query 参数），过期后只能靠这里主动刷新
Future<bool> refreshAccessToken(TokenStorage tokenStorage) {
  if (_refreshingAccessToken != null) {
    diagLog('AUTH', 'refreshAccessToken: single-flight in progress, sharing');
  }
  return _refreshingAccessToken ??= _doRefreshAccessToken(tokenStorage)
      .whenComplete(() => _refreshingAccessToken = null);
}

/// 裸 Dio（绕过拦截器）：token 刷新、刷新后重试用。
/// 必须带超时——无超时的裸 Dio 一旦底层挂死，单飞刷新锁会让所有
/// 触发 20002 的请求永久等待且无 TCP 连接（PC 端聊天记录静默挂死根因）
Dio _bareDio() => Dio(BaseOptions(
      baseUrl: ServerConfig.instance.apiBaseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ));

Future<bool> _doRefreshAccessToken(TokenStorage tokenStorage) async {
  diagLog('AUTH', '_doRefreshAccessToken: start');
  final rt = tokenStorage.refreshToken;
  if (rt == null || rt.isEmpty) {
    diagLog('AUTH', '_doRefreshAccessToken: no refresh token, false');
    return false;
  }
  try {
    diagLog('AUTH', '_doRefreshAccessToken: POST ${ServerConfig.instance.apiBaseUrl}/auth/refresh');
    final resp = await _bareDio()
        .post('/auth/refresh', data: {'refresh_token': rt});
    final body = resp.data;
    if (body is Map && body['code'] == 0 && body['data'] is Map) {
      final newAccess = body['data']['access_token'] as String?;
      final newRefresh = body['data']['refresh_token'] as String? ?? rt;
      if (newAccess == null || newAccess.isEmpty) return false;
      await tokenStorage.saveTokens(newAccess, newRefresh);
      diagLog('AUTH', '_doRefreshAccessToken: saved new tokens, true');
      return true;
    }
  } catch (e) {
    diagLog('AUTH', '_doRefreshAccessToken: ERROR $e');
  }
  return false;
}

/// Dio 网络客户端 Provider
final dioProvider = Provider<Dio>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);

  diagLog('DIO', 'dioProvider CREATING new Dio, baseUrl=${ServerConfig.instance.apiBaseUrl}');
  final dio = Dio(BaseOptions(
    baseUrl: ServerConfig.instance.apiBaseUrl,
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 30),
    sendTimeout: const Duration(seconds: 30),
    headers: {'Content-Type': 'application/json'},
  ));

  // 私有化内网部署：强制直连，禁用系统代理。
  // Windows 上 HttpClient 默认读 IE/系统代理设置，公安内网机器常配有
  // 代理/WPAD，内网地址绕行代理会显著超时——PC 端请求比安卓慢的典型根因。
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      client.findProxy = null; // 直连
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) => true; // 自签信任
      return client;
    },
  );

  // Token 拦截器：自动注入 Authorization 头
  dio.interceptors.add(TokenInterceptor(tokenStorage: tokenStorage));

  // 日志拦截器：仅 debug 开启。
  // 之前无条件全量打印响应体（release 也执行），Windows 控制台同步写出
  // 严重拖慢请求与 UI——PC 端聊天记录加载慢的主要根因之一。
  if (kDebugMode) {
    dio.interceptors.add(LogInterceptor(
      request: true,
      requestHeader: false,
      responseHeader: false,
      responseBody: false, // 不打印响应体（量大）
      error: true,
      logPrint: (obj) => debugPrint('[DIO] $obj'),
    ));
  }

  return dio;
});

/// Token 拦截器：请求前注入 Authorization；响应中处理鉴权失败
///
/// 后端约定（server/pkg/errcode/errcode.go）：鉴权失败一律 HTTP 200 +
/// 业务码（20001 未授权 / 20002 Token过期 / 20006 Refresh无效），
/// 并非 HTTP 401 — 只监听 401 的刷新逻辑在这套后端上从未生效，
/// token 过期后所有请求都会静默失败（2026-08-19 修复）。
class TokenInterceptor extends Interceptor {
  final TokenStorage tokenStorage;
  TokenInterceptor({required this.tokenStorage});

  /// 鉴权失败业务码（对齐后端 errcode）
  static const int _codeTokenExpired = 20002;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    // 登录/刷新接口不需要 token
    final path = options.path;
    diagLog('REQ', 'onRequest $path');
    if (path.contains('/auth/login') || path.contains('/auth/refresh')) {
      return handler.next(options);
    }

    final token = tokenStorage.accessToken;
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    } else {
      diagLog('REQ', 'onRequest $path NO TOKEN');
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) async {
    final code = response.data is Map ? response.data['code'] : null;
    diagLog('RSP', 'onResponse ${response.requestOptions.path} code=$code');
    // 仅 20002（Token过期）可刷新救回；其他业务码正常交付
    if (code != _codeTokenExpired) return handler.next(response);
    diagLog('AUTH', 'onResponse ${response.requestOptions.path}: 20002 token expired, refreshing');

    final opts = response.requestOptions;

    // 刷新后的新 token 仍被拒（被顶号/账号禁用）：会话确定失效，
    // 不能无限重试 → 清登录态回登录页，原响应照常交付
    if (opts.extra['__auth_retried'] == true) {
      await _sessionDead(handler, response);
      return;
    }

    final refreshed = await refreshAccessToken(tokenStorage);
    if (!refreshed) {
      await _sessionDead(handler, response);
      return;
    }

    // 用新 token 重试一次（裸 Dio，避免拦截器递归）
    diagLog('AUTH', 'onResponse: refreshed, retrying once with new token');
    try {
      opts.extra['__auth_retried'] = true;
      opts.headers['Authorization'] = 'Bearer ${tokenStorage.accessToken}';
      final retryResp = await _bareDio().fetch(opts);
      diagLog('AUTH', 'onResponse: retry ok');
      handler.resolve(retryResp);
    } catch (e) {
      diagLog('AUTH', 'onResponse: retry ERROR $e');
      handler.next(response);
    }
  }

  /// 会话失效提示防重入（并发请求同时失败只跳转一次）
  static bool _sessionDeadPrompting = false;

  /// 会话失效：清登录态并自动返回登录页。
  /// 触发场景：顶号（新设备登录踢掉旧会话）/ 长时间挂机后 refresh token
  /// 被服务器撤销——不再弹框等用户确认，直接跳登录页重新登录
  Future<void> _sessionDead(
      ResponseInterceptorHandler handler, Response response) async {
    await tokenStorage.clear();
    final ctx = rootNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted && !_sessionDeadPrompting) {
      _sessionDeadPrompting = true;
      try {
        ctx.go('/login');
        // PC 端：主窗缩回登录小窗（微信 PC 同款观感）
        shrinkWindowToLogin();
      } finally {
        _sessionDeadPrompting = false;
      }
    }
    handler.next(response);
  }

  /// 单飞刷新入口见顶层 refreshAccessToken()（与 WS 客户端共用同一把锁）

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    diagLog('ERR', 'onError ${err.requestOptions.path} type=${err.type} msg=${err.message}');
    // 真实 HTTP 401（网关/代理层拒绝，业务层走 onResponse 的 20002 分支）
    // 与 onResponse 共享 __auth_retried 标记：同一请求只允许一次刷新重试，
    // 防止"刷新成功但新 token 仍被拒"时无限循环
    if (err.response?.statusCode == 401 &&
        err.requestOptions.extra['__auth_retried'] != true) {
      err.requestOptions.extra['__auth_retried'] = true;
      final refreshed = await refreshAccessToken(tokenStorage);
      if (refreshed) {
        try {
          final opts = err.requestOptions;
          opts.headers['Authorization'] = 'Bearer ${tokenStorage.accessToken}';
          final retryResp = await _bareDio().fetch(opts);
          return handler.resolve(retryResp);
        } catch (_) {}
      } else {
        // 刷新失败（refresh token 也失效）：清除 token
        await tokenStorage.clear();
      }
    }
    handler.next(err);
  }
}

/// 通用 GET 请求
Future<ApiResponse<T>> getRequest<T>(
  Dio dio,
  String path, {
  Map<String, dynamic>? query,
  T Function(dynamic)? fromJsonT,
}) async {
  final resp = await dio.get(path, queryParameters: query);
  return ApiResponse.fromJson(resp.data, fromJsonT);
}

/// 通用 POST 请求
Future<ApiResponse<T>> postRequest<T>(
  Dio dio,
  String path, {
  dynamic data,
  T Function(dynamic)? fromJsonT,
}) async {
  final resp = await dio.post(path, data: data);
  return ApiResponse.fromJson(resp.data, fromJsonT);
}

/// 通用 PUT 请求
Future<ApiResponse<T>> putRequest<T>(
  Dio dio,
  String path, {
  dynamic data,
  T Function(dynamic)? fromJsonT,
}) async {
  final resp = await dio.put(path, data: data);
  return ApiResponse.fromJson(resp.data, fromJsonT);
}

/// 通用 DELETE 请求
Future<ApiResponse<T>> deleteRequest<T>(
  Dio dio,
  String path, {
  Map<String, dynamic>? query,
  T Function(dynamic)? fromJsonT,
}) async {
  final resp = await dio.delete(path, queryParameters: query);
  return ApiResponse.fromJson(resp.data, fromJsonT);
}
