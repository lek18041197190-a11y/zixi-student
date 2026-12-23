import 'dart:io' show File;

import 'package:dio/dio.dart';
import 'package:file_picker_ohos/file_picker_ohos.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/im_provider.dart';
import '../widgets/message_bubble.dart';

/// 聊天详情页 — 学生/家长端
/// - 师生单聊：可发言，发送走 REST sendChat（按 peer_id，服务端白名单）
/// - 班级群：只读（老师群发正常展示，无输入框）
/// - 历史分页 listMessages(beforeId)，滚动到顶部加载更早
/// - 进入会话清零未读并上报已读（WS message.read）
///
/// [peerId] 单聊发送目标（构造必填）：会话列表拿不到时传 0，
/// 页面从消息历史/实时消息自动推断（非本人的 sender_id）；
/// 其他入口（老师卡片/课程表等）可传入真实 peer_id
class ChatPage extends ConsumerStatefulWidget {
  final int conversationId;
  final int peerId;
  final bool isGroup;
  final String peerName;

  const ChatPage({
    super.key,
    required this.conversationId,
    required this.peerId,
    required this.peerName,
    this.isGroup = false,
  });

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  static const int _pageSize = 20; // 服务端默认页大小，分页终止判断依据

  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  final _imagePicker = ImagePicker();

  final List<ChatMessage> _messages = [];
  final Set<int> _msgIds = {};

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _sending = false;
  bool _uploading = false;
  bool _canSend = false;

  int _peerId = 0; // 生效的发送目标（构造传入 > 消息推断）
  late final int _myId = ref.read(authProvider).user?.id ?? 0;

