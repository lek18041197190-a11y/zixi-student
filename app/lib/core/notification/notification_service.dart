import 'dart:async';
import 'dart:io';

import 'package:flutter_app_badger/flutter_app_badger.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ohos_notification_channel.dart';
import '../i18n/i18n_core.dart';
import '../router/app_router.dart';
import '../tray/tray_service.dart';
import '../../features/im/models/conversation_model.dart';
import '../../features/im/pages/chat_page.dart';
import '../../features/mine/pages/notification_center_page.dart';

/// 本地通知服务 — 内网环境无第三方推送通道的替代方案
///
/// Android：
///   - 前台：当前聊天页消息不弹通知，其他会话弹横幅（声音/震动受设置控制）
///   - 后台：前台服务保活 WS，收到消息弹通知，点击直达聊天页
/// Windows(PC)：
///   - toast 通知 + audioplayers 播放提示音（响一声）
///
/// 所有开关来自"我的-消息通知"设置页（SharedPreferences）。
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  AudioPlayer? _soundPlayer;

  /// Android 前台服务通道（须与 android MainActivity.kt 的 CHANNEL 常量一致）
  static const _keepAlive = MethodChannel('com.zixi.student/keepalive');

  /// 当前打开的聊天会话 ID（ChatPage 进入/退出时设置）
  /// 前台时该会话的新消息不弹通知（正在看着聊天页）
  int? currentConversationId;

  /// 各会话当前打开的 ChatPage 实例数
  /// 会议室聊天抽屉内嵌 ChatPage 与通知跳转的 ChatPage 可能并存，
  /// 单值标记会互相覆盖，用计数保证全部实例退出后才恢复通知
  final Map<int, int> _openConvCounts = {};

  /// ChatPage 挂载时登记（initState 调用）
  void enterConversation(int conversationId) {
    _openConvCounts[conversationId] =
        (_openConvCounts[conversationId] ?? 0) + 1;
    currentConversationId = conversationId;
    // 打开会话即视为已读：清掉该会话的通知栏通知
    // （通知数量式角标随之归零；数字式角标由 totalUnread 驱动）
    if (Platform.isAndroid || Platform.operatingSystem == 'ohos') {
      unawaited(cancelConversationNotifications(conversationId));
    }
  }

  /// ChatPage 注销时移除（dispose 调用）
  /// 仅当该会话没有其他打开实例时才清除当前标记
  void leaveConversation(int conversationId) {
    final n = (_openConvCounts[conversationId] ?? 0) - 1;
    if (n > 0) {
      _openConvCounts[conversationId] = n;
      return;
    }
    _openConvCounts.remove(conversationId);
    if (currentConversationId == conversationId) {
      currentConversationId =
          _openConvCounts.isEmpty ? null : _openConvCounts.keys.last;
    }
  }

  /// 会议进行中（MeetingRoomPage 挂载期间）
  /// Windows：LiveKit 会议音频持续占用音频设备，MediaEngine 播放/释放
  /// 提示音会与会议音频流竞争导致 UI 线程卡死，会议中不播提示音（仅 toast）
  bool isInMeeting = false;

  /// app 是否在后台
  bool isAppInBackground = false;

  /// 会话查找回调：通知点击跳转时获取完整 ConversationModel
  /// 由 im_provider 注册（从会话列表状态中查找）
  ConversationModel? Function(int conversationId)? conversationLookup;

  /// 全局导航 key：通知点击跳转用（main.dart 中注入）
  GlobalKey<NavigatorState>? navigatorKey;

  bool _initialized = false;

  // ============ Android 渠道：声音/震动开关组合 ============
  // 渠道创建后声音/震动不可修改，故按组合预建 4 个。
  // ID 带 v2 后缀：历史上渠道靠 show() 隐式自动创建，部分机型首次创建
  // 时设置未生效（无声无震），同名渠道无法覆盖更新——换 ID 强制走
  // 显式创建的正确设置
  static const _chSv = 'msg_sound_vibrate_v2'; // 有声+震动
  static const _chS = 'msg_sound_v2'; // 有声不震
  static const _chV = 'msg_vibrate_v2'; // 无声震动
  static const _chMute = 'msg_mute_v2'; // 无声无震

  /// 初始化（main 启动时调用一次）
  Future<void> init() async {
    if (_initialized) return;
    try {
      const androidInit =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      // Windows toast：未打包应用需提供 appName/AUMID/GUID
      const windowsInit = WindowsInitializationSettings(
        appName: '云习习',
        appUserModelId: 'com.zixi.student',
        guid: 'a3f2b8c4-5d6e-4f7a-8b9c-1d2e3f4a5b6c',
      );
      // iOS：横幅/声音/角标基础项不随初始化请求；
      // 运行时权限统一由 requestPermission() 按时机请求
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      // 鸿蒙：flutter_local_notifications 的 ohos Dart API 在适配 fork 内部
      // 使用 flutter_ohos 框架的 TargetPlatform.ohos，无法随标准依赖编译；
      // 这里直连 fork ohos 原生插件的 MethodChannel（wire 协议见
      // OhosNotificationChannel）。defaultIcon 为 ohos 工程 $media 资源名
      // （ArkTS 侧 getMediaByName 解析）
      if (Platform.operatingSystem == 'ohos') {
        await OhosNotificationChannel.instance
            .initialize(defaultIcon: 'icon');
        OhosNotificationChannel.instance.onTap = _onNotificationTap;
      } else {
        const initSettings = InitializationSettings(
          android: androidInit,
          windows: windowsInit,
          iOS: iosInit,
        );

        await _plugin.initialize(
          initSettings,
          onDidReceiveNotificationResponse: _onNotificationTap,
        );
      }

      if (Platform.isWindows) {
        _soundPlayer = AudioPlayer(playerId: 'notify_sound');
        await _soundPlayer!.setReleaseMode(ReleaseMode.stop);
      } else if (Platform.isAndroid) {
        await _createAndroidChannels();
        // 新消息提示音（sounds/msg.wav，settings_msg_sound 默认关）：
        // 与 Windows 复用同一播放实例（audioplayers 跨平台）
        _soundPlayer = AudioPlayer(playerId: 'notify_sound');
        await _soundPlayer!.setReleaseMode(ReleaseMode.stop);
      }

      // 冷启动清除上次退出遗留的角标（登录后由未读数重新驱动）
      unawaited(updateBadge(0));

      _initialized = true;
      debugPrint('[Notify] 通知服务初始化完成');
    } catch (e) {
      debugPrint('[Notify] 初始化失败: $e');
    }
  }

  /// 请求通知权限（Android 13+ / iOS / 鸿蒙；登录成功后调用）
  ///
  /// 鸿蒙映射 requestEnableNotification：首次调用弹系统授权框，
  /// 用户已授权/已拒绝过则直接返回结果；
  /// iOS 走 UNUserNotificationCenter 请求横幅/角标/声音授权
  Future<void> requestPermission() async {
    if (Platform.isAndroid) {
      try {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
        // Android 14+ 全屏来电权限（低版本系统调用为空操作）
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestFullScreenIntentPermission();
      } catch (e) {
        debugPrint('[Notify] 请求权限失败: $e');
      }
    } else if (Platform.isIOS) {
      try {
        await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      } catch (e) {
        debugPrint('[Notify] 请求权限失败: $e');
      }
    } else if (Platform.operatingSystem == 'ohos') {
      try {
        await OhosNotificationChannel.instance
            .requestNotificationsPermission();
      } catch (e) {
        debugPrint('[Notify] 请求权限失败: $e');
      }
    }
  }

  // ============ 桌面图标角标 ============

  /// 上次设置的角标值（无变化时跳过，减少无谓的厂商通道调用）
  int _lastBadge = -1;

  /// 更新桌面图标角标（未读消息总数，im_provider 未读变化时调用）
  ///
  /// Android 厂商桌面/iOS/ohos 支持（flutter_app_badger 适配版保留原平台
  /// 实现，三端统一走 FlutterAppBadger）；
  /// 原生 Pixel 桌面不支持角标，调用会静默失败，不影响主流程。
  /// 小米 MIUI 需用户在系统设置中开启"桌面角标"权限。
  Future<void> updateBadge(int count) async {
    if (!Platform.isAndroid &&
        !Platform.isIOS &&
        Platform.operatingSystem != 'ohos') {
      return;
    }
    if (count == _lastBadge) return;
    _lastBadge = count;
    try {
      await FlutterAppBadger.updateBadgeCount(count);
    } catch (e) {
      debugPrint('[Notify] 更新角标失败: $e');
    }
  }

  /// 显式创建 Android 通知渠道（Android 8+ 渠道设置只在创建时生效）
  ///
  /// 此前渠道靠 show() 隐式创建，部分机型首次创建时声音/震动设置
  /// 未随 details 应用（通知无声无震的根因之一）；显式注册后
  /// show() 走已存在的渠道，设置必然生效
  Future<void> _createAndroidChannels() async {
    final plugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (plugin == null) return;
    // 4 个消息渠道：声音/震动组合
    await plugin.createNotificationChannel(AndroidNotificationChannel(
      _chSv, tr('notify.channelSoundVibrate'),
      description: tr('notify.channelDescSoundVibrate'),
      importance: Importance.max,
      playSound: true, // 系统默认提示音
      enableVibration: true,
    ));
    await plugin.createNotificationChannel(AndroidNotificationChannel(
      _chS, tr('notify.channelSound'),
      description: tr('notify.channelDescSound'),
      importance: Importance.max,
      playSound: true,
      enableVibration: false,
    ));
    await plugin.createNotificationChannel(AndroidNotificationChannel(
      _chV, tr('notify.channelVibrate'),
      description: tr('notify.channelDescVibrate'),
      importance: Importance.max,
      playSound: false,
      enableVibration: true,
    ));
    await plugin.createNotificationChannel(AndroidNotificationChannel(
      _chMute, tr('notify.channelMute'),
      description: tr('notify.channelDescMute'),
      importance: Importance.max,
      playSound: false,
      enableVibration: false,
    ));
    // 来电渠道：铃声由原生 MediaPlayer 循环播放（不指定通知声防双声），
    // 震动作为原生循环震动的兜底
    await plugin.createNotificationChannel(AndroidNotificationChannel(
      _chCall, tr('notify.channelCall'),
      description: tr('notify.channelDescCall'),
      importance: Importance.max,
      playSound: false,
      enableVibration: true,
    ));
  }

  // ============ Android 通知 ID 管理（微信式：每条消息一条通知） ============
  // 国产 ROM（MIUI/EMUI/ColorOS 等）对同 ID 覆盖式通知不再响铃，且桌面
  // 角标普遍跟随通知数量（而非 setBadge API 设的数字）。每条消息用独立
  // 通知 ID：每条必响铃、角标自动随通知数增长，打开会话时清理归零。
  static const int _baseNotifId = 1000000; // 大于来电通知 ID 999900
  static const int _maxNotifsPerConv = 10; // 每会话通知栏保留上限
  int _notifSeq = 0;

  /// conversationId → 已发通知 ID 列表（尾 newest）
  final Map<int, List<int>> _convNotifIds = {};

  /// 为一条新消息分配通知 ID，并登记到会话（超上限时清最早的）
  int _allocNotifId(int conversationId) {
    final id = _baseNotifId + (_notifSeq++ % 1000000);
    final ids = _convNotifIds.putIfAbsent(conversationId, () => []);
    ids.add(id);
    while (ids.length > _maxNotifsPerConv) {
      final old = ids.removeAt(0);
      _plugin.cancel(old).catchError((_) {});
    }
    return id;
  }

  /// 清理某会话的全部通知（打开聊天页/登出时调用）
  Future<void> cancelConversationNotifications(int conversationId) async {
    final ids = _convNotifIds.remove(conversationId);
    if (ids == null) return;
    for (final id in ids) {
      try {
        await _plugin.cancel(id);
      } catch (_) {}
    }
  }

  /// 清理全部会话通知（登出时调用）
  Future<void> cancelAllNotifications() async {
    final convIds = List<int>.from(_convNotifIds.keys);
    for (final c in convIds) {
      await cancelConversationNotifications(c);
    }
  }

  /// 新消息入口（im_provider 的 message.new 事件调用）
  /// [conversationId] 会话 ID；[title] 发送人/会话名；[body] 消息预览文本
  Future<void> onNewMessage({
    required int conversationId,
    required String title,
    required String body,
  }) async {
    if (!_initialized) return;

    // 前台且正在该会话聊天页 → 不打扰
    if (!isAppInBackground && currentConversationId == conversationId) return;

    final prefs = await SharedPreferences.getInstance();
    // 总开关
    if (!(prefs.getBool('notify_msg') ?? true)) return;
    // 夜间免打扰 22:00 - 08:00
    if (prefs.getBool('notify_night_quiet') ?? false) {
      final hour = DateTime.now().hour;
      if (hour >= 22 || hour < 8) return;
    }
    final sound = prefs.getBool('notify_msg_sound') ?? true;
    final vibrate = prefs.getBool('notify_msg_vibrate') ?? true;
    final showDetail = prefs.getBool('notify_show_detail') ?? true;
    // 新消息提示音（应用内三连滴 msg.wav，默认关；开启后 Windows 替代
    // 原 notify.wav 提示音，Android 通知渠道切静音版防双声）
    final msgSound = prefs.getBool('settings_msg_sound') ?? false;

    final displayBody = showDetail ? body : tr('notify.receivedNewMessage');
    final payload = '$conversationId|$title';

    try {
      if (Platform.isAndroid) {
        // 应用内提示音开启时通知渠道静音（避免与 msg.wav 双声），
        // 震动不受影响
        final channelSound = sound && !msgSound;
        await _plugin.show(
          _allocNotifId(conversationId), // 每条消息独立通知（微信式）
          title,
          displayBody,
          NotificationDetails(
            android: AndroidNotificationDetails(
              _channelFor(channelSound, vibrate),
              tr('notify.newMessage'),
              importance: Importance.max,
              priority: Priority.high,
              category: AndroidNotificationCategory.message,
              vibrationPattern: vibrate
                  ? Int64List.fromList([0, 200, 100, 200])
                  : null,
              enableVibration: vibrate,
              playSound: channelSound,
              // 不指定 sound → 使用系统默认通知音
            ),
          ),
          payload: payload,
        );
        if (msgSound && !isInMeeting) await _playMsgSound();
      } else if (Platform.operatingSystem == 'ohos') {
        // 鸿蒙：SOCIAL_COMMUNICATION 槽位（社交通信类），show 时隐式创建；
        // 声音/震动开关随 details 生效
        await OhosNotificationChannel.instance.show(
          _allocNotifId(conversationId),
          title,
          displayBody,
          platformSpecifics: OhosNotificationChannel.details(
            // OhosNotificationSlotType.SOCIAL_COMMUNICATION
            slotType: 1,
            slotDesc: tr('notify.newMessage'),
            // OhosImportance.high
            importance: 4,
            playSound: sound,
            enableVibration: vibrate,
          ),
          payload: payload,
        );
        if (msgSound && !isInMeeting) await _playMsgSound();
      } else if (Platform.isWindows) {
        // 托盘图标闪烁提醒
        TrayService.instance.flash(message: title);
        // 新消息提示音（settings_msg_sound，默认关；会议中不播，
        // 避免与会议音频竞争）
        if (msgSound && !isInMeeting) await _playMsgSound();
        // toast 通知（Windows 自带系统提示音，无法独立关闭，
        // 用户关提示音开关时只跳过 msg.wav，toast 仍显示）
        await _plugin.show(
          conversationId,
          title,
          displayBody,
          const NotificationDetails(
            windows: WindowsNotificationDetails(),
          ),
          payload: payload,
        );
      }
    } catch (e) {
      debugPrint('[Notify] 发送通知失败: $e');
    }
  }

  // ============ 通用本地 toast（系统级提示） ============

  /// 通用 toast 提示（Windows 右下角通知）
  /// 不走消息通知开关/免打扰过滤：仅用于系统级提示（如最小化到托盘提醒）
  static const int _toastNotifId = 999800;
  Future<void> showLocalToast(String title, String body) async {
    if (!_initialized || kIsWeb || !Platform.isWindows) return;
    try {
      await _plugin.show(
        _toastNotifId,
        title,
        body,
        const NotificationDetails(
          windows: WindowsNotificationDetails(),
        ),
      );
    } catch (_) {}
  }

  // ============ 来电通知（一对一通话） ============

  /// 来电通知固定 ID（取消时精确定位）
  static const int _callNotifId = 999900;

  /// 来电专用渠道（高优先级；铃声由通话控制器 audioplayers 循环播放，
  /// 通知自身不发声避免双重声音）
  static const _chCall = 'incoming_call';

  /// 收到来电：app 在后台时弹高优先级通知（点击唤起应用，通话页已压栈）
  Future<void> onIncomingCall({
    required String title,
    required String body,
  }) async {
    if (!_initialized || !isAppInBackground) return;
    try {
      if (Platform.isAndroid) {
        await _plugin.show(
          _callNotifId,
          title,
          body,
          NotificationDetails(
            android: AndroidNotificationDetails(
              _chCall,
              tr('notify.channelCall'),
              importance: Importance.max,
              priority: Priority.max,
              category: AndroidNotificationCategory.call,
              playSound: false,
              ongoing: true,
              autoCancel: false,
              // 锁屏/熄屏时全屏来电界面（需 USE_FULL_SCREEN_INTENT 权限），
              // Android 14+ 未授权时降级为横幅通知
              fullScreenIntent: true,
              visibility: NotificationVisibility.public,
            ),
          ),
          payload: 'call|',
        );
      } else if (Platform.operatingSystem == 'ohos') {
        // 鸿蒙来电：通知自身不发声（铃声由通话控制器循环播放），
        // 熄屏时尝试拉起全屏界面
        await OhosNotificationChannel.instance.show(
          _callNotifId,
          title,
          body,
          platformSpecifics: OhosNotificationChannel.details(
            // OhosNotificationSlotType.SOCIAL_COMMUNICATION
            slotType: 1,
            slotDesc: tr('notify.channelCall'),
            // OhosImportance.high
            importance: 4,
            playSound: false,
            ongoing: true,
            autoCancel: false,
            fullScreenIntent: true,
          ),
          payload: 'call|',
        );
      } else if (Platform.isWindows) {
        await _plugin.show(
          _callNotifId,
          title,
          body,
          const NotificationDetails(
            windows: WindowsNotificationDetails(),
          ),
          payload: 'call|',
        );
      }
    } catch (e) {
      debugPrint('[Notify] 来电通知失败: $e');
    }
  }

  /// 取消来电通知（接听/拒绝/结束时调用）
  Future<void> cancelIncomingCall() async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(_callNotifId);
    } catch (_) {}
  }

  /// 按声音/震动开关选择 Android 渠道
  String _channelFor(bool sound, bool vibrate) {
    if (sound && vibrate) return _chSv;
    if (sound) return _chS;
    if (vibrate) return _chV;
    return _chMute;
  }

  /// 应用内新消息提示音：assets/sounds/msg.wav（三连滴）
  ///
  /// 修复卡死：不显式 stop 再 play——ReleaseMode.stop 下播放结束 native 侧
  /// 已自动释放媒体源，显式 stop 会造成二次释放；且快速 stop/play 与会议
  /// (LiveKit)音频流竞争会导致 UI 线程死锁。这里直接 play + 防抖跳过重入。
  /// 播放失败静默忽略（不能因音频出错影响消息流程）。
  int _lastMsgSoundAt = 0;
  Future<void> _playMsgSound() async {
    try {
      final p = _soundPlayer;
      if (p == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastMsgSoundAt < 1500) return; // 上一声播放中/刚结束，跳过
      _lastMsgSoundAt = now;
      await p.play(AssetSource('sounds/msg.wav'));
    } catch (_) {
      // 静默忽略：音频失败不影响消息流程
    }
  }

  /// 通知点击 → 跳转对应页面
  ///
  /// payload 三类：'convId|title' → 聊天页；'zixinotify|id' → 通知中心；
  /// 'call|' → 来电拉起应用（通话页已由控制器压栈）
  Future<void> _onNotificationTap(NotificationResponse response) async {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    // 站内通知 → 通知中心页
    if (payload.startsWith('zixinotify|')) {
      _pushDeduped(RouteName.notifications,
          () => const NotificationCenterPage());
      return;
    }
    // 来电通知 → 拉起应用（通话页已压栈）
    if (payload == 'call|') {
      await bringToFront();
      return;
    }

    // 消息通知 → 聊天页（peerId 由 ChatPage 从消息历史推断）
    final parts = payload.split('|');
    final convId = int.tryParse(parts[0]);
    if (convId == null) return;
    final title = parts.length > 1 ? parts[1] : '';
    final model = conversationLookup?.call(convId);
    final isGroup = model != null && (model.type == 2 || model.type == 3);
    _pushDeduped(
      convId,
      () => ChatPage(
        conversationId: convId,
        peerId: 0,
        peerName: title,
        isGroup: isGroup,
      ),
    );
  }

  /// 短时间去重后压栈：避免连点通知重复 push 同一页面
  void _pushDeduped(Object routeKey, Widget Function() builder) {
    final nav = navigatorKey?.currentState;
    if (nav == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPushAt < 800 && routeKey == _lastPushKey) return;
    _lastPushAt = now;
    _lastPushKey = routeKey;
    nav.push(MaterialPageRoute(builder: (_) => builder()));
  }

  int _lastPushAt = 0;
  Object? _lastPushKey;

  // ============ 站内通知（zixi.notify → L1 本地通知） ============

  /// 站内通知固定通知 ID 段（避开消息通知 1000000+/来电 999900/toast 999800）
  static const int _zixiNotifyBaseId = 999000;

  /// WS zixi.notify 事件处理：{item: {id,type,title,content,is_read,created_at}}
  /// app 在后台时弹本地通知（L1：应用内 WS + 本地通知，见设计文档 §10.1）；
  /// 前台时通知中心页自行消费（未读红点），不弹横幅
  Future<void> onZixiNotify(Map<String, dynamic> data) async {
    if (!_initialized) return;
    final item = data['item'];
    if (item is! Map) return;
    final title = item['title'] as String? ?? '';
    final content = item['content'] as String? ?? '';
    final id = (item['id'] as num?)?.toInt() ?? 0;
    if (title.isEmpty && content.isEmpty) return;
    // 仅后台弹（前台由通知中心页实时展示）
    if (!isAppInBackground) return;
    try {
      if (Platform.isAndroid) {
        await _plugin.show(
          _zixiNotifyBaseId + (id % 900),
          title,
          content,
          NotificationDetails(
            android: AndroidNotificationDetails(
              _chSv,
              tr('notify.newMessage'),
              importance: Importance.max,
              priority: Priority.high,
            ),
          ),
          payload: 'zixinotify|$id',
        );
      } else if (Platform.operatingSystem == 'ohos') {
        await OhosNotificationChannel.instance.show(
          _zixiNotifyBaseId + (id % 900),
          title,
          content,
          platformSpecifics: OhosNotificationChannel.details(
            slotType: 1,
            slotDesc: tr('notify.newMessage'),
            importance: 4,
            playSound: true,
            enableVibration: true,
          ),
          payload: 'zixinotify|$id',
        );
      }
    } catch (e) {
      debugPrint('[Notify] 站内通知发送失败: $e');
    }
  }

  // ============ 生命周期（main.dart 的 WidgetsBindingObserver 调用） ============

  /// 登录成功后启动常驻保活服务（Android）
  ///
  /// 前台启动前台服务必成功；服务常驻后，切后台时只需补持 WakeLock
  /// （'pause'），规避 Android 12+ "切后台瞬间启动前台服务被拒"导致
  /// WakeLock 缺位、息屏后 CPU 休眠、Dart 冻结、来电与消息全丢
  Future<void> startKeepAlive() async {
    if (!Platform.isAndroid) return;
    try {
      await _keepAlive.invokeMethod('start');
    } catch (e) {
      debugPrint('[Notify] 启动保活服务失败: $e');
    }
  }

  /// 登出：停止保活服务（释放 WakeLock、去掉常驻通知）
  Future<void> stopKeepAlive() async {
    if (!Platform.isAndroid) return;
    try {
      await _keepAlive.invokeMethod('stop');
    } catch (e) {
      debugPrint('[Notify] 停止保活服务失败: $e');
    }
  }

  /// app 进入后台：持有 WakeLock 保 CPU 唤醒（服务已在位）
  Future<void> appPaused() async {
    isAppInBackground = true;
    if (Platform.isAndroid) {
      try {
        // WakeLock 为常持策略（登录 START 即持有），pause 仅幂等补锁；
        // 服务曾被系统回收的极端场景下尝试补启（Android 12+ 可能被拒，
        // 但常持锁策略下锁从未被 RESUME 释放过，失败不构成失联窗口）
        final ok = await _keepAlive.invokeMethod<bool>('pause');
        if (ok != true) {
          await _keepAlive.invokeMethod('start');
        }
      } catch (e) {
        debugPrint('[Notify] 保活服务 pause 失败: $e');
      }
    }
  }

  /// app 回到前台：释放 WakeLock 省电（前台服务保持常驻，
  /// 下次进后台直接补锁，不再有启动失败风险）
  Future<void> appResumed() async {
    isAppInBackground = false;
    if (Platform.isAndroid) {
      try {
        await _keepAlive.invokeMethod('resume');
      } catch (e) {
        debugPrint('[Notify] 保活服务 resume 失败: $e');
      }
    }
  }

  /// 来电时把应用拉到前台（Android）
  ///
  /// 亮屏+后台场景：系统全屏意图只显示横幅通知，微信式"直接弹接听页"
  /// 需悬浮窗权限豁免后台启动 Activity 限制。未授权时返回 false，
  /// 调用方静默降级（横幅+铃声仍在）。
  Future<bool> bringToFront() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _keepAlive.invokeMethod<bool>('bringToFront') ?? false;
    } catch (e) {
      debugPrint('[Notify] 拉起前台失败: $e');
      return false;
    }
  }
}
