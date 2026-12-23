import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
// hide ChatMessage：livekit_client 也导出同名类，业务消息统一取 zixi_api 定义
import 'package:livekit_client/livekit_client.dart' hide ChatMessage;

import '../../../core/router/app_router.dart';
import '../../../core/storage/server_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/room_provider.dart';
import '../widgets/whiteboard_viewer.dart';

/// 全屏自习室房间页（黑底，对齐 H5 RoomPage）：
/// 支持直接构造传参（roomId 必填）或 GoRouter extra/query 进入
class RoomPage extends ConsumerStatefulWidget {
  final int roomId;
  final int teacherId; // 列表页携带（老师未进房时单聊兜底）
  final String teacherName;

  const RoomPage({
    super.key,
    required this.roomId,
    this.teacherId = 0,
    this.teacherName = '',
  });

  @override
  ConsumerState<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends ConsumerState<RoomPage> {
  RoomArgs? _params;
  bool _goalDialogOpen = false;
  bool _permDialogOpen = false;

  RoomArgs get _args =>
      _params ??= RoomArgs(
        roomId: widget.roomId,
        teacherId: widget.teacherId,
        teacherName: widget.teacherName,
      );

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(roomProvider(_args));
    ref.listen<RoomUiState>(roomProvider(_args), (prev, next) {
      if (!mounted) return;
      if (next.toastSeq != (prev?.toastSeq ?? 0) && next.toast.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.toast),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      // 学生首次进房目标声明（可跳过；重连/重试不再弹）
      if (next.showGoalDialog &&
          !(prev?.showGoalDialog ?? false) &&
          !_goalDialogOpen) {
        _goalDialogOpen = true;
        unawaited(_showGoalDialog());
      }
      // 学生摄像头权限引导（连接成功后弹出，用户手势触发授权）
      if (next.showPermCard &&
          !(prev?.showPermCard ?? false) &&
          next.phase == RoomPhase.connected &&
          !_permDialogOpen) {
        _permDialogOpen = true;
        unawaited(_showPermDialog());
      }
    });

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: st.phase == RoomPhase.error && st.errorMsg != null
            ? _buildErrorCard(st)
            : _buildRoom(st),
      ),
    );
  }

  // ============ 错误态（进房/连接失败） ============

  Widget _buildErrorCard(RoomUiState st) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline,
                    color: AppTheme.danger, size: 36),
                const SizedBox(height: 12),
                Text(
                  st.errorMsg ?? '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () =>
                        ref.read(roomProvider(_args).notifier).enter(),
                    child: const Text('重新进入'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => _leaveRoute(),
                    child: const Text('返回',
                        style: TextStyle(color: AppTheme.text3)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 返回列表页（无路由栈时兜底回首页）
  void _leaveRoute() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      context.pop();
    } else {
      context.go(RouteName.home);
    }
  }

  // ============ 主布局：顶栏 / 主窗 / 控制条 + 覆盖层 ============

  Widget _buildRoom(RoomUiState st) {
    return Column(
      children: [
        _buildTopBar(st),
        if (st.phase == RoomPhase.reconnecting)
          Container(
            width: double.infinity,
            color: const Color(0x33E6A23C),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: const Text(
              '连接已断开，正在尝试恢复…',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFE6A23C), fontSize: 12),
            ),
          ),
        Expanded(child: _buildMainArea(st)),
        _buildControls(st),
      ],
    );
  }

  Widget _buildTopBar(RoomUiState st) {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  st.roomName.isNotEmpty ? st.roomName : '自习室',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (st.teacherMicOn)
                      Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0x4016A374),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text('● 讲解中',
                            style: TextStyle(
                                color: Color(0xFF4ADE80), fontSize: 11)),
                      ),
                    Text('${st.memberCount} 人在房',
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),
          _TopToolBtn(
            label: '成员',
            badge: st.memberCount,
            onTap: () => ref.read(roomProvider(_args).notifier).openDrawer('members'),
          ),
          if (!st.isParent)
            _TopToolBtn(
              label: '聊天',
              badge: st.chatBadge,
              onTap: () => ref.read(roomProvider(_args).notifier).openDrawer('chat'),
            ),
        ],
      ),
    );
  }

  Widget _buildMainArea(RoomUiState st) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildMainContent(st),
        if (st.isStudent && st.showLocalPip) _buildPip(st),
        if (st.isStudent && !st.showLocalPip)
          Positioned(
            right: 12,
            bottom: 12,
            child: Material(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () =>
                    ref.read(roomProvider(_args).notifier).setShowLocalPip(true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text('显示我的画面',
                      style: TextStyle(color: Colors.white70, fontSize: 12)),
                ),
              ),
            ),
          ),
        if (st.wbOpen && st.wbVisible) _buildWbLayer(st),
        if (st.wbOpen && !st.wbVisible)
          Positioned(
            right: 12,
            bottom: 12,
            child: Material(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () =>
                    ref.read(roomProvider(_args).notifier).setWbVisible(true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text('看白板',
                      style: TextStyle(color: Colors.white70, fontSize: 12)),
                ),
              ),
            ),
          ),
        if (st.drawerTab != null) ..._buildDrawer(st),
      ],
    );
  }

  /// 主窗：学生=老师画面（共享>摄像头）；家长=选中孩子画面
  Widget _buildMainContent(RoomUiState st) {
    final RemoteVideoTrack? track = st.isParent
        ? (st.watchChildId > 0 ? st.childTracks[st.watchChildId] : null)
        : (st.teacherScreenTrack ?? st.teacherCamTrack);
    final mainName = _mainName(st);
    return Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (track != null)
            Center(
              child: VideoTrackRenderer(
                track,
                key: ValueKey(track.mediaStreamTrack.id),
                fit: VideoViewFit.contain,
              ),
            )
          else
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 36,
                    backgroundColor: const Color(0xFF1F2937),
                    child: Text(
                      mainName.isNotEmpty ? mainName.substring(0, 1) : '?',
                      style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 26,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _mainEmptyText(st),
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ],
              ),
            ),
          if (track != null)
            Positioned(
              left: 12,
              bottom: 10,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    st.isParent
                        ? mainName
                        : (mainName +
                            (st.teacherScreenTrack != null ? ' · 屏幕共享' : '')),
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 12),
                  ),
                  if (st.teacherSpeaking && !st.isParent)
                    Container(
                      margin: const EdgeInsets.only(left: 6),
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFF4ADE80),
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _mainName(RoomUiState st) {
    if (st.isParent) {
      for (final m in st.members) {
        if (m.userId == st.watchChildId) {
          return m.name.isNotEmpty ? m.name : '孩子';
        }
      }
      return '孩子';
    }
    for (final m in st.members) {
      if (m.userType == 'teacher' && m.name.isNotEmpty) return m.name;
    }
    return _args.teacherName.isNotEmpty ? _args.teacherName : '老师';
  }

  String _mainEmptyText(RoomUiState st) {
    if (st.isParent) {
      return st.watchChildId > 0
          ? '${_mainName(st)} 暂未开启画面'
          : '在成员列表点击孩子即可观看';
    }
    return '${_mainName(st)} 暂未开启画面';
  }

  /// 白板观看层（老师 PC 端开启白板时覆盖主窗实时同步显示）
  Widget _buildWbLayer(RoomUiState st) {
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          WhiteboardViewer(strokes: st.wbStrokes, version: st.wbVersion),
          Positioned(
            top: 8,
            left: 0,
            right: 40,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text('老师正在白板讲解',
                    style: TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 8,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.black54, size: 20),
              onPressed: () =>
                  ref.read(roomProvider(_args).notifier).setWbVisible(false),
            ),
          ),
        ],
      ),
    );
  }

  /// 学生本地预览小窗（悬浮右上可隐藏；家长无小窗）
  Widget _buildPip(RoomUiState st) {
    final track = st.localCamTrack;
    return Positioned(
      top: 8,
      right: 8,
      width: 110,
      height: 150,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          color: const Color(0xFF1E293B),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (track != null && st.camOn)
                VideoTrackRenderer(
                  track,
                  key: ValueKey(track.mediaStreamTrack.id),
                  fit: VideoViewFit.cover,
                  mirrorMode: VideoViewMirrorMode.mirror,
                )
              else
                const Center(
                  child: Text('我',
                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black45,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('我',
                            style: TextStyle(
                                color: Colors.white, fontSize: 11)),
                      ),
                      GestureDetector(
                        onTap: () => ref
                            .read(roomProvider(_args).notifier)
                            .setShowLocalPip(false),
                        child: const Text('隐藏',
                            style: TextStyle(
                                color: Colors.white60, fontSize: 11)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============ 底部控制条 ============

  Widget _buildControls(RoomUiState st) {
    final notifier = ref.read(roomProvider(_args).notifier);
    final items = <Widget>[];
    if (!st.isParent) {
      // 麦克风：未授权未举手=红（举手开麦）/未授权已举手=橙（已举手）/已授权=开麦切换
      Color micColor;
      String micLabel;
      if (!st.micEnabled) {
        if (st.handRaised) {
          micColor = AppTheme.warning;
          micLabel = '已举手';
        } else {
          micColor = AppTheme.danger;
          micLabel = '举手开麦';
        }
      } else {
        micColor = st.micOn ? AppTheme.success : AppTheme.text3;
        micLabel = st.micOn ? '麦克风' : '已静音';
      }
      items.add(_CtrlButton(
        icon: Icons.mic_none,
        label: micLabel,
        color: micColor,
        onTap: notifier.toggleMic,
      ));
      items.add(_CtrlButton(
        icon: Icons.videocam_outlined,
        label: '摄像头',
        color: st.camOn ? AppTheme.success : AppTheme.text3,
        onTap: notifier.toggleCam,
      ));
      items.add(_CtrlButton(
        icon: Icons.flip_camera_android_outlined,
        label: '翻转',
        color: Colors.white70,
        onTap: notifier.flipCam,
      ));
    }
    items.add(_CtrlButton(
      icon: Icons.logout,
      label: '离开',
      color: AppTheme.danger,
      onTap: () async {
        await notifier.leaveNow();
        if (mounted) _leaveRoute();
      },
    ));
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Row(children: [for (final w in items) Expanded(child: w)]),
    );
  }

  // ============ 抽屉：成员 / 聊天 / 班级群 ============

  List<Widget> _buildDrawer(RoomUiState st) {
    final tab = st.drawerTab!;
    return [
      // 遮罩
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => ref.read(roomProvider(_args).notifier).closeDrawer(),
          child: Container(color: Colors.black45),
        ),
      ),
      // 面板
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: MediaQuery.of(context).size.height * 0.55,
        child: Material(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppTheme.radiusLg)),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.border2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 8),
              _buildDrawerTabs(st, tab),
              const Divider(height: 1),
              Expanded(child: _buildDrawerBody(st, tab)),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _buildDrawerTabs(RoomUiState st, String current) {
    Widget tabBtn(String tab, String label, {int badge = 0}) {
      final active = current == tab;
      return GestureDetector(
        onTap: () => ref.read(roomProvider(_args).notifier).openDrawer(tab),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: active ? AppTheme.brandLight : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? AppTheme.brand : AppTheme.text2,
                ),
              ),
              if (badge > 0)
                Container(
                  margin: const EdgeInsets.only(left: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: AppTheme.danger,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                  alignment: Alignment.center,
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 10),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          tabBtn('members', '成员 ${st.memberCount}'),
          if (!st.isParent) tabBtn('chat', '聊天', badge: st.unread),
          tabBtn('group', '班级群', badge: st.groupUnread),
          const Spacer(),
          GestureDetector(
            onTap: () => ref.read(roomProvider(_args).notifier).closeDrawer(),
            child: const Icon(Icons.close, size: 20, color: AppTheme.text3),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawerBody(RoomUiState st, String tab) {
    switch (tab) {
      case 'chat':
        return _buildChatBody(st);
      case 'group':
        return _buildGroupBody(st);
      default:
        return _buildMembersBody(st);
    }
  }

  Widget _buildMembersBody(RoomUiState st) {
    final notifier = ref.read(roomProvider(_args).notifier);
    final selfColor = _colorFor(_myUid);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (st.isParent)
          Container(
            width: double.infinity,
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: AppTheme.surface2,
            child: const Text('点击孩子可在顶部大窗切换观看',
                style: TextStyle(color: AppTheme.text3, fontSize: 12)),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 6),
            children: [
              _memberRow(
                color: selfColor,
                name: _selfDisplayName,
                suffix: st.isParent ? '家长' : '我',
                micOn: false,
                onTap: null,
              ),
              for (final m in st.members)
                _memberRow(
                  color: _colorFor(m.userId),
                  name: m.name.isNotEmpty ? m.name : m.identity,
                  micOn: m.micOn,
                  suffix: st.isParent && st.myChildrenIds.contains(m.userId)
                      ? '我的孩子'
                      : (m.userType == 'teacher' ? '老师' : null),
                  highlight: st.isParent && m.userId == st.watchChildId,
                  onTap: st.isParent && st.myChildrenIds.contains(m.userId)
                      ? () => notifier.setWatchChild(m.userId)
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }

  int get _myUid => ref.read(authProvider).user?.id ?? 0;

  String get _selfDisplayName {
    final user = ref.read(authProvider).user;
    final name = user?.displayName ?? '';
    return name.isNotEmpty ? '$name（我）' : '我';
  }

  Widget _memberRow({
    required Color color,
    required String name,
    required bool micOn,
    String? suffix,
    bool highlight = false,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: color,
              child: Text(
                name.isNotEmpty ? name.substring(0, 1) : '?',
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: highlight ? AppTheme.brand : AppTheme.text,
                  fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (suffix != null)
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: AppTheme.brandLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(suffix,
                    style: const TextStyle(
                        color: AppTheme.brand, fontSize: 11)),
              ),
            Icon(
              micOn ? Icons.mic : Icons.mic_off,
              size: 14,
              color: micOn ? const Color(0xFF4ADE80) : AppTheme.text3,
            ),
          ],
        ),
      ),
    );
  }

  // ---- 师生单聊 ----

  Widget _buildChatBody(RoomUiState st) {
    final notifier = ref.read(roomProvider(_args).notifier);
    return Column(
      children: [
        Expanded(
          child: st.chatMsgs.isEmpty
              ? const Center(
                  child: Text('暂无消息，给老师发条消息吧',
                      style: TextStyle(color: AppTheme.text3, fontSize: 13)))
              : _ChatList(
                  msgs: st.chatMsgs,
                  myUserId: _myUid,
                  hasMore: st.chatHasMore,
                  onLoadOlder: notifier.loadOlderChat,
                ),
        ),
        _ChatInputBar(
          sending: st.chatSending,
          onSend: (text) async {
            await notifier.sendChatMsg(text);
          },
        ),
      ],
    );
  }

  // ---- 班级群（只读） ----

  Widget _buildGroupBody(RoomUiState st) {
    final notifier = ref.read(roomProvider(_args).notifier);
    return Column(
      children: [
        Expanded(
          child: st.groupMsgs.isEmpty
              ? const Center(
                  child: Text('暂无群发消息',
                      style: TextStyle(color: AppTheme.text3, fontSize: 13)))
              : _ChatList(
                  msgs: st.groupMsgs,
                  myUserId: _myUid,
                  hasMore: st.groupHasMore,
                  onLoadOlder: notifier.loadOlderGroup,
                  showSender: true,
                ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: const Text('老师群发消息，全员可见',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.text3, fontSize: 12)),
        ),
      ],
    );
  }

  // ============ 弹窗：进房目标 / 权限引导 ============

  Future<void> _showGoalDialog() async {
    final notifier = ref.read(roomProvider(_args).notifier);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GoalDialog(
        onSubmit: (t) => notifier.submitGoal(t),
        onSkip: notifier.skipGoal,
      ),
    );
    if (mounted) setState(() => _goalDialogOpen = false);
  }

  Future<void> _showPermDialog() async {
    final notifier = ref.read(roomProvider(_args).notifier);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PermDialog(enable: notifier.enableCamera),
    );
    if (mounted) setState(() => _permDialogOpen = false);
  }
}

// ============================================================
// 内部小组件
// ============================================================

/// 进房目标声明（学生弹一次，可跳过；写入 study_sessions.goal 供周报引用）
class _GoalDialog extends StatefulWidget {
  final void Function(String) onSubmit;
  final VoidCallback onSkip;

  const _GoalDialog({required this.onSubmit, required this.onSkip});

  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('本次自习目标'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '写一句这次想完成什么（如"完成数学作业第3页"），让它帮你更专注。',
            style: TextStyle(fontSize: 13, color: AppTheme.text2),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            maxLines: 3,
            maxLength: 200,
            decoration: const InputDecoration(
              hintText: '本次自习目标（可不填）',
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            widget.onSkip();
          },
          child: const Text('跳过', style: TextStyle(color: AppTheme.text3)),
        ),
        ElevatedButton(
          onPressed: () {
            Navigator.of(context).pop();
            widget.onSubmit(_controller.text.trim());
          },
          child: const Text('开始自习'),
        ),
      ],
    );
  }
}

