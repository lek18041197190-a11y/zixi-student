/// 应用常量
///
/// 环境配置说明：
/// - 服务器地址（API/WS/LiveKit）由 ServerConfig 运行时管理，
///   用户可在登录页填写，持久化到 SharedPreferences。
/// - 编译时仍可通过 --dart-define 注入默认值，但优先使用 ServerConfig。
///
/// 编译命令示例：
///   flutter run
///   flutter build windows --release
class AppConstants {
  AppConstants._();

  /// 环境标识（dev/prod）
  static const String env = String.fromEnvironment('ENV', defaultValue: 'dev');

  /// 是否生产环境
  static bool get isProd => env == 'prod';

  /// 存储 Key
  static const String keyAccessToken = 'access_token';
  static const String keyRefreshToken = 'refresh_token';
  static const String keyUserInfo = 'user_info';

  /// 会议容量上限（与后端一致）
  static const int maxParticipants = 100;
  static const int maxVideo = 60;
  static const int maxAudio = 10;

  /// 分页
  static const int defaultPageSize = 20;

  /// WebSocket 心跳间隔（秒）
  /// 20s：与服务端 60s 心跳超时留 3 个周期余量，单次心跳丢包不会被判掉线
  static const int wsHeartbeatInterval = 20;

  /// WebSocket 服务端静默超时（毫秒）
  /// 超过该时长未收到服务端任何下行数据（含心跳 ack）即判定半开连接，
  /// 主动断开重连。取 2.5 个心跳周期：正常 ack 在 20s 内必回，
  /// 连丢 2 个心跳仍留半周期余量防网络抖动误判
  static const int wsSilenceTimeoutMs = 50000;

  /// WebSocket 重连间隔（秒）
  static const int wsReconnectInterval = 5;
}
