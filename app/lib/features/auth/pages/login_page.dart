import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/i18n/i18n_core.dart';
import '../../../core/router/app_router.dart';
import '../../../core/storage/server_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/window/window_geometry.dart';
import '../providers/auth_provider.dart';

/// 桌面端标记（登录小窗模式：窗口本身就是卡片，去掉外层渐变与卡片壳）
bool get _isDesktop =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// 登录页
/// - 移动端：渐变背景 + 居中白色登录卡片
/// - PC 端：登录窗口已是 280×400 小窗（见 main()），页面直接铺满小窗，
///   无外层渐变/卡片（修复"小卡片外面一大块空白"问题）
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _serverHostController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _obscurePassword = true;

  // 记住账号密码（微信同款）：账号默认勾选，密码默认不勾选
  bool _rememberUsername = true;
  bool _rememberPassword = false;

  static const _kRememberUsername = 'login_remember_username';
  static const _kRememberPassword = 'login_remember_password';
  static const _kSavedUsername = 'login_saved_username';
  static const _kSavedPassword = 'login_saved_password';

  @override
  void initState() {
    super.initState();
    // 预填已保存的服务器地址（首次为默认值）
    _serverHostController.text = ServerConfig.instance.host;
    _restoreSavedCredentials();
  }

  /// 恢复记住的账号密码
  Future<void> _restoreSavedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _rememberUsername = prefs.getBool(_kRememberUsername) ?? true;
      _rememberPassword = prefs.getBool(_kRememberPassword) ?? false;
      if (_rememberUsername) {
        _usernameController.text = prefs.getString(_kSavedUsername) ?? '';
      }
      if (_rememberPassword && _rememberUsername) {
        _passwordController.text = prefs.getString(_kSavedPassword) ?? '';
      }
      if (mounted) setState(() {});
    } catch (_) {
      // 恢复失败静默（手动输入即可）
    }
  }

  /// 登录成功后保存账号密码
  Future<void> _persistCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kRememberUsername, _rememberUsername);
      await prefs.setBool(_kRememberPassword, _rememberPassword);
      if (_rememberUsername) {
        await prefs.setString(_kSavedUsername, _usernameController.text.trim());
        if (_rememberPassword) {
          await prefs.setString(_kSavedPassword, _passwordController.text);
        } else {
          await prefs.remove(_kSavedPassword);
        }
      } else {
        await prefs.remove(_kSavedUsername);
        await prefs.remove(_kSavedPassword);
      }
    } catch (_) {
      // 保存失败静默
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _serverHostController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) return;

    // 先保存服务器地址，再执行登录（Dio/WsClient 会读取最新值）
    final host = _serverHostController.text.trim();
    await ServerConfig.instance.setHost(host);

    final success = await ref.read(authProvider.notifier).login(
          _usernameController.text.trim(),
          _passwordController.text,
        );

    if (success && mounted) {
      // 保存"记住账号/密码"选择
      _persistCredentials();
      // PC 端：登录小窗展开为主窗口（记忆尺寸优先，居中）
      expandWindowToMain();
      context.go(RouteName.home);
    }
  }

  /// 构建登录表单字段
  Widget _buildLoginField({
    required TextEditingController controller,
    required String label,
    required String hint,
    bool obscure = false,
    Widget? suffix,
    String? Function(String?)? validator,
    TextInputAction? textInputAction,
    void Function(String)? onFieldSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.text2,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        TextFormField(
          controller: controller,
          obscureText: obscure,
          validator: validator,
          textInputAction: textInputAction,
          onFieldSubmitted: onFieldSubmitted,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: AppTheme.text3, fontSize: 13),
            filled: false,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AppTheme.border, width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide:
                  const BorderSide(color: AppTheme.brand, width: 1.5),
            ),
            suffixIcon: suffix,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);

    // 登录表单内容（桌面小窗与移动卡片共用）
    final formContent = Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Logo + 品牌名 + 口号
          SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset('assets/logo.png',
                      width: 56, height: 56, fit: BoxFit.contain),
                ),
                const SizedBox(height: 10),
                const Text(
                  '云习习',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.text,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  '知行合一 · 以数明道',
                  style: TextStyle(
                    color: AppTheme.text2,
                    fontSize: 11,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // 机构介绍入口（登录前后均可查看）
          SizedBox(
            width: double.infinity,
            child: GestureDetector(
              onTap: () => context.push(RouteName.orgIntro),
              child: const Text(
                '了解行知数学 ›',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.brand,
                  fontSize: 12,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // 服务器地址
          _buildLoginField(
            controller: _serverHostController,
            label: tr('auth.serverAddress'),
            hint: tr('auth.serverAddressHint'),
            validator: (v) => (v == null || v.trim().isEmpty)
                ? tr('auth.serverAddressEmpty')
                : null,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 10),
          // 账号
          _buildLoginField(
            controller: _usernameController,
            label: tr('auth.username'),
            hint: tr('auth.usernameEmpty'),
            validator: (v) =>
                (v == null || v.isEmpty) ? tr('auth.usernameEmpty') : null,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 10),
          // 密码
          _buildLoginField(
            controller: _passwordController,
            label: tr('auth.password'),
            hint: tr('auth.passwordEmpty'),
            obscure: _obscurePassword,
            suffix: IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(_obscurePassword
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined),
              onPressed: () {
                setState(() {
                  _obscurePassword = !_obscurePassword;
                });
              },
            ),
            validator: (v) =>
                (v == null || v.isEmpty) ? tr('auth.passwordEmpty') : null,
            onFieldSubmitted: (_) => _login(),
          ),
          const SizedBox(height: 8),
          // 记住账号 / 记住密码（微信同款：账号默认勾，密码默认不勾）
          // Wrap：窄窗下长语言文案自动折行，防横向溢出
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              InkWell(
                onTap: () {
                  setState(() {
                    _rememberUsername = !_rememberUsername;
                    // 取消记住账号时联动取消记住密码
                    if (!_rememberUsername) _rememberPassword = false;
                  });
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _rememberUsername
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 16,
                      color:
                          _rememberUsername ? AppTheme.brand : AppTheme.text3,
                    ),
                    const SizedBox(width: 4),
                    Text(tr('auth.rememberUsername'),
                        style: const TextStyle(fontSize: 11)),
                  ],
                ),
              ),
              InkWell(
                onTap: () {
                  setState(() {
                    _rememberPassword = !_rememberPassword;
                    // 记住密码要求同时记住账号
                    if (_rememberPassword) _rememberUsername = true;
                  });
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _rememberPassword
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 16,
                      color:
                          _rememberPassword ? AppTheme.brand : AppTheme.text3,
                    ),
                    const SizedBox(width: 4),
                    Text(tr('auth.rememberPassword'),
                        style: const TextStyle(fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          if (authState.error != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline,
                      color: AppTheme.danger, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      authState.error!,
                      style:
                          const TextStyle(color: AppTheme.danger, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          // 登录按钮
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: authState.isLoading ? null : _login,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.brand,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                textStyle:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              child: authState.isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(tr('auth.loginButton')),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Text(
              tr('auth.slogan'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.text3,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );

    // ===== PC 端：登录窗口已是 280×400 小窗，表单直接铺满（无外层空白）=====
    if (_isDesktop) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: formContent,
          ),
        ),
      );
    }

    // ===== 移动端：渐变背景 + 居中白色登录卡片 =====
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1E3A8A), Color(0xFF2563EB), Color(0xFF3B82F6)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: 360, minWidth: 300),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24, vertical: 24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.15),
                        blurRadius: 30,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: formContent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