/// 进房权限引导（学生）：摄像头/麦克风授权必须由用户手势触发
class _PermDialog extends StatefulWidget {
  final Future<bool> Function() enable;

  const _PermDialog({required this.enable});

  @override
  State<_PermDialog> createState() => _PermDialogState();
}

class _PermDialogState extends State<_PermDialog> {
  bool _busy = false;
  String _error = '';

  Future<void> _request() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    final ok = await widget.enable();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = '摄像头开启失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('开启摄像头与麦克风'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '进入自习室需要开启摄像头让老师看到你；麦克风权限将用于老师批准你发言时开麦。请在弹出的授权框中点击"允许"。',
            style: TextStyle(fontSize: 13, color: AppTheme.text2),
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_error,
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.danger)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => Navigator.of(context).pop(),
          child: const Text('暂不开启', style: TextStyle(color: AppTheme.text3)),
        ),
        ElevatedButton(
          onPressed: _busy ? null : _request,
          child: Text(_busy ? '正在开启…' : '允许并开启'),
        ),
      ],
    );
  }
}

/// 顶栏工具按钮（成员/聊天入口）
class _TopToolBtn extends StatelessWidget {
  final String label;
  final int badge;
  final VoidCallback onTap;

  const _TopToolBtn({
    required this.label,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(left: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0x22FFFFFF),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style:
                    const TextStyle(color: Colors.white, fontSize: 12)),
            if (badge > 0) ...[
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  color: AppTheme.danger,
                  borderRadius: BorderRadius.circular(9),
                ),
                constraints:
                    const BoxConstraints(minWidth: 18, minHeight: 18),
                alignment: Alignment.center,
                child: Text('$badge',
                    style:
                        const TextStyle(color: Colors.white, fontSize: 10)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 底部控制条按钮
class _CtrlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _CtrlButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(color: color, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}

/// 聊天/群消息列表（分页加载更早；新消息自动滚到底部）
class _ChatList extends StatefulWidget {
  final List<ChatMessage> msgs;
  final int myUserId;
  final bool hasMore;
  final Future<void> Function() onLoadOlder;
  final bool showSender;

  const _ChatList({
    required this.msgs,
    required this.myUserId,
    required this.hasMore,
    required this.onLoadOlder,
    this.showSender = false,
  });

  @override
  State<_ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<_ChatList> {
  final _controller = ScrollController();
  int _lastCount = 0;
  bool _loadingOlder = false;

  @override
  void initState() {
    super.initState();
    _lastCount = widget.msgs.length;
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpBottom());
  }

  @override
  void didUpdateWidget(covariant _ChatList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 新消息追加 → 滚到底部；加载更早 → 保持当前位置（跳过）
    if (widget.msgs.length > _lastCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpBottom());
    }
    _lastCount = widget.msgs.length;
  }

  void _jumpBottom() {
    if (!_controller.hasClients) return;
    _controller.jumpTo(_controller.position.maxScrollExtent);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: _controller,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: widget.msgs.length + (widget.hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (widget.hasMore && i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Center(
              child: TextButton(
                onPressed: _loadingOlder
                    ? null
                    : () async {
                        setState(() => _loadingOlder = true);
                        await widget.onLoadOlder();
                        if (mounted) setState(() => _loadingOlder = false);
                      },
                child: Text(_loadingOlder ? '加载中…' : '加载更早消息',
                    style:
                        const TextStyle(color: AppTheme.brand, fontSize: 12)),
              ),
            ),
          );
        }
        final m = widget.msgs[widget.hasMore ? i - 1 : i];
        return _chatRow(m);
      },
    );
  }

