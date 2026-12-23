#ifndef FLUTTER_PLUGIN_PERMISSION_HANDLER_WINDOWS_PLUGIN_H_
#define FLUTTER_PLUGIN_PERMISSION_HANDLER_WINDOWS_PLUGIN_H_

#include <flutter_plugin_registrar.h>

#ifdef FLUTTER_PLUGIN_IMPL
#define FLUTTER_PLUGIN_EXPORT __declspec(dllexport)
#else
#define FLUTTER_PLUGIN_EXPORT __declspec(dllimport)
#endif

#if defined(__cplusplus)
extern "C" {
#endif

// 桩实现：不提供任何实际功能，仅满足插件注册符号要求
FLUTTER_PLUGIN_EXPORT void PermissionHandlerWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);

#if defined(__cplusplus)
}  // extern "C"
#endif

#endif  // FLUTTER_PLUGIN_PERMISSION_HANDLER_WINDOWS_PLUGIN_H_
