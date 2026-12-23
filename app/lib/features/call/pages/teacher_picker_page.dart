import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/storage/server_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../providers/call_provider.dart';

/// 在线老师列表页（教师库）：
/// - 老师卡片：头像/科目/简介/状态(idle/busy/wrap_up/dnd)/评分/服务次数
/// - 空闲老师：语音呼叫 / 视频呼叫；勿扰/通话中/离线：留言
/// - 底部选填一句话问题（呼叫时随通话带给老师）
///
/// 可独立打开（入口接线后续做）：TeacherPickerPage.open(context)
class TeacherPickerPage extends ConsumerStatefulWidget {
  const TeacherPickerPage({super.key});

  /// 独立打开入口（root navigator 全屏 push）
  static Future<void> open(BuildContext context) {
    return Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute(builder: (_) => const TeacherPickerPage()));
  }

  @override
  ConsumerState<TeacherPickerPage> createState() => _TeacherPickerPageState();
}

class _TeacherPickerPageState extends ConsumerState<TeacherPickerPage> {
  List<TeacherCard> _items = [];
  bool _loading = false;
  Timer? _poll;
  int? _callingTeacherId; // 呼叫中的老师（防重复点击）

  final TextEditingController _questionCtrl = TextEditingController();
  TeacherCard? _leaveTarget; // 留言模式的目标老师
  final TextEditingController _leaveCtrl = TextEditingController();
  bool _leaveBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
    // 状态变更 WS 推送的轮询兜底（对齐 H5 TeacherPicker）
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _questionCtrl.dispose();
    _leaveCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final items = await getOnlineTeachers(ref.read(dioProvider));
      if (mounted) setState(() => _items = items);
    } catch (_) {
      // 静默：保留旧数据
    } finally {
      _loading = false;
    }
  }

  bool _canCall(TeacherCard t) => t.status == 'idle' && !t.dnd;

  Future<void> _call(TeacherCard t, int type) async {
    if (_callingTeacherId != null) return;
    setState(() => _callingTeacherId = t.teacherId);
    final ok = await ref
        .read(callProvider.notifier)
        .startCall(t.teacherId, type, t.name,
            context: _questionCtrl.text.trim());
    if (!mounted) return;
    setState(() => _callingTeacherId = null);
    if (ok) Navigator.of(context).pop(); // 呼叫已发起：通话页压栈，关闭选择页
  }

  Future<void> _submitLeave() async {
    final target = _leaveTarget;
    final text = _leaveCtrl.text.trim();
    if (target == null || text.isEmpty || _leaveBusy) return;
    setState(() => _leaveBusy = true);
    final err =
        await createQueueMessage(ref.read(dioProvider), target.teacherId, text);
    if (!mounted) return;
    setState(() => _leaveBusy = false);
    if (err == null) {
      _toast('已留言，老师看到后会尽快回复');
      setState(() {
        _leaveTarget = null;
        _leaveCtrl.clear();
      });
    } else {
      _toast(err.isNotEmpty ? err : '留言失败，请稍后再试');
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('选择在线老师')),
      body: _leaveTarget != null ? _buildLeavePanel() : _buildBody(),
      bottomNavigationBar: _leaveTarget == null ? _buildQuestionBar() : null,
    );
  }

  // ============ 老师列表 ============

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('正在获取在线老师…', style: TextStyle(color: AppTheme.text3)),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('老师都暂时不在线，稍后再试试',
                style: TextStyle(color: AppTheme.text3, fontSize: 14)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _load,
              child: const Text('重新获取'),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
        itemCount: _items.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (_, i) => _buildCard(_items[i]),
      ),
    );
  }

  Widget _buildCard(TeacherCard t) {
    final calling = _callingTeacherId == t.teacherId;
    return Opacity(
      opacity: _canCall(t) ? 1.0 : 0.62,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildAvatar(t),
            const SizedBox(width: 10),
            Expanded(child: _buildInfo(t)),
            const SizedBox(width: 8),
            _buildActions(t, calling),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar(TeacherCard t) {
    final url = ServerConfig.instance.resolveUrl(t.avatarUrl ?? '');
    return ClipOval(
      child: SizedBox(
        width: 44,
        height: 44,
        child: url.isNotEmpty
            ? Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _initialAvatar(t),
              )
            : _initialAvatar(t),
      ),
    );
  }

  Widget _initialAvatar(TeacherCard t) => Container(
        color: const Color(0xFFE8F0FF),
        alignment: Alignment.center,
        child: Text(
          t.name.isNotEmpty ? t.name.characters.first : '?',
          style: const TextStyle(
            color: AppTheme.brand,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _buildInfo(TeacherCard t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(t.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.text)),
            ),
            if (t.subject != null && t.subject!.isNotEmpty) ...[
              const SizedBox(width: 6),
              _chip(t.subject!,
                  bg: const Color(0xFFEFF6FF), fg: AppTheme.brand),
            ],
            const SizedBox(width: 6),
            _chip(_statusText(t), bg: _statusBg(t), fg: _statusFg(t)),
          ],
        ),
        if (t.bio != null && t.bio!.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(t.bio!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 12, color: AppTheme.text2)),
        ],
        const SizedBox(height: 3),
        Row(
          children: [
            Text(
              t.ratingCount > 0
                  ? '★ ${t.ratingAvg.toStringAsFixed(1)}'
                  : '暂无评分',
              style: TextStyle(
                  fontSize: 11,
                  color: t.ratingCount > 0
                      ? const Color(0xFFF59E0B)
                      : AppTheme.text3),
            ),
            const SizedBox(width: 10),
            Text('已服务 ${t.servedCount} 次',
                style: const TextStyle(fontSize: 11, color: AppTheme.text3)),
          ],
        ),
      ],
    );
  }

  Widget _buildActions(TeacherCard t, bool calling) {
    if (!_canCall(t)) {
      // 不可呼叫（勿扰/通话中/离线）→ 引导留言而不是干提示
      return OutlinedButton(
        onPressed: () => setState(() {
          _leaveTarget = t;
          _leaveCtrl.clear();
        }),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppTheme.text2,
          side: const BorderSide(color: AppTheme.border2),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
        child: const Text('留言', style: TextStyle(fontSize: 13)),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _callBtn(
          label: calling ? '呼叫中…' : '语音呼叫',
          icon: Icons.call_outlined,
          video: false,
          enabled: !calling,
          onTap: () => _call(t, CallType.audio),
        ),
        const SizedBox(height: 6),
        _callBtn(
          label: calling ? '呼叫中…' : '视频呼叫',
          icon: Icons.videocam_outlined,
          video: true,
          enabled: !calling,
          onTap: () => _call(t, CallType.video),
        ),
      ],
    );
  }

  Widget _callBtn({
    required String label,
    required IconData icon,
    required bool video,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 32,
      child: FilledButton.icon(
        onPressed: enabled ? onTap : null,
        icon: Icon(icon, size: 15),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        style: FilledButton.styleFrom(
          backgroundColor: video ? AppTheme.brand : AppTheme.success,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 32),
        ),
      ),
    );
  }

  // ============ 留言面板 ============

  Widget _buildLeavePanel() {
    final t = _leaveTarget!;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '给「${t.name}」留言',
            style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600, color: AppTheme.text),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _leaveCtrl,
            maxLines: 5,
            maxLength: 500,
            decoration: const InputDecoration(
              hintText: '写下你的问题，老师看到后会尽快回复你',
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed:
                  (_leaveBusy || _leaveCtrl.text.trim().isEmpty) ? null : _submitLeave,
              child: Text(_leaveBusy ? '提交中…' : '提交留言'),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () => setState(() {
                _leaveTarget = null;
                _leaveCtrl.clear();
              }),
              child: const Text('返回选择老师',
                  style: TextStyle(color: AppTheme.text3, fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }

  // ============ 底部提问栏 ============

  Widget _buildQuestionBar() {
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.surface,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: TextField(
          controller: _questionCtrl,
          maxLength: 100,
          decoration: const InputDecoration(
            hintText: '想请教老师什么问题？（选填，呼叫时带给老师）',
            counterText: '',
          ),
        ),
      ),
    );
  }

  // ============ 小部件 ============

  Widget _chip(String text, {required Color bg, required Color fg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text,
          style: TextStyle(fontSize: 11, color: fg)),
    );
  }

  String _statusText(TeacherCard t) {
    if (t.dnd) return '勿扰';
    switch (t.status) {
      case 'idle':
        return '空闲';
      case 'busy':
        return '通话中';
      case 'wrap_up':
        return '整理中';
      default:
        return '离线';
    }
  }

  Color _statusBg(TeacherCard t) {
    if (t.dnd) return const Color(0xFFF1F5F9);
    switch (t.status) {
      case 'idle':
        return const Color(0xFFDCFCE7);
      case 'busy':
      case 'wrap_up':
        return const Color(0xFFFEF3C7);
      default:
        return const Color(0xFFF1F5F9);
    }
  }

  Color _statusFg(TeacherCard t) {
    if (t.dnd) return const Color(0xFF64748B);
    switch (t.status) {
      case 'idle':
        return const Color(0xFF16A34A);
      case 'busy':
      case 'wrap_up':
        return const Color(0xFFB45309);
      default:
        return const Color(0xFF64748B);
    }
  }
}
