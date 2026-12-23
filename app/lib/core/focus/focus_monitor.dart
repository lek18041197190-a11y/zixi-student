import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../shared/api/zixi_api.dart';

/// 专注度监测上报（对齐 H5 utils/focus.ts，方案 §4.6）：
/// - 移动端以 App 生命周期为主：paused/hidden → 'hidden'，resumed → 'visible' + 提醒；
///   inactive（前台短暂失焦/切窗过渡）→ 'blur'，恢复闭合补 'focus'（PC 场景等价）
/// - 60s 心跳 type='focus'（服务端超时判 no_response）
/// - 事件批量上报：8s 周期或满 5 条触发；失败回队首下轮重试
/// - 离房前 flushFocusEvents() 先于 leaveRoom 落库
class FocusMonitor with WidgetsBindingObserver {
  FocusMonitor._();
  static final FocusMonitor instance = FocusMonitor._();
  factory FocusMonitor() => instance;

  static const _heartbeatMs = 60000;
  static const _flushMs = 8000;
  static const _flushMax = 5;
  static const _remindThrottleMs = 15000;

  /// 离开提醒文案（UI 回调展示，15s 节流）
  static const remindText = '请专注自习（本次离开已记录）';

  Dio? _dio;
  int _sessionId = 0;
  Timer? _heartbeatTimer;
  Timer? _flushTimer;
  final List<FocusEventInput> _queue = [];
  bool _flushing = false;
  int _lastRemindAt = 0;

  /// 当前是否处于隐藏态（切后台/最小化）：inactive 触发 blur 时据此排除
  bool _hidden = false;

  /// 未闭合 blur 事件的开始时间（恢复时补报 focus 闭合）
  int _openBlurStart = 0;

  /// 离开提醒回调（15s 节流由本类控制；UI 层展示 toast）
  void Function(String text)? onRemind;

  bool get isActive => _sessionId > 0;

  /// 启动监测（重复调用自动先 stop 旧会话）
  void start(Dio dio, int sessionId) {
    stop();
    _dio = dio;
    _sessionId = sessionId;
    _hidden = false;
    _openBlurStart = 0;
    WidgetsBinding.instance.addObserver(this);
    _heartbeatTimer = Timer.periodic(
        Duration(milliseconds: _heartbeatMs), (_) => _heartbeat());
    _flushTimer = Timer.periodic(Duration(milliseconds: _flushMs), (_) {
      unawaited(_flush());
    });
  }

  /// 停止并清空队列（离房 teardown 调用；未冲刷数据由 leave 前的 flush 保证）
  void stop() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    _queue.clear();
    _sessionId = 0;
    _dio = null;
    _hidden = false;
    _openBlurStart = 0;
  }

  /// 离房前手动冲刷（先于 leaveRoom 落库）
  Future<void> flushFocusEvents() async {
    await _flush();
  }

  // ============ 生命周期（对齐 H5 visibilitychange/blur/focus） ============

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!isActive) return;
    switch (state) {
      case AppLifecycleState.inactive:
        // 可见但失焦（PC 切窗/移动端切后台过渡）：仅未隐藏时记 blur
        if (!_hidden && _openBlurStart == 0) {
          _openBlurStart = DateTime.now().millisecondsSinceEpoch;
          _send('blur', _nowIso());
          unawaited(_flush());
        }
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (!_hidden) {
          _hidden = true;
          _send('hidden', _nowIso());
          unawaited(_flush());
        }
        break;
      case AppLifecycleState.resumed:
        _hidden = false;
        final t = _nowIso();
        if (_openBlurStart != 0) {
          _openBlurStart = 0;
          _send('focus', t);
          _remind();
        }
        _send('visible', t);
        unawaited(_flush());
        break;
      case AppLifecycleState.detached:
        break;
    }
  }

  // ============ 内部实现（对齐 H5 事件语义） ============

  String _nowIso() => DateTime.now().toUtc().toIso8601String();

  void _send(String type, String startedAt, {String? endedAt}) {
    _queue.add(FocusEventInput(
      type: type,
      startedAt: startedAt,
      endedAt: endedAt,
    ));
    // 满 5 条提前冲刷（8s 周期兜底仍在）
    if (_queue.length >= _flushMax) unawaited(_flush());
  }

  void _remind() {
    final t = DateTime.now().millisecondsSinceEpoch;
    if (t - _lastRemindAt <= _remindThrottleMs) return;
    _lastRemindAt = t;
    onRemind?.call(remindText);
  }

  Future<void> _flush() async {
    if (_flushing || _queue.isEmpty || _sessionId == 0 || _dio == null) return;
    _flushing = true;
    final batch = List<FocusEventInput>.from(_queue);
    _queue.clear();
    try {
      final err = await reportFocusEvents(_dio!, _sessionId, batch);
      if (err != null) {
        // 失败回队首重试（服务端对同 session 幂等，重复 focus 无副作用）
        _queue.insertAll(0, batch);
      }
    } catch (_) {
      _queue.insertAll(0, batch);
    } finally {
      _flushing = false;
    }
  }

  /// 60s 心跳（直接单条上报，失败静默；连续失败由服务端超时判定兜底）
  Future<void> _heartbeat() async {
    if (_sessionId == 0 || _dio == null) return;
    try {
      final err = await reportFocusEvents(_dio!, _sessionId, [
        FocusEventInput(type: 'focus', startedAt: _nowIso()),
      ]);
      if (err != null && kDebugMode) {
        debugPrint('[FocusMonitor] heartbeat failed: $err');
      }
    } catch (_) {
      // 心跳失败静默
    }
  }
}
