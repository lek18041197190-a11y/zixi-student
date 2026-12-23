/// 窗口几何管理 —— 移动端 no-op 桩
///
/// 学生端为 Android/鸿蒙/iOS 三端 APP，无桌面发布形态（Windows 仅作
/// 开发调试载体，不做窗口管理）。教师端 login_page/auth_provider/dio_client
/// 登录流程中的窗口收缩/展开调用点在此以空实现保形，call site 不做手术；
/// M1 接入学生端首页路由时再统一清理调用点。
library;

/// 登录成功：登录小窗展开为主窗口（PC 端行为，移动端 no-op）
void expandWindowToMain() {}

/// 登出：主窗缩回登录小窗（PC 端行为，移动端 no-op）
void shrinkWindowToLogin() {}