  Widget _chatRow(ChatMessage m) {
    final mine = m.senderId == widget.myUserId;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _chatTime(m.createdAt),
                style: const TextStyle(color: AppTheme.text3, fontSize: 11),
              ),
              if (widget.showSender && m.senderName != null && m.senderName!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(m.senderName!,
                      style: const TextStyle(
                          color: AppTheme.text2, fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 3),
          _bubble(m, mine),
        ],
      ),
    );
  }

  Widget _bubble(ChatMessage m, bool mine) {
    Widget content;
    switch (m.type) {
      case 2: // 图片
        final url = ServerConfig.instance.resolveUrl(m.fileUrl ?? '');
        content = url.isNotEmpty
            ? ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  url,
                  height: 140,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Text('[图片加载失败]'),
                ),
              )
            : const Text('[图片]');
        break;
      case 5: // 视频
        content = Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.videocam, size: 16, color: AppTheme.brand),
            SizedBox(width: 6),
            Text('[视频消息]'),
          ],
        );
        break;
      case 3: // 文件
        content = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.attach_file, size: 16, color: AppTheme.brand),
            const SizedBox(width: 6),
            Flexible(
              child: Text(m.fileName?.isNotEmpty == true ? m.fileName! : '文件',
                  overflow: TextOverflow.ellipsis),
            ),
          ],
        );
        break;
      default:
        content = SelectableText(m.content);
    }
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: mine ? AppTheme.brand : AppTheme.surface3,
        borderRadius: BorderRadius.circular(10),
      ),
      child: DefaultTextStyle(
        style: TextStyle(fontSize: 14, color: mine ? Colors.white : AppTheme.text),
        child: content,
      ),
    );
  }

  String _chatTime(String s) {
    final d = DateTime.tryParse(s.replaceFirst(' ', 'T')) ?? DateTime.tryParse(s);
    if (d == null) return s;
    final now = DateTime.now();
    final sameDay = d.year == now.year && d.month == now.month && d.day == now.day;
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return sameDay ? '$hh:$mm' : '${d.month}/${d.day} $hh:$mm';
  }
}

