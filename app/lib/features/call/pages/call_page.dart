import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../../core/storage/server_config.dart';
import '../providers/call_provider.dart';
import '../widgets/whiteboard_layer.dart';

/// 一对一通话页 — 全屏（root navigator 压栈）
///
/// 按 phase 渲染五态：
/// - calling  ：主叫等待接听（取消）
/// - ringing  ：被叫来电（拒绝/接听）
/// - connecting：接听后等待接通回执（挂断兜底）
/// - active   ：语音=头像布局 / 视频=远端全屏+本地画中画；白板层可开关
/// - ended    ：展示结束原因，控制器 1.6s 后复位 idle，页面自动关闭
///
/// 返回键：通话中触发挂断（不直接退页），ended 阶段允许返回。
class CallPage extends ConsumerStatefulWidget {
  const CallPage({super.key});

  @override
  ConsumerState<CallPage> createState() => _CallPageState();
}

class _CallPageState extends ConsumerState<CallPage>
    with TickerProviderStateMixin {
  late final CallController _ctrl;
  late final AnimationController _pulse;
  late final AnimationController _dots;

  @override
  void initState() {
    super.initState();
    // riverpod 3.x：dispose 后不可用 ref，控制器先存字段
    _ctrl = ref.read(callProvider.notifier);
    _ctrl.pageOpened();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
    _dots = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
    // 控制器复位 idle（ended 1.6s 后）时关闭页面
    ref.listenManual(callProvider.select((s) => s.phase), (prev, next) {
      if (next == CallPhase.idle && mounted) {
        final nav = Navigator.of(context);
        if (nav.canPop()) nav.pop();
      }
    });
  }

  @override
  void dispose() {
    _pulse.dispose();
    _dots.dispose();
    _ctrl.pageClosed();
    super.dispose();
  }

  void _onBack() {
    final state = ref.read(callProvider);
    if (state.inCall) {
      _ctrl.hangup();
    } else if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(callProvider);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B1220),
        body: SafeArea(
          child: Column(
            children: [
              _TopBar(state: state, dots: _dots),
              Expanded(child: _buildStage(state)),
              _Controls(state: state, ctrl: _ctrl),
            ],
          ),
        ),
      ),
    );
  }

  /// 主舞台：远端视频 / 头像布局 / 本地画中画 / 白板层
  Widget _buildStage(CallState state) {
    final remoteFull =
        state.isVideo && state.phase == CallPhase.active && state.remoteVideoTrack != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 视频通话：远端全屏（对方未开摄像头/未接通时露出底层头像布局）
        if (remoteFull)
          Container(
            color: Colors.black,
            child: VideoTrackRenderer(
              state.remoteVideoTrack!,
              fit: VideoViewFit.contain,
            ),
          ),
        // 语音布局（头像居中）；视频接通后隐藏
        if (!remoteFull) _AvatarBody(state: state, pulse: _pulse),
        // 本地画中画（视频通话接通后；白板打开时让位）
        if (state.isVideo &&
            state.phase == CallPhase.active &&
            state.localVideoTrack != null &&
            !state.whiteboardOpen)
          Positioned(
            top: 12,
            right: 16,
            child: _LocalPip(track: state.localVideoTrack!),
          ),
        // 白板层（保持挂载：关闭仅 Offstage 隐藏，避免重开丢失笔画；
        // 隐藏期间仍持续接收远端 wb-draw/wb-clear 同步。盖住视频/头像/
        // 画中画，双方可绘制，笔画经 DataChannel 同步）
        if (state.room != null)
          Positioned.fill(
            child: Offstage(
              offstage: !state.whiteboardOpen,
              child: WhiteboardLayer(
                room: state.room,
                onClose: () => _ctrl.setWhiteboardOpen(false),
              ),
            ),
          ),
      ],
    );
  }
}

// ============ 顶部信息 ============

class _TopBar extends StatelessWidget {
  final CallState state;
  final AnimationController dots;

  const _TopBar({required this.state, required this.dots});

  String get _statusText {
    switch (state.phase) {
      case CallPhase.calling:
        return '正在等待对方接受邀请…';
      case CallPhase.ringing:
        return state.isVideo ? '邀请你进行视频通话' : '邀请你进行语音通话';
      case CallPhase.connecting:
        return '正在连接…';
      case CallPhase.active:
        return fmtDur(state.elapsedSeconds);
      case CallPhase.ended:
        return state.endReason.isEmpty ? '通话已结束' : state.endReason;
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            state.peer.name.isEmpty ? '老师' : state.peer.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (state.phase == CallPhase.connecting) ...[
                _TypingDots(dots: dots),
                const SizedBox(width: 6),
              ],
              Text(_statusText,
                  style: const TextStyle(
                      color: Color(0xB3FFFFFF), fontSize: 13)),
            ],
          ),
        ],
      ),
    );
  }
}

/// 头像主体（语音布局；视频未接通时同样可见）
class _AvatarBody extends StatelessWidget {
  final CallState state;
  final AnimationController pulse;

  const _AvatarBody({required this.state, required this.pulse});

