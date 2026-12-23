import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/storage/server_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';

/// 消息气泡组件 — 学生/家长端（对齐 H5 聊天抽屉样式）
/// 消息类型：1文本 2图片 3文件 4系统 5视频 6会议录像 7通话记录
/// （type 4/7 在学生端简化为居中灰字系统行；图片/视频/文件经
/// ServerConfig.resolveUrl 回源后渲染/下载）
class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool isMe;
  final bool showSenderName; // 群聊显示对方发送者名

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMe,
    this.showSenderName = false,
  });

  /// 媒体类消息（图片/视频/会议录像，气泡只留极小内边距）
  bool get _isMedia =>
      message.type == 2 || message.type == 5 || message.type == 6;

  @override
  Widget build(BuildContext context) {
    // 系统消息 / 通话记录：居中灰字系统行（学生端简化）
    if (message.type == 4 || message.type == 7) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.surface3,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              message.type == 7 ? '[通话记录]' : message.content,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.text3, fontSize: 12),
            ),
          ),
        ),
      );
    }

    final senderName = message.senderName ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (showSenderName && !isMe && senderName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 3, left: 2),
              child: Text(
                senderName,
                style: const TextStyle(color: AppTheme.text3, fontSize: 11),
              ),
            ),
          Container(
            constraints: BoxConstraints(
              maxWidth:
                  math.min(MediaQuery.of(context).size.width * 0.72, 480),
            ),
            padding: _isMedia
                ? const EdgeInsets.all(3)
                : const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(
              color: isMe ? AppTheme.brand : AppTheme.surface,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(12),
                topRight: const Radius.circular(12),
                bottomLeft: isMe
                    ? const Radius.circular(12)
                    : const Radius.circular(3),
                bottomRight: isMe
                    ? const Radius.circular(3)
                    : const Radius.circular(12),
              ),
            ),
            child: _buildContent(context),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 2, right: 2),
            child: Text(
              _formatTime(message.createdAt),
              style: const TextStyle(color: AppTheme.text3, fontSize: 10),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    switch (message.type) {
      case 2:
        return _buildImage(context);
      case 3:
        return _buildFile(context);
      case 5:
        return _buildVideoCard(context);
      case 6:
        return _buildRecordingCard(context);
      default:
        return Text(
          message.content,
          style: TextStyle(
            color: isMe ? Colors.white : AppTheme.text,
            fontSize: 14,
            height: 1.5,
          ),
        );
    }
  }

  /// 占位文本（媒体地址缺失时）
  Widget _textFallback(String label) => Text(
        label,
        style: TextStyle(
          color: isMe ? Colors.white : AppTheme.text,
          fontSize: 14,
        ),
      );

  /// 图片消息：缩略图，点击全屏查看
  Widget _buildImage(BuildContext context) {
    final thumb = message.thumbnailUrl ?? '';
    final url = ServerConfig.instance
        .resolveUrl(thumb.isNotEmpty ? thumb : (message.fileUrl ?? ''));
    if (url.isEmpty) return _textFallback('[图片]');
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => _ImageViewerPage(url: url)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: CachedNetworkImage(
          imageUrl: url,
          width: 200,
          fit: BoxFit.cover,
          placeholder: (_, _) => _imageBox(
            const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
          errorWidget: (_, _, _) => _imageBox(
            const Icon(Icons.broken_image, color: Colors.white54, size: 32),
          ),
        ),
      ),
    );
  }

  Widget _imageBox(Widget child) => Container(
        width: 200,
        height: 140,
        color: Colors.black26,
        alignment: Alignment.center,
        child: child,
      );

  /// 媒体预览图：优先 thumbnail_url（视频封面），缺失时深色兜底
  Widget _previewImage() {
    final thumb = message.thumbnailUrl ?? '';
    if (thumb.isNotEmpty) {
      final url = ServerConfig.instance.resolveUrl(thumb);
      return CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        placeholder: (_, _) =>
            Container(color: const Color(0xFF1A1A2E)),
        errorWidget: (_, _, _) => Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.blueGrey.shade800,
                Colors.blueGrey.shade900,
              ],
            ),
          ),
          child: const Center(
            child: Icon(Icons.videocam, color: Colors.white24, size: 40),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.blueGrey.shade800,
            Colors.blueGrey.shade900,
          ],
        ),
      ),
      child: const Center(
        child: Icon(Icons.videocam, color: Colors.white24, size: 40),
      ),
    );
  }

  Widget _playBadge() => Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.black45,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white70, width: 1.5),
        ),
        child: const Icon(Icons.play_arrow, color: Colors.white, size: 28),
      );

  /// 视频消息：16:9 封面卡片 + 播放按钮，点击下载后调起系统播放器
  Widget _buildVideoCard(BuildContext context) {
    final url =
        ServerConfig.instance.resolveUrl(message.fileUrl ?? '');
    if (url.isEmpty) return _textFallback('[视频]');
    final name = _downloadName('video_${message.id}.mp4');
    return GestureDetector(
      onTap: () => _downloadAndOpen(context, url, name),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 220,
          height: 124,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _previewImage(),
              Center(child: _playBadge()),
            ],
          ),
        ),
      ),
    );
  }

  /// 会议录像：封面卡片 + "会议录像"标注 + 文件名
  Widget _buildRecordingCard(BuildContext context) {
    final url =
        ServerConfig.instance.resolveUrl(message.fileUrl ?? '');
    if (url.isEmpty) return _textFallback('[会议录像]');
    final name =
        _downloadName(message.fileName?.isNotEmpty == true
            ? message.fileName!
            : 'recording_${message.id}.mp4');
    return GestureDetector(
      onTap: () => _downloadAndOpen(context, url, name),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 230,
          color: const Color(0xFF16213E),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 230,
                height: 129,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _previewImage(),
                    Center(child: _playBadge()),
                  ],
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: AppTheme.brand.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        '会议录像',
                        style: TextStyle(
                            color: Color(0xFF93C5FD), fontSize: 10),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        message.fileName?.isNotEmpty == true
                            ? message.fileName!
                            : '录像文件',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 文件消息：文件名 + 大小，点击下载后调起系统应用打开
  Widget _buildFile(BuildContext context) {
    final url =
        ServerConfig.instance.resolveUrl(message.fileUrl ?? '');
    final name = message.fileName?.isNotEmpty == true
        ? message.fileName!
        : 'file_${message.id}';
    return GestureDetector(
      onTap: () =>
          _downloadAndOpen(context, url, _downloadName(name)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.insert_drive_file,
            color: isMe ? Colors.white70 : AppTheme.text2,
            size: 20,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isMe ? Colors.white : AppTheme.text,
                    fontSize: 14,
                    decoration: TextDecoration.underline,
                  ),
                ),
                if ((message.fileSize ?? 0) > 0)
                  Text(
                    _formatFileSize(message.fileSize!),
                    style: TextStyle(
                      color: isMe ? Colors.white70 : AppTheme.text3,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Windows 非法文件名字符清理：\ / : * ? " < > | 替换为 _
  String _downloadName(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

  /// 下载到临时目录后调起系统应用打开（视频/文件/会议录像通用）
  Future<void> _downloadAndOpen(
      BuildContext context, String url, String name) async {
    if (url.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(
      content: Text('正在下载...'),
      duration: Duration(seconds: 30),
    ));
    try {
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/$name';
      await Dio().download(url, path);
      messenger.hideCurrentSnackBar();
      final result = await OpenFile.open(path);
      if (result.type == ResultType.done) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('设备上没有可以打开此文件的应用')),
      );
    } catch (_) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(content: Text('下载失败，请稍后重试')),
      );
    }
  }

  String _formatTime(String raw) {
    final t = DateTime.tryParse(raw);
    if (t == null) return raw;
    final now = DateTime.now();
    final hm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return hm;
    }
    if (t.year == now.year) return '${t.month}/${t.day} $hm';
    return '${t.year}/${t.month}/${t.day} $hm';
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

/// 全屏图片查看页（点击关闭，支持双指缩放）
class _ImageViewerPage extends StatelessWidget {
  final String url;

  const _ImageViewerPage({required this.url});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: GestureDetector(
        onTap: () => Navigator.pop(context),
        child: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child: CachedNetworkImage(
              imageUrl: url,
              placeholder: (_, _) => const SizedBox(
                width: 40,
                height: 40,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              errorWidget: (_, _, _) => const Icon(
                Icons.broken_image,
                color: Colors.white54,
                size: 48,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
