import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show NotificationResponse, NotificationResponseType;

/// 鸿蒙本地通知直连通道（绕开 flutter_local_notifications 的 ohos Dart API）
///
/// 背景：flutter_local_notifications 的鸿蒙适配 fork（19.5.0-ohos-1.0.0）
/// 内部使用 flutter_ohos 框架的 TargetPlatform.ohos，只能在鸿蒙构建下编译；
/// 而本应用的通知服务需要同一份代码在标准依赖（Android/iOS/Windows/H5）与
/// 鸿蒙依赖下都能编译。fork 的 ohos 实现本质是标准 MethodChannel 协议
/// （通道 dexterous.com/flutter/local_notifications，与 Android/iOS/Windows
/// 同通道），这里按其 wire 协议直连原生 ohos 插件（ArkTS 侧由 fork 的
/// ohos/ 平台目录实现，鸿蒙构建时由插件注册表自动注册）。标准平台不会
/// 触达本类任何方法。
///
/// wire 协议对照（来源 fork lib/src/platform_flutter_local_notifications.dart
/// 的 OhosFlutterLocalNotificationsPlugin 及 ohos/method_channel_mappers.dart）：
/// - initialize  → {'defaultIcon': String}（ohos 工程 $media 资源名）
/// - show        → {'id','title','body','payload','platformSpecifics'}
/// - cancel      → {'id','tag'}
/// - requestNotificationsPermission → 无参
/// - 回调        → native 调 'didReceiveNotificationResponse'，
///                 {'notificationId','actionId','input','payload',
///                  'notificationResponseType'}
class OhosNotificationChannel {
  OhosNotificationChannel._();

  static final OhosNotificationChannel instance = OhosNotificationChannel._();

  static const MethodChannel _channel =
      MethodChannel('dexterous.com/flutter/local_notifications');

  /// 通知点击回调（对应 initialize 传入的 onDidReceiveNotificationResponse）
  void Function(NotificationResponse response)? onTap;

  /// 初始化（对应 fork OhosInitializationSettings(defaultIcon) +
  /// OhosFlutterLocalNotificationsPlugin.initialize）
  Future<bool> initialize({required String defaultIcon}) async {
    _channel.setMethodCallHandler(_handleMethod);
    return await _channel.invokeMethod<bool>(
          'initialize',
          <String, Object>{'defaultIcon': defaultIcon},
        ) ??
        false;
  }

  /// 请求通知权限（映射原生 requestEnableNotification）
  Future<bool?> requestNotificationsPermission() =>
      _channel.invokeMethod<bool>('requestNotificationsPermission');

  /// 显示通知（对应 fork OhosFlutterLocalNotificationsPlugin.show）
  Future<void> show(
    int id,
    String? title,
    String? body, {
    required Map<String, Object?> platformSpecifics,
    String? payload,
  }) {
    return _channel.invokeMethod('show', <String, Object?>{
      'id': id,
      'title': title,
      'body': body,
      'payload': payload ?? '',
      'platformSpecifics': platformSpecifics,
    });
  }

  /// 构造 platformSpecifics（对应 fork OhosNotificationDetails.toMap()，
  /// 字段与默认值逐一对照 fork method_channel_mappers.dart；
  /// 本应用仅用 SOCIAL_COMMUNICATION 槽位的常规通知，样式类字段固定默认值）
  static Map<String, Object?> details({
    required int slotType,
    String? slotDesc,
    required int importance,
    bool playSound = true,
    bool enableVibration = true,
    bool ongoing = false,
    bool autoCancel = true,
    bool fullScreenIntent = false,
  }) {
    return <String, Object?>{
      'slotType': slotType,
      'slotDesc': slotDesc,
      'icon': null,
      'importance': importance,
      'playSound': playSound,
      'enableVibration': enableVibration,
      'enableLights': false,
      'vibrationPattern': null,
      'groupKey': null,
      'autoCancel': autoCancel,
      'ongoing': ongoing,
      'silent': false,
      'colorAlpha': null,
      'colorRed': null,
      'colorGreen': null,
      'colorBlue': null,
      'onlyAlertOnce': false,
      'showWhen': true,
      'when': null,
      'usesChronometer': false,
      'chronometerCountDown': false,
      'slotShowBadge': true,
      'showProgress': false,
      'maxProgress': 0,
      'progress': 0,
      'indeterminate': false,
      'ledColorAlpha': null,
      'ledColorRed': null,
      'ledColorGreen': null,
      'ledColorBlue': null,
      'slotAction': 0, // OhosNotificationSlotAction.createIfNotExists
      'timeoutAfter': null,
      'fullScreenIntent': fullScreenIntent,
      'subText': null,
      'tag': null,
      'colorized': false,
      'badgeNumber': null,
      'lockscreenVisibility': null,
      'bypassDnd': null,
      'isFloatingIcon': null,
      // 默认样式（OhosNotificationStyle.defaultStyle）
      'style': 0,
      'styleInformation': <String, Object?>{
        'htmlFormatContent': false,
        'htmlFormatTitle': false,
      },
    };
  }

  Future<dynamic> _handleMethod(MethodCall call) async {
    switch (call.method) {
      case 'didReceiveNotificationResponse':
        final args = call.arguments as Map?;
        onTap?.call(NotificationResponse(
          id: args?['notificationId'] as int?,
          actionId: args?['actionId'] as String?,
          input: args?['input'] as String?,
          payload: args?['payload'] as String?,
          notificationResponseType: NotificationResponseType
              .values[(args?['notificationResponseType'] as int?) ?? 0],
        ));
        break;
    }
    return null;
  }
}