/// 师生单聊输入条
class _ChatInputBar extends StatefulWidget {
  final bool sending;
  final Future<void> Function(String) onSend;

  const _ChatInputBar({required this.sending, required this.onSend});

  @override
  State<_ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<_ChatInputBar> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || widget.sending) return;
    _controller.clear();
    await widget.onSend(text);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
        decoration:
            const BoxDecoration(color: Colors.white),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                maxLength: 500,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  hintText: '给老师发消息…',
                  counterText: '',
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: widget.sending ? null : _send,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: widget.sending
                      ? AppTheme.border2
                      : AppTheme.brand,
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                ),
                child: Text(widget.sending ? '发送中' : '发送',
                    style:
                        const TextStyle(color: Colors.white, fontSize: 13)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 头像配色（对齐 H5 AV_COLORS/colorFor）
const List<Color> _avColors = [
  Color(0xFF2563EB),
  Color(0xFF7C3AED),
  Color(0xFF059669),
  Color(0xFFD97706),
  Color(0xFFDC2626),
  Color(0xFF0891B2),
  Color(0xFF4F46E5),
  Color(0xFFDB2777),
  Color(0xFF65A30D),
  Color(0xFFEA580C),
];

Color _colorFor(int uid) => _avColors[uid.abs() % _avColors.length];