  @override
  Widget build(BuildContext context) {
    final avatarUrl = ServerConfig.instance.resolveUrl(state.peer.avatarUrl);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.06).animate(
                CurvedAnimation(parent: pulse, curve: Curves.easeInOut)),
            child: ClipOval(
              child: SizedBox(
                width: 108,
                height: 108,
                child: avatarUrl.isNotEmpty
                    ? Image.network(
                        avatarUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _initialAvatar(),
                      )
                    : _initialAvatar(),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            state.peer.name.isEmpty ? '老师' : state.peer.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          // 来电附言（一句话问题）
          if (state.phase == CallPhase.ringing && state.context.isNotEmpty) ...[
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 48),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              constraints: const BoxConstraints(maxWidth: 420),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  const Text('想请教老师',
                      style:
                          TextStyle(color: Color(0x99FFFFFF), fontSize: 11)),
                  const SizedBox(height: 4),
                  Text(
                    state.context,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Color(0xE6FFFFFF), fontSize: 14),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text(
            state.phase == CallPhase.active
                ? (state.isVideo ? '对方摄像头未开启' : '语音通话中')
                : (state.isVideo ? '视频通话' : '语音通话'),
            style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _initialAvatar() => Container(
        color: const Color(0xFF1B2531),
        alignment: Alignment.center,
        child: Text(
          state.peer.name.isNotEmpty ? state.peer.name.characters.first : '?',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 40,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}

// ============ 控制栏 ============

class _Controls extends ConsumerWidget {
  final CallState state;
  final CallController ctrl;

  const _Controls({required this.state, required this.ctrl});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (state.phase) {
      case CallPhase.ringing:
        // 被叫来电：拒绝 + 接听
        return Padding(
          padding: const EdgeInsets.only(bottom: 48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _RoundButton(
                icon: Icons.call_end,
                backgroundColor: const Color(0xFFF56C6C),
                size: 68,
                onPressed: ctrl.reject,
              ),
              const SizedBox(width: 56),
              _RoundButton(
                icon: state.isVideo ? Icons.videocam : Icons.call,
                backgroundColor: const Color(0xFF10B981),
                size: 68,
                onPressed: ctrl.accept,
              ),
            ],
          ),
        );
      case CallPhase.calling:
        // 主叫等待：取消
        return Padding(
          padding: const EdgeInsets.only(bottom: 48),
          child: _RoundButton(
            icon: Icons.call_end,
            backgroundColor: const Color(0xFFF56C6C),
            size: 68,
            onPressed: ctrl.cancelOutgoing,
          ),
        );
      case CallPhase.connecting:
        // 连接中：挂断兜底
        return Padding(
          padding: const EdgeInsets.only(bottom: 48),
          child: _RoundButton(
            icon: Icons.call_end,
            backgroundColor: const Color(0xFFF56C6C),
            size: 68,
            onPressed: ctrl.hangup,
          ),
        );
      case CallPhase.active:
        // 通话中：麦克风/摄像头/翻转/白板 + 挂断
        return Padding(
          padding: const EdgeInsets.only(bottom: 40),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _RoundButton(
                  icon: state.micEnabled ? Icons.mic : Icons.mic_off,
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  iconColor: state.micEnabled ? Colors.white : const Color(0xFFF56C6C),
                  onPressed: ctrl.toggleMic,
                ),
                const SizedBox(width: 24),
                if (state.isVideo) ...[
                  _RoundButton(
                    icon: state.camEnabled ? Icons.videocam : Icons.videocam_off,
                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                    iconColor:
                        state.camEnabled ? Colors.white : const Color(0xFFF56C6C),
                    onPressed: ctrl.toggleCam,
                  ),
                  const SizedBox(width: 24),
                  _RoundButton(
                    icon: Icons.cameraswitch_outlined,
                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                    onPressed: ctrl.flipCamera,
                  ),
                  const SizedBox(width: 24),
                ],
                _RoundButton(
                  icon: Icons.draw,
                  backgroundColor: state.whiteboardOpen
                      ? const Color(0xFF10B981)
                      : Colors.white.withValues(alpha: 0.14),
                  onPressed: () =>
                      ctrl.setWhiteboardOpen(!state.whiteboardOpen),
                ),
                const SizedBox(width: 24),
                _RoundButton(
                  icon: Icons.call_end,
                  backgroundColor: const Color(0xFFF56C6C),
                  size: 68,
                  onPressed: ctrl.hangup,
                ),
              ],
            ),
          ),
        );
      default:
        return const SizedBox(height: 68);
    }
  }
}

/// 圆形控制按钮
class _RoundButton extends StatelessWidget {
  final IconData icon;
  final Color backgroundColor;
  final Color iconColor;
  final double size;
  final VoidCallback? onPressed;

  const _RoundButton({
    required this.icon,
    required this.backgroundColor,
    this.iconColor = Colors.white,
    this.size = 56,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: backgroundColor,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: iconColor, size: size * 0.42),
        ),
      ),
    );
  }
}

/// 连接中打点动画
class _TypingDots extends StatelessWidget {
  final AnimationController dots;

  const _TypingDots({required this.dots});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: dots,
      builder: (_, _) {
        final t = dots.value;
        Widget dot(double delay) {
          final d = ((t - delay) % 1.0 + 1.0) % 1.0;
          final on = d < 0.3;
          return Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.symmetric(horizontal: 1.5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: on ? 0.9 : 0.35),
              shape: BoxShape.circle,
            ),
          );
        }

        return Row(children: [dot(0), dot(0.33), dot(0.66)]);
      },
    );
  }
}

/// 本地画中画（前置镜像由 VideoTrackRenderer mirrorMode:auto 处理）
class _LocalPip extends StatelessWidget {
  final VideoTrack track;

  const _LocalPip({required this.track});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 96,
        height: 136,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white24, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.4),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: VideoTrackRenderer(track, fit: VideoViewFit.cover),
      ),
    );
  }
}
