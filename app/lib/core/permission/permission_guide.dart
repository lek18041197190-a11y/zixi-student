import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../i18n/i18n_core.dart';
import '../notification/notification_service.dart';

/// 首次启动统一权限引导（Android / iOS）
///
/// 安装后首次进入主界面一次性申请全部运行时权限，之后不再打扰：
/// - 通知：消息/来电提醒（Android 13+ 运行时权限 / iOS UNUserNotificationCenter）
/// - 麦克风：语音通话 / 会议发言
/// - 摄像头：视频通话 / 视频会议
/// - 图片/文件：聊天发送图片、文件
/// - 悬浮窗（仅 Android）：来电时后台直接弹出接听页
///
/// 仅显示一次（SharedPreferences 标记）；拒绝的项不影响引导流程，
/// 后续功能使用时仍会按需请求兜底。
class PermissionGuide {
  // v2：新增悬浮窗权限项，老版本标记过的用户升级后重新引导一次
  static const _prefKey = 'permission_guide_done_v2';

  /// 自习室进房按需申请麦克风+摄像头（返回 (micGranted, camGranted)）。
  /// 必须由用户手势触发调用（进房权限引导卡按钮内），
  /// 一次请求链覆盖两项权限，减少反复弹框
  static Future<(bool, bool)> requestMicAndCamera() async {
    // 桌面端（Windows 开发调试）无运行时权限链，直接视为已授权
    if (!Platform.isAndroid && !Platform.isIOS) return (true, true);
    final mic = await Permission.microphone.request();
    final cam = await Permission.camera.request();
    return (mic.isGranted, cam.isGranted);
  }

  /// 入口：需要时弹出引导（Android/iOS 且首次）
  static Future<void> showIfNeeded(BuildContext context) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKey) ?? false) return;
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _PermissionGuideDialog(),
      );
      await prefs.setBool(_prefKey, true);
    } catch (_) {
      // 引导失败不阻塞主流程
    }
  }
}

class _PermissionGuideDialog extends StatefulWidget {
  const _PermissionGuideDialog();

  @override
  State<_PermissionGuideDialog> createState() => _PermissionGuideDialogState();
}

class _Item {
  final IconData icon;
  final String title;
  final String desc;
  bool granted = false;
  _Item(this.icon, this.title, this.desc);
}

