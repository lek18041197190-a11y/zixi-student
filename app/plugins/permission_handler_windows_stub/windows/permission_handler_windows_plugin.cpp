#include "include/permission_handler_windows/permission_handler_windows_plugin.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <windows.h>

// 空实现：Windows 桌面端不需要运行时权限请求
// 应用层在 Dart 代码中已对桌面平台直接返回 true

void PermissionHandlerWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  // 不注册任何方法通道，保持为空桩
}