  @override
  void initState() {
    super.initState();
    _peerId = widget.peerId;
    // 确保全局 WS 监听已挂载（幂等），并注册当前会话的消息转发
    ref.read(imProvider.notifier).attach();
    ImNotifier.openChat(widget.conversationId, _onIncomingMessage);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadInitial());
  }

  @override
  void dispose() {
    ImNotifier.closeChat(widget.conversationId);
    _inputController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  // ===== 数据加载 =====

  Future<void> _loadInitial() async {
    try {
      final list =
          await listMessages(ref.read(dioProvider), widget.conversationId);
      if (!mounted) return;
      setState(() {
        _merge(list);
        _loading = false;
        _hasMore = list.length >= _pageSize;
      });
      _inferPeerId(list);
      _scrollToBottom(animated: false);
      _markRead();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('聊天记录加载失败，请下拉重试');
    }
  }

  /// 按 id 去重合并（升序）
  void _merge(Iterable<ChatMessage> incoming) {
    var changed = false;
    for (final m in incoming) {
      if (m.id <= 0 || !_msgIds.add(m.id)) continue;
      _messages.add(m);
      changed = true;
    }
    if (changed) _messages.sort((a, b) => a.id.compareTo(b.id));
  }

  /// 单聊 peerId 推断：历史消息里非本人的 sender_id 即对方
  void _inferPeerId(Iterable<ChatMessage> list) {
    if (widget.isGroup || _peerId > 0) return;
    for (final m in list) {
      if (m.senderId > 0 && m.senderId != _myId) {
        _peerId = m.senderId;
        return;
      }
    }
  }

  /// 全局监听转发来的本会话新消息（含自己发送的回显，按 id 去重）
  void _onIncomingMessage(ChatMessage msg) {
    if (!mounted) return;
    setState(() => _merge([msg]));
    if (!widget.isGroup && msg.senderId > 0 && msg.senderId != _myId) {
      _peerId = msg.senderId; // 补充推断 peerId
    }
    _scrollToBottom();
  }

  /// 进入会话/历史加载完成：清零未读并上报已读（班级群也上报）
  void _markRead() {
    if (_messages.isEmpty) return;
    ref
        .read(imProvider.notifier)
        .markRead(widget.conversationId, _messages.last.id);
  }

  /// 滚动到顶部加载更早消息
  void _onScroll() {
    if (_scrollController.position.pixels > 60) return;
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _messages.isEmpty) return;
    final beforeId = _messages.first.id;
    final prevMax = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 0.0;
    setState(() => _loadingMore = true);
    try {
      final list = await listMessages(ref.read(dioProvider),
          widget.conversationId,
          beforeId: beforeId);
      if (!mounted) return;
      setState(() {
        _merge(list);
        _loadingMore = false;
        _hasMore = list.length >= _pageSize;
      });
      // 顶部插入更早消息后补偿高度差，保持当前浏览位置
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;
        final newMax = _scrollController.position.maxScrollExtent;
        if (newMax > prevMax) _scrollController.jumpTo(newMax - prevMax);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      _toast('历史消息加载失败');
    }
  }

  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animated) {
        _scrollController.animateTo(target,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  // ===== 发送 =====

  Future<void> _sendText() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending) return;
    if (_peerId <= 0) {
      _toast('未能识别对方账号，暂无法发送'); // 草稿保留在输入框
      return;
    }
    setState(() => _sending = true);
    final (msg, err) = await sendChat(ref.read(dioProvider), _peerId, text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (msg == null) {
      _toast(err == null || err.isEmpty ? '发送失败，请稍后重试' : '发送失败：$err');
      return;
    }
    _inputController.clear();
    setState(() {
      _canSend = false;
      _merge([msg]);
    });
    _scrollToBottom();
  }

  Future<void> _sendImage() async {
    if (_uploading) return;
    final x = await _imagePicker.pickImage(source: ImageSource.gallery);
    if (x == null) return;
    await _sendMediaFile(
        type: 2, path: x.path, name: x.name, placeholder: '[图片]');
  }

  Future<void> _sendVideo() async {
    if (_uploading) return;
    final x = await _imagePicker.pickVideo(source: ImageSource.gallery);
    if (x == null) return;
    await _sendMediaFile(
        type: 5, path: x.path, name: x.name, placeholder: '[视频]');
  }

  Future<void> _sendFile() async {
    if (_uploading) return;
    final result = await FilePicker.platform.pickFiles();
    final f = result?.files.singleOrNull;
    if (f == null) return;
    if (f.path == null) {
      _toast('无法读取所选文件');
      return;
    }
    await _sendMediaFile(
        type: 3, path: f.path!, name: f.name, placeholder: '[文件]',
        fileSize: f.size);
  }

  /// 选图/选文件 → uploadFile → sendChat(mediaType)
  Future<void> _sendMediaFile({
    required int type,
    required String path,
    required String name,
    required String placeholder,
    int? fileSize,
  }) async {
    if (_peerId <= 0) {
      _toast('未能识别对方账号，暂无法发送');
      return;
    }
    try {
      final size = fileSize ?? await File(path).length();
      if (size > 100 * 1024 * 1024) {
        _toast('文件大小超限，最大100MB');
        return;
      }
      setState(() => _uploading = true);
      final (up, upErr) = await uploadFile(
          ref.read(dioProvider),
          await MultipartFile.fromFile(path, filename: name));
      if (!mounted) return;
      if (up == null) {
        _toast(upErr == null || upErr.isEmpty ? '上传失败，请稍后重试' : '上传失败：$upErr');
        return;
      }
      final (msg, err) = await sendChat(ref.read(dioProvider), _peerId,
          placeholder,
          mediaType: type,
          fileUrl: up.fileUrl,
          fileName: name,
          fileSize: size);
      if (!mounted) return;
      if (msg == null) {
        _toast(err == null || err.isEmpty ? '发送失败，请稍后重试' : '发送失败：$err');
        return;
      }
      setState(() => _merge([msg]));
      _scrollToBottom();
    } catch (_) {
      if (mounted) _toast('上传失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
    ));
  }

  // ===== UI =====

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.peerName.isEmpty ? '消息' : widget.peerName),
        actions: [
          if (widget.isGroup)
            Container(
              padding: const EdgeInsets.only(right: 16),
              alignment: Alignment.center,
              child: const Text(
                '只读',
                style: TextStyle(color: AppTheme.text3, fontSize: 12),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildMessageList()),
          widget.isGroup ? _buildReadOnlyBar() : _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildMessageList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_messages.isEmpty) {
      return Center(
        child: Text(
          widget.isGroup ? '暂无班级群消息' : '暂无消息',
          style: const TextStyle(color: AppTheme.text3, fontSize: 14),
        ),
      );
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      itemCount: _messages.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (_loadingMore && index == 0) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final msg = _messages[_loadingMore ? index - 1 : index];
        final isMe = msg.senderId == _myId;
        return MessageBubble(
          message: msg,
          isMe: isMe,
          showSenderName: widget.isGroup,
        );
      },
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.surface,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          children: [
            IconButton(
              onPressed: _uploading ? null : _sendImage,
              icon: const Icon(Icons.image_outlined),
              color: AppTheme.text2,
              tooltip: '发送图片',
            ),
            IconButton(
              onPressed: _uploading ? null : _sendVideo,
              icon: const Icon(Icons.videocam_outlined),
              color: AppTheme.text2,
              tooltip: '发送视频',
            ),
            IconButton(
              onPressed: _uploading ? null : _sendFile,
              icon: const Icon(Icons.attach_file),
              color: AppTheme.text2,
              tooltip: '发送文件',
            ),
            Expanded(
              child: TextField(
                controller: _inputController,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendText(),
                onChanged: (v) {
                  final can = v.trim().isNotEmpty;
                  if (can != _canSend) setState(() => _canSend = can);
                },
                decoration: const InputDecoration(
                  hintText: '输入消息…',
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (_sending || _uploading)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                onPressed: _canSend ? _sendText : null,
                icon: const Icon(Icons.send),
                color: AppTheme.brand,
                tooltip: '发送',
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadOnlyBar() {
    return Container(
      width: double.infinity,
      color: AppTheme.surface,
      alignment: Alignment.center,
      padding: EdgeInsets.only(
        top: 12,
        bottom: MediaQuery.of(context).padding.bottom + 12,
      ),
      child: const Text(
        '班级群消息仅老师可发布',
        style: TextStyle(color: AppTheme.text3, fontSize: 13),
      ),
    );
  }
}
