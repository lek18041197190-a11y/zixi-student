/// 系统托盘 —— 移动端 no-op 桩
///
/// 学生端为三端 APP，无系统托盘形态；教师端 notification_service
/// 新消息路径调用的托盘闪烁在此以空实现保形（call site 不做手术）。
class TrayService {
  TrayService._();
  static final TrayService instance = TrayService._();

  /// 托盘图标闪烁提醒（PC 端行为，移动端 no-op）
  void flash({String? message}) {}

  /// 语言切换后刷新托盘菜单文案（PC 端行为，移动端 no-op）
  Future<void> refreshMenu() async {}
}
