import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../i18n/i18n_core.dart';

/// 后台保活引导（华为/荣耀等激进省电 ROM）
///
/// 背景：前台服务 + WakeLock 在标准 Android 上足以保证息屏收消息，
/// 但华为/荣耀（MagicOS）有厂商私有的进程冻结机制，息屏数分钟后
/// 无视 WakeLock 冻结进程——消息/来电全丢。必须完成两步系统设置：
/// ① 忽略电池优化（AOSP Doze 白名单，各厂商均尊重）
/// ② 应用启动管理关闭"自动管理"（华为/荣耀/小米/OPPO/vivo 私有开关）
class BatteryKeeper {
  static const _channel =
      MethodChannel('com.bank.meeting.meeting_im_app/keepalive');

  /// 已完成两步设置（点完步骤②确认）的持久标记
  static const _prefKeyDone = 'battery_keeper_done_v1';
  /// 上次弹出引导的时间（3 天冷却）
  static const _prefKeyLastShown = 'battery_keeper_last_shown_v1';

  /// 本次会话是否已跳过（点"暂不"后本次启动不再打扰）
  static bool _dismissedThisSession = false;

  /// 是否已豁免电池优化
  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? true;
    } catch (_) {
      return true; // 通道异常不阻塞主流程
    }
  }

  /// 请求豁免电池优化（系统弹窗，用户点"允许"生效）
  static Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 跳转厂商"启动管理/自启动"设置页
  static Future<bool> jumpToStartupManager() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('jumpToStartupManager') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 登录进主界面后调用：未完成保活设置时弹引导
  ///
  /// 激进省电 ROM（华为/荣耀等）若未完成两步设置，息屏后进程被冻结、
  /// 来电消息全丢——这不可静默容忍，因此策略为"每 3 天提醒一次，
  /// 直到用户点完步骤②确认为止"（单次会话内点"暂不"不再打扰）。
  static Future<void> showIfNeeded(BuildContext context) async {
    if (!Platform.isAndroid || _dismissedThisSession) return;
    if (!context.mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKeyDone) ?? false) return; // 已完成两步
      final last = prefs.getInt(_prefKeyLastShown) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (last > 0 &&
          now - last < 3 * 24 * 3600 * 1000) {
        return; // 3 天内提示过，先不打扰
      }
      await prefs.setInt(_prefKeyLastShown, now);
      final ignored = await isIgnoringBatteryOptimizations();
      if (ignored && (prefs.getBool(_prefKeyDone) ?? false)) return;
      if (!context.mounted) return;
      await _showDialog(context);
    } catch (_) {
      // 引导失败不阻塞主流程
    }
  }
  /// 设置页手动入口：无条件弹（已豁免时步骤①自动显示已完成）
  static Future<void> show(BuildContext context) async {
    if (!Platform.isAndroid || !context.mounted) return;
    await _showDialog(context);
  }

  static Future<void> _showDialog(BuildContext context) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _BatteryKeeperDialog(),
    );
  }
}

/// 步骤式引导弹窗：
/// 步骤① 请求电池优化豁免（系统弹窗，轮询检测允许后自动推进）
/// 步骤② 跳厂商启动管理（华为/荣耀/小米/OPPO/vivo），返回后手动确认完成
class _BatteryKeeperDialog extends StatefulWidget {
  const _BatteryKeeperDialog();

  @override
  State<_BatteryKeeperDialog> createState() => _BatteryKeeperDialogState();
}

class _BatteryKeeperDialogState extends State<_BatteryKeeperDialog> {
  int _step = 1;
  Timer? _pollTimer;
  bool _jumpedToStartupManager = false;

  @override
  void initState() {
    super.initState();
    // 已豁免过（设置页手动进入场景）：直接从步骤②开始
    BatteryKeeper.isIgnoringBatteryOptimizations().then((ignored) {
      if (ignored && mounted && _step == 1) {
        setState(() => _step = 2);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  /// 轮询电池优化豁免状态：系统弹窗是 overlay 不触发 resumed，
  /// 只能主动轮询（500ms 一次，最多 60s）
  void _startPolling() {
    _pollTimer?.cancel();
    var elapsed = 0;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 500), (t) async {
      elapsed += 500;
      if (elapsed > 60000) {
        t.cancel();
        return;
      }
      final ignored = await BatteryKeeper.isIgnoringBatteryOptimizations();
      if (ignored && mounted) {
        t.cancel();
        setState(() => _step = 2);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_step == 1 ? tr('battery.titleStep1') : tr('battery.titleStep2')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_step == 1) ...[
            Text(
              tr('battery.descStep1'),
            ),
            const SizedBox(height: 12),
            _stepRow(1, tr('battery.stepIgnoreBattery'), tr('battery.stepIgnoreBatteryHint')),
            _stepRow(2, tr('battery.stepAllowBackground'), tr('battery.stepAllowBackgroundWait')),
          ] else ...[
            Text(
              tr('battery.descStep2'),
            ),
            const SizedBox(height: 12),
            _stepRow(1, tr('battery.stepIgnoreBattery'), tr('battery.done')),
            _stepRow(2, tr('battery.stepAllowBackground'), _jumpedToStartupManager ? tr('battery.step2Confirm') : tr('battery.step2GoSettings')),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            BatteryKeeper._dismissedThisSession = true;
            Navigator.of(context).pop();
          },
          child: Text(tr('battery.later')),
        ),
        FilledButton(
          onPressed: _onAction,
          child: Text(_actionLabel),
        ),
      ],
    );
  }

  String get _actionLabel {
    if (_step == 1) return tr('battery.goSettings');
    return _jumpedToStartupManager ? tr('battery.done') : tr('battery.goBackgroundSettings');
  }

  Future<void> _onAction() async {
    if (_step == 1) {
      await BatteryKeeper.requestIgnoreBatteryOptimizations();
      _startPolling(); // 用户在系统弹窗点"允许"后自动推进
      return;
    }
    if (!_jumpedToStartupManager) {
      _jumpedToStartupManager = true;
      await BatteryKeeper.jumpToStartupManager();
      if (mounted) setState(() {}); // 跳转后按钮变为"完成"
      return;
    }
    // 点"完成"：落持久标记，showIfNeeded 不再弹（除非重置）
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(BatteryKeeper._prefKeyDone, true);
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  Widget _stepRow(int n, String title, String status) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 10,
            backgroundColor: Theme.of(context).colorScheme.primary,
            child: Text('$n',
                style: const TextStyle(fontSize: 12, color: Colors.white)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(status,
                    style: TextStyle(fontSize: 12, color: Colors.grey[600])),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
