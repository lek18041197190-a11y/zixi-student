import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

/// 临时诊断日志（4.0.5 排查 PC 端聊天记录加载挂死用，定位后移除）
///
/// 同时写 debugPrint（flutter run 控制台可见）和
/// %APPDATA%\行知数学\diag_load.log（release 直跑也能看，逐行立即落盘）。
void diagLog(String tag, String msg) {
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  String three(int v) => v.toString().padLeft(3, '0');
  final line =
      '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}:${two(now.second)}.${three(now.millisecond)} $tag $msg';
  debugPrint('[DIAG] $line');
  try {
    final dir = Platform.environment['APPDATA'];
    if (dir != null && dir.isNotEmpty) {
      final f = File(
          '$dir${Platform.pathSeparator}行知数学${Platform.pathSeparator}diag_load.log');
      f.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    }
  } catch (_) {}
}
