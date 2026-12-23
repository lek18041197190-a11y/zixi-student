import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker_ohos/file_picker_ohos.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// 聊天媒体（图片/视频）保存到本地
///
/// - 桌面端（Windows/macOS/Linux）：弹出系统另存为对话框，选路径后下载
/// - Android：经 MethodChannel(media_save) 写入系统相册/下载
///   （Android 10+ 走 MediaStore，无需存储权限）
class MediaSaver {
  static const _channel = MethodChannel(
      'com.bank.meeting.meeting_im_app/media_save');

  /// 保存网络媒体文件，返回保存路径；用户取消返回 null
  static Future<String?> saveFromUrl(String url, String fileName) async {
    final mimeType = _mimeTypeOf(fileName);

    if (Platform.isAndroid) {
      // 先下载到缓存目录，再由原生侧搬运进媒体库（大文件走流拷贝，避免
      // MethodChannel 传输大字节数组的内存峰值）
      final tmpDir = await getTemporaryDirectory();
      final tmpPath =
          '${tmpDir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}_$fileName';
      try {
        await Dio().download(url, tmpPath);
        final savedPath = await _channel.invokeMethod<String>(
          'saveToMediaStore',
          {
            'file_path': tmpPath,
            'file_name': fileName,
            'mime_type': mimeType,
          },
        );
        return savedPath;
      } finally {
        // 原生侧拷贝完成后清理缓存文件（失败也清理，避免缓存堆积）
        try {
          final f = File(tmpPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }

    // 桌面端：另存为对话框选路径。
    // 无扩展名时用 FileType.any —— FileType.custom 要求 allowedExtensions
    // 非空，传 null 会直接抛异常（保存必失败）
    final ext = fileName.contains('.')
        ? fileName.substring(fileName.lastIndexOf('.'))
        : '';
    final target = await FilePicker.platform.saveFile(
      fileName: fileName,
      type: ext.isNotEmpty ? FileType.custom : FileType.any,
      allowedExtensions: ext.isNotEmpty ? [ext.substring(1)] : null,
    );
    if (target == null) return null; // 用户取消
    await Dio().download(url, target);
    return target;
  }

  /// 根据扩展名推断 MIME 类型
  static String _mimeTypeOf(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.3gp')) return 'video/3gpp';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    return 'application/octet-stream';
  }
}