class _PermissionGuideDialogState extends State<_PermissionGuideDialog> {
  late final List<_Item> _items;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    _items = [
      _Item(Icons.notifications_active_outlined, tr('perm.notify'),
          tr('perm.notifyDesc')),
      _Item(Icons.mic_none_outlined, tr('deviceTest.mic'),
          tr('perm.micDesc')),
      _Item(Icons.videocam_outlined, tr('deviceTest.camera'),
          tr('perm.cameraDesc')),
      _Item(Icons.photo_outlined, tr('perm.media'), tr('perm.mediaDesc')),
      // 悬浮窗：Android 10+ 后台启动 Activity 的豁免权限，来电时
      // App 在后台/息屏都能直接弹出接听页（微信式体验的关键）；
      // iOS 无此权限，不显示该项
      if (Platform.isAndroid)
        _Item(Icons.picture_in_picture_outlined, tr('perm.overlay'),
            tr('perm.overlayDesc')),
    ];
    // 已授权的项直接标绿，一键授权只请求未授权项（覆盖安装/二次进入场景）
    unawaited(_refreshStatuses());
  }

  /// 查询各项权限当前真实状态（已授权的不再发起授权请求）
  Future<void> _refreshStatuses() async {
    try {
      _items[0].granted =
          (await Permission.notification.status).isGranted;
      _items[1].granted =
          (await Permission.microphone.status).isGranted;
      _items[2].granted = (await Permission.camera.status).isGranted;
      _items[3].granted = await _mediaGranted();
      // 悬浮窗项仅 Android 存在（见 initState）
      if (_items.length > 4) {
        _items[4].granted =
            (await Permission.systemAlertWindow.status).isGranted;
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  /// 图片/视频权限当前状态：iOS 读 photos；Android 13+ 读 photos，低版本读 storage
  Future<bool> _mediaGranted() async {
    final photos = await Permission.photos.status;
    if (photos.isGranted || photos.isLimited) return true;
    if (Platform.isIOS) return false;
    // photos 未授权可能是 Android 12-（无此权限），回退查 storage
    return (await Permission.storage.status).isGranted;
  }

  Future<void> _requestAll() async {
    setState(() => _requesting = true);
    try {
      // 只请求未授权项；已授权的跳过（系统对已授权项 request 虽立即返回，
      // 但逐项跳过可避免任何多余弹框，并加快流程）
      // 1. 通知（走通知插件，覆盖 Android 13+/14+ 专用权限）
      if (!_items[0].granted) {
        await NotificationService.instance.requestPermission();
        _items[0].granted =
            (await Permission.notification.status).isGranted;
      }
      // 2. 麦克风
      if (!_items[1].granted) {
        _items[1].granted =
            (await Permission.microphone.request()).isGranted;
      }
      // 3. 摄像头
      if (!_items[2].granted) {
        _items[2].granted = (await Permission.camera.request()).isGranted;
      }
      // 4. 图片/视频：iOS 请求 photos（受限授权 limited 也算可用）；
      //    Android 13+ 请求 READ_MEDIA_IMAGES/READ_MEDIA_VIDEO
      //    （Manifest 必须声明，否则 request 直接 denied 不弹框）；
      //    低版本回退 storage（READ_EXTERNAL_STORAGE）
      if (!_items[3].granted) {
        if (Platform.isIOS) {
          final photos = await Permission.photos.request();
          _items[3].granted = photos.isGranted || photos.isLimited;
        } else {
          final photos = await Permission.photos.request();
          final videos = await Permission.videos.request();
          final mediaOk = (photos.isGranted || photos.isLimited) &&
              (videos.isGranted || videos.isLimited);
          if (mediaOk) {
            _items[3].granted = true;
          } else {
            // 低版本（Android 12-）无媒体权限，回退文件权限
            final storage = await Permission.storage.request();
            _items[3].granted = (photos.isGranted || photos.isLimited) ||
                (videos.isGranted || videos.isLimited) ||
                storage.isGranted;
          }
        }
      }
      // 5. 悬浮窗：request 会跳系统设置页（特殊权限无弹框），
      //    返回本页时 initState 会重新刷新状态（仅 Android 存在此项）
      if (_items.length > 4 && !_items[4].granted) {
        await Permission.systemAlertWindow.request();
        _items[4].granted =
            (await Permission.systemAlertWindow.status).isGranted;
      }
    } catch (_) {
      // 单项失败不中断其余权限结果展示
    }
    if (mounted) setState(() => _requesting = false);
  }

  @override
  Widget build(BuildContext context) {
    final allGranted = _items.every((e) => e.granted);
    return AlertDialog(
      title: Text(tr('perm.title')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('perm.intro'),
            style: const TextStyle(fontSize: 13, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          ...List.generate(_items.length, (i) {
            final e = _items[i];
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(e.icon, size: 22,
                      color: e.granted ? Colors.green : Colors.blueGrey),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.title,
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w500)),
                        Text(e.desc,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.black45)),
                      ],
                    ),
                  ),
                  if (e.granted)
                    const Icon(Icons.check_circle, size: 18,
                        color: Colors.green)
                  else if (_requesting)
                    const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    const Icon(Icons.radio_button_unchecked,
                        size: 18, color: Colors.black26),
                ],
              ),
            );
          }),
        ],
      ),
      actions: [
        if (!_requesting && !allGranted)
          TextButton(
            onPressed: _requestAll,
            child: Text(tr('perm.grantAll')),
          ),
        if (!_requesting)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(allGranted ? tr('perm.done') : tr('perm.later')),
          ),
      ],
    );
  }
}
