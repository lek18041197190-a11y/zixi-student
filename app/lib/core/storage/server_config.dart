import 'package:shared_preferences/shared_preferences.dart';

/// 服务器地址配置（运行时可变，持久化到 SharedPreferences）
///
/// 学生端与教师端（行知数学）的差异：
/// - 服务器固定为 zixi.lk36524.com（学生端免填地址，登录页不展示 host 输入框）
/// - LiveKit 走 nginx 同域 /rtc 反代（wss 443），不再直连 7880
/// - 无 H5 免安装参会链接（教师端特性，学生端不需要）
/// - 无 obsoleteHosts/legacyMap 历史包袱（新应用首发，无存量用户旧地址）
class ServerConfig {
  ServerConfig._();
  static final ServerConfig instance = ServerConfig._();

  static late SharedPreferences _prefs;
  static const _keyServerHost = 'server_host';

  /// 由 main() 启动时调用，注入已初始化的 SharedPreferences
  static void init(SharedPreferences prefs) {
    _prefs = prefs;
  }

  /// 默认服务器 host（不含协议和路径）
  /// 学生端固定域名免填地址；换域名时改此常量并重新发版
  static const String defaultHost = 'zixi.lk36524.com';

  /// 当前服务器 host（保留覆盖能力：私有化部署场景可在登录页改）
  String get host {
    final saved = _prefs.getString(_keyServerHost);
    if (saved == null || saved.isEmpty) return defaultHost;
    return saved;
  }

  /// 保存服务器 host（默认流程不调用；私有化部署预留）
  Future<void> setHost(String host) async {
    await _prefs.setString(_keyServerHost, host);
  }

  /// 从 host 中提取 IP/域名部分（去掉端口）
  /// 如 "192.168.1.100:8080" → "192.168.1.100"
  String get _hostWithoutPort {
    final h = host;
    if (h.contains(':')) {
      return h.split(':').first;
    }
    return h;
  }

  /// 判断是否使用 HTTPS
  /// host 不带端口（域名访问，走 Nginx 443）→ true（https/wss）
  /// host 带端口（IP 直连）→ false（http/ws）
  bool get _useHttps => !host.contains(':');

  /// 后端 API 基础地址
  /// 域名访问：https://zixi.lk36524.com/api/v1（走 443，Nginx 反代）
  /// 注意：host 为空时必须返回合法占位 URL——Dio 的 BaseOptions 会校验
  /// baseUrl 合法性，空串直接抛异常 → 根组件构建失败全屏灰屏
  /// （教师端 2.0.14 线上事故同因，占位兜底不可省）
  String get apiBaseUrl {
    final h = host;
    if (h.isEmpty) return 'http://127.0.0.1';
    return '${_useHttps ? 'https' : 'http'}://$h/api/v1';
  }

  /// WebSocket 基础地址
  /// 域名访问：wss://zixi.lk36524.com/ws（走 443，Nginx 反代）
  /// 同 apiBaseUrl：空 host 用合法占位，避免非法 URL
  String get wsBaseUrl {
    final h = host;
    if (h.isEmpty) return 'ws://127.0.0.1';
    return '${_useHttps ? 'wss' : 'ws'}://$h/ws';
  }

  /// LiveKit 服务器地址
  /// 学生端走 nginx 同域 /rtc 反代（wss 443，与 H5 现状一致）；
  /// IP 直连（带端口）场景回退 `ws://<host>:7880`（LiveKit 原生端口）
  String get livekitUrl {
    if (_useHttps) return 'wss://$host/rtc';
    return 'ws://$_hostWithoutPort:7880';
  }

  /// 静态资源访问基础地址（Nginx 伺服 /uploads）
  String get _staticBaseUrl => '${_useHttps ? 'https' : 'http'}://$host';

  /// 将后端返回的相对资源路径（如 /uploads/files/1/x.jpg）
  /// 转换为完整可访问的绝对 URL；已是绝对地址或为空则原样返回
  String resolveUrl(String url) {
    if (url.isEmpty) return url;
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    return '$_staticBaseUrl$url';
  }
}
