import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// hide ChatMessage：livekit_client 也导出同名类，业务消息统一取 zixi_api 定义
import 'package:livekit_client/livekit_client.dart' hide ChatMessage;

import '../../../core/focus/focus_monitor.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/permission/permission_guide.dart';
import '../../../core/storage/server_config.dart';
import '../../../shared/api/zixi_api.dart';
import '../../auth/providers/auth_provider.dart';
import '../widgets/whiteboard_viewer.dart';

/// 房间页路由参数（列表页跳转/GoRouter extra 传递；
/// 老师信息用于老师未进房时的师生单聊兜底）
class RoomArgs {
  final int roomId;
  final int teacherId;
  final String teacherName;

  const RoomArgs({
    required this.roomId,
    this.teacherId = 0,
    this.teacherName = '',
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RoomArgs &&
          other.roomId == roomId &&
          other.teacherId == teacherId &&
          other.teacherName == teacherName;

  @override
  int get hashCode => Object.hash(roomId, teacherId, teacherName);
}

/// 房间页阶段
enum RoomPhase { joining, connecting, connected, reconnecting, error, ended }

/// 房内成员（从 LiveKit 远端参与者实时派生；identity = "u-{userId}"）
class RoomMember {
  final String identity;
  final int userId;
  final String name;
  final String userType;
  final bool micOn;
  final bool camOn;

  const RoomMember({
    required this.identity,
    required this.userId,
    required this.name,
    required this.userType,
    required this.micOn,
    required this.camOn,
  });
}

/// 房间页状态
class RoomUiState {
  final RoomPhase phase;
  final String? errorMsg;
  final int roomId;
  final String roomName;
  final int sessionId;
  final String userType; // joinRoom 下发的服务端权威角色
  final List<RoomMember> members;
  final int roomVersion; // 轨道/成员变更版本号（递增触发视频重挂载）
  final Room? room; // LiveKit Room 实例（供 UI 渲染轨道）
  // 大窗三态（学生）：老师屏幕共享 > 老师摄像头 > 白板（白板为覆盖层）
  final RemoteVideoTrack? teacherScreenTrack;
  final RemoteVideoTrack? teacherCamTrack;
  final bool teacherMicOn; // 老师麦克风未静音 → 讲解中
  final bool teacherSpeaking; // 声学检测老师正在说话
  // 家长：仅订阅自己孩子的摄像头，大窗 = watchChildId 选中孩子画面
  final Map<int, RemoteVideoTrack> childTracks;
  final Set<int> myChildrenIds;
  final int watchChildId;
  // 本地媒体（仅学生；进房默认静音未授权）
  final LocalVideoTrack? localCamTrack;
  final bool micEnabled; // 老师批准后可开麦
  final bool handRaised; // 已举手等待批准
  final bool micOn;
  final bool camOn;
  final bool showLocalPip; // 学生本地预览小窗显示
  // 白板观看（wb-state/wb-draw/wb-erase/wb-clear DataChannel）
  final bool wbOpen;
  final bool wbVisible;
  final List<WbStroke> wbStrokes;
  final int wbVersion;
  // 抽屉（成员/聊天/班级群）
  final String? drawerTab; // 'members' | 'chat' | 'group' | null
  // 师生单聊
  final List<ChatMessage> chatMsgs;
  final int unread;
  final int chatConvId;
  final bool chatHasMore;
  final bool chatSending;
  // 班级群（只读）
  final List<ChatMessage> groupMsgs;
  final int groupUnread;
  final int groupConvId;
  final bool groupHasMore;
  // UI 触发
  final bool showGoalDialog; // 学生首次进房目标声明
  final bool showPermCard; // 学生摄像头权限引导
  final String toast;
  final int toastSeq;

  const RoomUiState({
    this.phase = RoomPhase.joining,
    this.errorMsg,
    this.roomId = 0,
    this.roomName = '',
    this.sessionId = 0,
    this.userType = '',
    this.members = const [],
    this.roomVersion = 0,
    this.room,
    this.teacherScreenTrack,
    this.teacherCamTrack,
    this.teacherMicOn = false,
    this.teacherSpeaking = false,
    this.childTracks = const {},
    this.myChildrenIds = const {},
    this.watchChildId = 0,
    this.localCamTrack,
    this.micEnabled = false,
    this.handRaised = false,
    this.micOn = false,
    this.camOn = false,
    this.showLocalPip = true,
    this.wbOpen = false,
    this.wbVisible = true,
    this.wbStrokes = const [],
    this.wbVersion = 0,
    this.drawerTab,
    this.chatMsgs = const [],
    this.unread = 0,
    this.chatConvId = 0,
    this.chatHasMore = false,
    this.chatSending = false,
    this.groupMsgs = const [],
    this.groupUnread = 0,
    this.groupConvId = 0,
    this.groupHasMore = false,
    this.showGoalDialog = false,
    this.showPermCard = false,
    this.toast = '',
    this.toastSeq = 0,
  });

  bool get isStudent => userType == 'student';
  bool get isParent => userType == 'parent';
  int get memberCount => members.length + 1;
  int get chatBadge => unread + groupUnread;

  RoomUiState copyWith({
    RoomPhase? phase,
    String? errorMsg,
    bool clearError = false,
    int? roomId,
    String? roomName,
    int? sessionId,
    String? userType,
    List<RoomMember>? members,
    int? roomVersion,
    Room? room,
    RemoteVideoTrack? teacherScreenTrack,
    bool clearTeacherScreenTrack = false,
    RemoteVideoTrack? teacherCamTrack,
    bool clearTeacherCamTrack = false,
    bool? teacherMicOn,
    bool? teacherSpeaking,
    Map<int, RemoteVideoTrack>? childTracks,
    Set<int>? myChildrenIds,
    int? watchChildId,
    LocalVideoTrack? localCamTrack,
    bool clearLocalCamTrack = false,
    bool? micEnabled,
    bool? handRaised,
    bool? micOn,
    bool? camOn,
    bool? showLocalPip,
    bool? wbOpen,
    bool? wbVisible,
    List<WbStroke>? wbStrokes,
    int? wbVersion,
    String? drawerTab,
    bool clearDrawerTab = false,
    List<ChatMessage>? chatMsgs,
    int? unread,
    int? chatConvId,
    bool? chatHasMore,
    bool? chatSending,
    List<ChatMessage>? groupMsgs,
    int? groupUnread,
    int? groupConvId,
    bool? groupHasMore,
    bool? showGoalDialog,
    bool? showPermCard,
    String? toast,
    int? toastSeq,
  }) {
    return RoomUiState(
      phase: phase ?? this.phase,
      errorMsg: clearError ? null : (errorMsg ?? this.errorMsg),
      roomId: roomId ?? this.roomId,
      roomName: roomName ?? this.roomName,
      sessionId: sessionId ?? this.sessionId,
      userType: userType ?? this.userType,
      members: members ?? this.members,
      roomVersion: roomVersion ?? this.roomVersion,
      room: room ?? this.room,
      teacherScreenTrack: clearTeacherScreenTrack
          ? null
          : (teacherScreenTrack ?? this.teacherScreenTrack),
      teacherCamTrack:
          clearTeacherCamTrack ? null : (teacherCamTrack ?? this.teacherCamTrack),
      teacherMicOn: teacherMicOn ?? this.teacherMicOn,
      teacherSpeaking: teacherSpeaking ?? this.teacherSpeaking,
      childTracks: childTracks ?? this.childTracks,
      myChildrenIds: myChildrenIds ?? this.myChildrenIds,
      watchChildId: watchChildId ?? this.watchChildId,
      localCamTrack:
          clearLocalCamTrack ? null : (localCamTrack ?? this.localCamTrack),
      micEnabled: micEnabled ?? this.micEnabled,
      handRaised: handRaised ?? this.handRaised,
      micOn: micOn ?? this.micOn,
      camOn: camOn ?? this.camOn,
      showLocalPip: showLocalPip ?? this.showLocalPip,
      wbOpen: wbOpen ?? this.wbOpen,
      wbVisible: wbVisible ?? this.wbVisible,
      wbStrokes: wbStrokes ?? this.wbStrokes,
      wbVersion: wbVersion ?? this.wbVersion,
      drawerTab: clearDrawerTab ? null : (drawerTab ?? this.drawerTab),
      chatMsgs: chatMsgs ?? this.chatMsgs,
      unread: unread ?? this.unread,
      chatConvId: chatConvId ?? this.chatConvId,
      chatHasMore: chatHasMore ?? this.chatHasMore,
      chatSending: chatSending ?? this.chatSending,
      groupMsgs: groupMsgs ?? this.groupMsgs,
      groupUnread: groupUnread ?? this.groupUnread,
      groupConvId: groupConvId ?? this.groupConvId,
      groupHasMore: groupHasMore ?? this.groupHasMore,
      showGoalDialog: showGoalDialog ?? this.showGoalDialog,
      showPermCard: showPermCard ?? this.showPermCard,
      toast: toast ?? this.toast,
      toastSeq: toastSeq ?? this.toastSeq,
    );
  }
}

/// 自习室房间控制器 — 进房（joinRoom → LiveKit）/ 白名单订阅 / 白板观看 /
/// 麦克风举手 / 师生单聊 + 班级群 / 专注度上报 / 离开自愈（对齐 H5 RoomPage）
class RoomNotifier extends Notifier<RoomUiState> {
  RoomNotifier(this._args);
  final RoomArgs _args;

  late final Dio _dio;
  late final WsClient _ws;
  final FocusMonitor _focus = FocusMonitor();

  Room? _room;
  bool _disposed = false;
  bool _leaved = false;
  bool _everConnected = false; // 曾成功连接 LiveKit（断连看门狗条件）
  bool _joining = false;
  bool _goalAsked = false; // 学生目标声明只弹一次（重连/重试不再弹）
  bool _reconnBusy = false;
  int _reconnTries = 0;
  JoinRoomResult? _info;
  Timer? _recomputeTimer; // 2s 兜底重算（覆盖晚到竞态）
  WbStroke? _wbActive; // 当前进行中的笔画
  final Set<int> _chatIds = {};
  final Set<int> _groupIds = {};
  bool _chatLoaded = false;
  bool _groupLoaded = false;
  bool _facingFront = true;
  int _myUserId = 0;
  void Function(Map<String, dynamic>)? _micHandler;
  void Function(Map<String, dynamic>)? _chatHandler;

  @override
  RoomUiState build() {
    _dio = ref.read(dioProvider);
    _ws = ref.read(wsClientProvider);
    _myUserId = ref.read(authProvider).user?.id ?? 0;
    _focus.onRemind = (text) => _toast(text);
    ref.onDispose(() {
      _disposed = true;
      _teardown();
      // 页面异常退出（系统返回/路由替换）未主动离开：补偿落库
      if (!_leaved) {
        _leaved = true;
        unawaited(_leaveQuietly());
      }
    });
    // 学生首次进房先弹目标声明（可跳过）；重连/重试不再弹
    Future.microtask(() {
      if (_disposed) return;
      final user = ref.read(authProvider).user;
      if (user?.userType == 'student' && !_goalAsked) {
        _goalAsked = true;
        state = state.copyWith(showGoalDialog: true);
      } else {
        unawaited(enter());
      }
    });
    return RoomUiState(roomId: _args.roomId, wbStrokes: <WbStroke>[]);
  }

  // ============================================================
  // 进房（严格对齐 H5 enter()）
  // ============================================================

  /// 提交目标声明后进房
  void submitGoal(String text) => unawaited(enter(text.trim()));

  /// 跳过目标声明
  void skipGoal() => unawaited(enter());

  /// 进房流程：joinRoom → 白板复位 → 专注度监测 → 预取班级群/家庭 → LiveKit
  Future<void> enter([String goal = '']) async {
    if (_joining || _disposed || _leaved) return;
    _joining = true;
    _reconnTries = 0;
    state = state.copyWith(clearError: true);
    try {
      final (info, err) =
          await joinRoom(_dio, _args.roomId, goal: goal.isEmpty ? null : goal);
      if (_disposed || _leaved) return;
      if (info == null) {
        state = state.copyWith(
            phase: RoomPhase.error, errorMsg: err ?? '无法进入自习室');
        return;
      }
      _info = info;
      state = state.copyWith(
        phase: RoomPhase.connecting,
        roomId: info.roomId,
        roomName: info.roomName,
        sessionId: info.sessionId,
        userType: info.userType,
      );
      // 白板观看层按服务端权威状态初始化（wb-state 是即时消息，中途进房
      // 收不到历史广播；重连时也按此复位，避免"老师早已关闭却仍显示白板"）
      _resetWb(info.whiteboardOpen);
      // 专注度监测：lifecycle/心跳 → focus-events（进出记录已由 join/leave 完成）
      _focus.start(_dio, info.sessionId);
      // 预取班级群会话（懒创建幂等；未读角标与 WS 消息路由依赖 conversation_id）
      unawaited(_initGroup());
      // 家长预取孩子列表（订阅白名单：仅自己孩子视频）
      if (info.userType == 'parent') unawaited(_loadFamily());
      await _connectLiveKit(info.livekitHost, info.livekitToken);
      if (_disposed || _leaved) return;
      state = state.copyWith(phase: RoomPhase.connected);
      if (info.userType == 'student') {
        // 学生：摄像头由权限引导卡内用户手势触发（浏览器/移动端均要求手势）
        state = state.copyWith(showPermCard: true);
      }
    } catch (_) {
      if (_disposed || _leaved) return;
      try {
        await _room?.disconnect();
      } catch (_) {}
      _room = null;
      state = state.copyWith(phase: RoomPhase.error, errorMsg: '连接自习室失败');
    } finally {
      _joining = false;
    }
  }

  // ============================================================
  // LiveKit 连接与白名单订阅
  // ============================================================

  /// LiveKit connect：url 规则 livekitHost 以 wss:// 开头直接用，
  /// 否则回退 ServerConfig.livekitUrl；autoSubscribe 必须关（白名单手动订阅）
  Future<void> _connectLiveKit(String host, String token) async {
    final url = host.startsWith('wss://')
        ? host
        : ServerConfig.instance.livekitUrl;
    final room = Room(
      roomOptions: const RoomOptions(
        adaptiveStream: true,
        dynacast: true,
      ),
    );
    _room = room;
    // 监听器必须在 connect() 之前注册（信令订阅可能先于 connect 返回）
    _registerRoomEvents(room);
    try {
      await room.connect(
        url,
        token,
        connectOptions: const ConnectOptions(
          autoSubscribe: false,
          timeouts: Timeouts(
            connection: Duration(seconds: 25),
            debounce: Duration(milliseconds: 20),
            publish: Duration(seconds: 10),
            subscribe: Duration(seconds: 10),
            peerConnection: Duration(seconds: 25),
            iceRestart: Duration(seconds: 25),
          ),
        ),
      );
    } catch (_) {
      try {
        await room.disconnect();
      } catch (_) {}
      if (identical(_room, room)) _room = null;
      rethrow;
    }
    _everConnected = true;
    // 已在房参与者：登记成员并按白名单重算订阅
    _recomputeSubscriptions();
    // 每 2 秒兜底重算（覆盖订阅/静音晚到竞态；重算即重绘）
    _recomputeTimer?.cancel();
    _recomputeTimer =
        Timer.periodic(const Duration(seconds: 2), (_) => _recomputeSubscriptions());
    _bindWs();
  }

  void _registerRoomEvents(Room room) {
    // 重算模式：TrackSubscribed/TrackUnpublished/TrackMuted/TrackUnmuted/
    // TrackPublished/ParticipantConnected/ParticipantDisconnected 全部触发
    // 统一重算重绘
    room.events.on<TrackSubscribedEvent>((e) => _recomputeSubscriptions());
    room.events.on<TrackUnsubscribedEvent>((e) => _recomputeSubscriptions());
    room.events.on<TrackPublishedEvent>((e) => _recomputeSubscriptions());
    room.events.on<TrackUnpublishedEvent>((e) => _recomputeSubscriptions());
    room.events.on<TrackMutedEvent>((e) => _recomputeSubscriptions());
    room.events.on<TrackUnmutedEvent>((e) => _recomputeSubscriptions());
    room.events.on<ParticipantConnectedEvent>((e) => _recomputeSubscriptions());
    room.events
        .on<ParticipantDisconnectedEvent>((e) => _recomputeSubscriptions());
    // 白板观看（DataChannel）
    room.events.on<DataReceivedEvent>((e) => _onWbData(e.data, e.topic));
    room.events.on<ActiveSpeakersChangedEvent>((e) {
      if (_disposed || _leaved) return;
      final speaking = e.speakers
          .any((s) => _parseMeta(s).userType == 'teacher');
      if (speaking != state.teacherSpeaking) {
        state = state.copyWith(teacherSpeaking: speaking);
      }
    });
    room.events.on<RoomReconnectingEvent>((e) {
      if (_disposed || _leaved) return;
      state = state.copyWith(phase: RoomPhase.reconnecting);
    });
    room.events.on<RoomReconnectedEvent>((e) {
      if (_disposed || _leaved) return;
      // 重连后重新拉白板权威态（joinRoom 时的 whiteboard_open + wb-state 推送）
      _resetWb(_info?.whiteboardOpen ?? false);
      _recomputeSubscriptions();
      state = state.copyWith(phase: RoomPhase.connected);
    });
    room.events.on<RoomDisconnectedEvent>((e) => _onRoomDisconnected());
  }

  /// 断连看门狗：仅对「曾成功连接 LiveKit 的互动角色」生效；
  /// 家长受限观看模式放宽（不主动结束会话）
  void _onRoomDisconnected() {
    if (_disposed || _leaved) return;
    if (state.isParent) {
      _toast('连接已断开，请检查网络');
      state = state.copyWith(phase: RoomPhase.reconnecting);
      return;
    }
    if (!_everConnected) {
      state = state.copyWith(
          phase: RoomPhase.error, errorMsg: '连接已断开，请重新进入');
      return;
    }
    unawaited(_reconnectRoom());
  }

  /// 断线自动重连（重取 token 重建会话；间隔 1s，最多 2 次）
  Future<void> _reconnectRoom() async {
    if (_reconnBusy || _leaved || _disposed || !_everConnected) return;
    _reconnBusy = true;
    _reconnTries += 1;
    _toast('网络波动，正在重连…');
    state = state.copyWith(phase: RoomPhase.reconnecting);
    final wasCamOn = state.camOn;
    final wasMicOn = state.micOn;
    try {
      _focus.stop();
      try {
        await _room?.disconnect();
      } catch (_) {}
      _room = null;
      // 复位远端会话状态（成员/轨）；本地媒体轨需用户手势重新开启
      state = state.copyWith(
        members: const [],
        clearTeacherScreenTrack: true,
        clearTeacherCamTrack: true,
        teacherMicOn: false,
        teacherSpeaking: false,
        childTracks: <int, RemoteVideoTrack>{},
        camOn: false,
        clearLocalCamTrack: true,
        micOn: false,
      );
      // 旧会话已失效，重取 token 并重进房间（不重复弹目标声明）
      final (info, err) = await joinRoom(_dio, _args.roomId);
      if (_disposed || _leaved) return;
      if (info == null) throw Exception(err ?? '重新加入失败');
      _info = info;
      state = state.copyWith(
        sessionId: info.sessionId,
        roomName: info.roomName,
        userType: info.userType,
      );
      _resetWb(info.whiteboardOpen);
      _focus.start(_dio, info.sessionId);
      await _connectLiveKit(info.livekitHost, info.livekitToken);
      if (_disposed || _leaved) return;
      _reconnTries = 0;
      state = state.copyWith(phase: RoomPhase.connected);
      _toast('已重新连接');
      if ((wasCamOn || wasMicOn) && state.isStudent) {
        _toast('请重新开启摄像头/麦克风');
      }
    } catch (_) {
      if (_reconnTries < 2 && !_leaved && !_disposed) {
        _reconnBusy = false;
        Timer(const Duration(seconds: 1), () => unawaited(_reconnectRoom()));
        return;
      }
      _reconnTries = 0;
      if (!_disposed && !_leaved) {
        state = state.copyWith(
            phase: RoomPhase.error, errorMsg: '连接已断开，请重新进入');
      }
    } finally {
      _reconnBusy = false;
    }
  }

  /// 解析参与者 metadata：{user_id, user_type, name}；回退 identity "u-{userId}"
  ({int userId, String name, String userType}) _parseMeta(dynamic p) {
    var userId = 0;
    var name = '';
    var userType = '';
    try {
      final meta = jsonDecode(p.metadata ?? '{}');
      if (meta is Map) {
        userId = (meta['user_id'] as num?)?.toInt() ?? 0;
        name = meta['name'] as String? ?? '';
        userType = meta['user_type'] as String? ?? '';
      }
    } catch (_) {}
    if (userId <= 0) userId = _userIdOf(p.identity as String? ?? '');
    return (userId: userId, name: name, userType: userType);
  }

  int _userIdOf(String identity) {
    final m = RegExp(r'^u-(\d+)$').firstMatch(identity);
    return m != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
  }

  /// 订阅决策矩阵：音频全员订阅；老师视频仅学生订阅；
  /// 家长不订老师视频流，仅订自己孩子的摄像头
  bool _shouldSubscribe(TrackPublication pub,
      ({int userId, String name, String userType}) meta) {
    final src = pub.source;
    if (src == TrackSource.microphone || src == TrackSource.unknown) return true;
    if (meta.userType == 'teacher') return !state.isParent;
    if (state.isParent) return state.myChildrenIds.contains(meta.userId);
    return false;
  }

  /// 统一重算：遍历远端参与者全部轨道 → 白名单订阅 + 大窗轨道归位 + 成员刷新
  void _recomputeSubscriptions() {
    final room = _room;
    if (_disposed || _leaved || room == null || room.isDisposed) return;
    RemoteVideoTrack? screenTrack;
    RemoteVideoTrack? camTrack;
    var teacherMic = false;
    final children = <int, RemoteVideoTrack>{};
    try {
      for (final p in room.remoteParticipants.values) {
        final meta = _parseMeta(p);
        for (final pub in p.audioTrackPublications) {
          final want = _shouldSubscribe(pub, meta);
          if (pub.subscribed != want) {
            final f = want ? pub.subscribe() : pub.unsubscribe();
            unawaited(f.catchError((_) {}));
          }
          if (meta.userType == 'teacher' &&
              pub.source == TrackSource.microphone) {
            teacherMic = pub.subscribed && !pub.muted;
          }
        }
        for (final pub in p.videoTrackPublications) {
          final want = _shouldSubscribe(pub, meta);
          if (pub.subscribed != want) {
            final f = want ? pub.subscribe() : pub.unsubscribe();
            unawaited(f.catchError((_) {}));
          }
          RemoteVideoTrack? vt;
          if (pub.subscribed && !pub.muted) {
            final t = pub.track;
            if (t != null) vt = t;
          }
          if (meta.userType == 'teacher') {
            if (pub.source == TrackSource.screenShareVideo) {
              screenTrack = vt;
            } else if (pub.source == TrackSource.camera) {
              camTrack = vt;
            }
          }
          if (meta.userType == 'student' &&
              pub.source == TrackSource.camera &&
              vt != null &&
              state.myChildrenIds.contains(meta.userId)) {
            children[meta.userId] = vt;
          }
        }
      }
    } catch (_) {
      // 派生异常静默（下一轮兜底重算自愈）
    }
    state = state.copyWith(
      teacherScreenTrack: screenTrack,
      clearTeacherScreenTrack: screenTrack == null,
      teacherCamTrack: camTrack,
      clearTeacherCamTrack: camTrack == null,
      teacherMicOn: teacherMic,
      childTracks: children,
    );
    _refreshMembers();
    _bump();
  }

  /// 成员列表派生（本地参与者不进列表；人数已 +1）
  void _refreshMembers() {
    final room = _room;
    if (room == null) return;
    final list = <RoomMember>[];
    try {
      for (final p in room.remoteParticipants.values) {
        final meta = _parseMeta(p);
        TrackPublication? micPub;
        TrackPublication? camPub;
        for (final pub in p.audioTrackPublications) {
          if (pub.source == TrackSource.microphone) micPub = pub;
        }
        for (final pub in p.videoTrackPublications) {
          if (pub.source == TrackSource.camera) camPub = pub;
        }
        list.add(RoomMember(
          identity: p.identity,
          userId: meta.userId,
          name: meta.name,
          userType: meta.userType,
          micOn: micPub != null && !micPub.muted,
          camOn: camPub != null && !camPub.muted,
        ));
      }
    } catch (_) {}
    state = state.copyWith(members: list);
  }

  /// 轨道/成员变更版本号递增（触发视频瓦片重建与白板重绘）
  void _bump() {
    if (_disposed || _leaved) return;
    state = state.copyWith(roomVersion: state.roomVersion + 1);
  }

  // ============================================================
  // 控制条动作（学生）
  // ============================================================

  /// 麦克风按钮：未授权态点击 = 举手（等待态再点 = 取消举手）；
  /// 已授权态点击 = 本地开/关麦
  Future<void> toggleMic() async {
    if (state.isParent) {
      _toast('家长旁听模式，无需开麦');
      return;
    }
    if (!state.micEnabled) {
      if (state.handRaised) {
        final err = await handLower(_dio, _args.roomId);
        if (_disposed) return;
        if (err == null) {
          state = state.copyWith(handRaised: false);
        } else {
          _toast(err);
        }
        return;
      }
      final err = await handRaise(_dio, _args.roomId);
      if (_disposed) return;
      if (err != null) {
        _toast(err);
        return;
      }
      state = state.copyWith(handRaised: true);
      _toast('已举手，等待老师批准开麦');
      return;
    }
    final p = _room?.localParticipant;
    if (p == null) return;
    try {
      final next = !state.micOn;
      await p.setMicrophoneEnabled(next);
      if (_disposed) return;
      state = state.copyWith(micOn: next);
    } catch (_) {
      _toast('麦克风开启失败，请检查权限');
    }
  }

  /// 摄像头开关（开启分支内完成权限请求 → setCameraEnabled）
  Future<void> toggleCam() async {
    if (state.isParent) return;
    if (state.camOn) {
      try {
        await _room?.localParticipant?.setCameraEnabled(false);
        if (_disposed) return;
        state = state.copyWith(camOn: false, clearLocalCamTrack: true);
      } catch (_) {
        _toast('摄像头关闭失败，请重试');
      }
      return;
    }
    await _openCamera();
  }

  /// 权限引导卡「开启摄像头」：请求权限 → 开摄像头 → 成功关闭引导。
  /// 返回是否开启成功（供权限弹窗决定是否关闭）
  Future<bool> enableCamera() async {
    final ok = await _openCamera();
    if (ok && !_disposed) state = state.copyWith(showPermCard: false);
    return ok;
  }

  void dismissPermCard() {
    state = state.copyWith(showPermCard: false);
  }

  /// 开摄像头：权限（麦克风+摄像头一次申请，麦克风用于老师批准开麦）→ 发布
  Future<bool> _openCamera() async {
    final p = _room?.localParticipant;
    if (p == null) return false;
    final (micOk, camOk) = await PermissionGuide.requestMicAndCamera();
    if (_disposed || _leaved) return false;
    if (!micOk) _toast('麦克风权限未授权，老师批准后将无法发言');
    if (!camOk) {
      _toast('摄像头权限未授权，请在系统设置中开启');
      return false;
    }
    try {
      await p.setCameraEnabled(true, cameraCaptureOptions: _camOptions());
      if (_disposed) return false;
      state = state.copyWith(camOn: true, localCamTrack: _localCamTrack());
      return true;
    } catch (_) {
      _toast('摄像头开启失败，请检查权限后重试');
      return false;
    }
  }

  LocalVideoTrack? _localCamTrack() {
    try {
      final pub = _room?.localParticipant
          ?.getTrackPublicationBySource(TrackSource.camera);
      return pub?.track is LocalVideoTrack
          ? pub!.track as LocalVideoTrack
          : null;
    } catch (_) {
      return null;
    }
  }

  CameraCaptureOptions _camOptions() => CameraCaptureOptions(
        cameraPosition:
            _facingFront ? CameraPosition.front : CameraPosition.back,
        params: VideoParametersPresets.h360_169,
        maxFrameRate: 15,
      );

  /// 翻转摄像头：切换 facingMode 后停轨重新采集
  Future<void> flipCam() async {
    if (state.isParent) return;
    if (!state.camOn) {
      await toggleCam();
      if (!state.camOn) return;
    }
    _facingFront = !_facingFront;
    try {
      final p = _room?.localParticipant;
      if (p == null) return;
      await p.setCameraEnabled(false);
      await p.setCameraEnabled(true, cameraCaptureOptions: _camOptions());
      if (_disposed) return;
      state = state.copyWith(camOn: true, localCamTrack: _localCamTrack());
    } catch (_) {
      _toast('翻转摄像头失败，请重试');
    }
  }

  // ============================================================
  // WS：老师批准/收回麦克风（server zixi_handler zixi.mic）
  // ============================================================

  void _bindWs() {
    if (_micHandler != null) return;
    _micHandler = _onMicWs;
    _chatHandler = _onChatWs;
    _ws.on('zixi.mic', _micHandler!);
    _ws.on('message.new', _chatHandler!);
  }

  void _unbindWs() {
    final m = _micHandler;
    if (m != null) {
      try {
        _ws.off('zixi.mic', m);
      } catch (_) {}
      _micHandler = null;
    }
    final c = _chatHandler;
    if (c != null) {
      try {
        _ws.off('message.new', c);
      } catch (_) {}
      _chatHandler = null;
    }
  }

  void _onMicWs(Map<String, dynamic> data) {
    if (_disposed || _leaved) return;
    final allowed = data['allowed'];
    if (allowed is! bool) return;
    state = state.copyWith(micEnabled: allowed, handRaised: false);
    final p = _room?.localParticipant;
    if (p == null) return;
    if (allowed) {
      _toast('老师已批准你的发言');
      unawaited(p.setMicrophoneEnabled(true).then((_) {
        if (!_disposed && !_leaved) state = state.copyWith(micOn: true);
      }).catchError((Object _) {
        _toast('麦克风开启失败，请点击底部「麦克风」按钮重试');
      }));
    } else {
      state = state.copyWith(micOn: false);
      unawaited(p.setMicrophoneEnabled(false).catchError((Object _) => null));
      _toast('老师已收回麦克风');
    }
  }

  // ============================================================
  // 聊天：师生单聊（P2P 学生↔本班老师）+ 班级群（只读）
  // ============================================================

  /// 老师定位：优先在房成员，回退列表页跳转携带参数（老师未进房也可单聊）
  int get _effectiveTeacherId {
    for (final m in state.members) {
      if (m.userType == 'teacher' && m.userId > 0) return m.userId;
    }
    return _args.teacherId;
  }

  void _appendChat(ChatMessage m) {
    if (m.id <= 0 || _chatIds.contains(m.id)) return;
    _chatIds.add(m.id);
    final list = [...state.chatMsgs, m]..sort((a, b) => a.id.compareTo(b.id));
    state = state.copyWith(chatMsgs: list);
  }

  void _appendGroup(ChatMessage m) {
    if (m.id <= 0 || _groupIds.contains(m.id)) return;
    _groupIds.add(m.id);
    final list = [...state.groupMsgs, m]..sort((a, b) => a.id.compareTo(b.id));
    state = state.copyWith(groupMsgs: list);
  }

  /// 打开抽屉（家长点「聊天」落到班级群：服务端白名单禁止家长参与师生单聊）
  void openDrawer(String? tab) {
    var t = tab;
    if (t == 'chat' && state.isParent) t = 'group';
    if (t == 'chat') {
      state = state.copyWith(unread: 0);
      unawaited(ensureChatLoaded());
    }
    if (t == 'group') {
      state = state.copyWith(groupUnread: 0);
      unawaited(ensureGroupLoaded());
    }
    final next = state.drawerTab == t ? null : t;
    state = state.copyWith(
      drawerTab: next,
      clearDrawerTab: next == null,
    );
  }

  void closeDrawer() {
    state = state.copyWith(drawerTab: null, clearDrawerTab: true);
  }

  void markChatRead() => _markChatRead();

  void _markChatRead() {
    final msgs = state.chatMsgs;
    if (state.chatConvId > 0 && msgs.isNotEmpty) {
      _ws.send('message.read', {
        'conversation_id': state.chatConvId,
        'last_read_msg_id': msgs.last.id,
      });
    }
  }

  void markGroupRead() => _markGroupRead();

  void _markGroupRead() {
    final msgs = state.groupMsgs;
    if (state.groupConvId > 0 && msgs.isNotEmpty) {
      _ws.send('message.read', {
        'conversation_id': state.groupConvId,
        'last_read_msg_id': msgs.last.id,
      });
    }
  }

  Future<void> ensureChatLoaded() async {
    if (_chatLoaded) return;
    _chatLoaded = true;
    await _loadChatHistory();
    _markChatRead();
  }

  Future<void> _loadChatHistory([int? beforeId]) async {
    if (state.chatConvId <= 0) return; // 尚无会话（首次聊天）时依赖实时消息
    try {
      final list = await listMessages(_dio, state.chatConvId, beforeId: beforeId);
      if (_disposed || _leaved) return;
      for (final m in list) {
        _appendChat(m);
      }
      state = state.copyWith(chatHasMore: list.length >= 20);
    } catch (_) {}
  }

  Future<void> loadOlderChat() async {
    final msgs = state.chatMsgs;
    if (msgs.isEmpty) return;
    await _loadChatHistory(msgs.first.id);
  }

  Future<void> sendChatMsg(String text) async {
    final content = text.trim();
    if (content.isEmpty || state.chatSending) return;
    final tid = _effectiveTeacherId;
    if (tid == 0) {
      _toast('老师暂未进入自习室');
      return;
    }
    state = state.copyWith(chatSending: true);
    try {
      final (res, err) = await sendChat(_dio, tid, content);
      if (_disposed || _leaved) return;
      if (res != null) {
        if (state.chatConvId == 0 && res.conversationId > 0) {
          state = state.copyWith(chatConvId: res.conversationId);
        }
        _appendChat(res);
        _markChatRead();
      } else if (err != null) {
        _toast(err);
      }
    } finally {
      if (!_disposed) state = state.copyWith(chatSending: false);
    }
  }

  /// 进房即取班级群会话（懒创建幂等）；失败时打开页签兜底重取
  Future<void> _initGroup() async {
    try {
      final res = await getClassGroup(_dio, _args.roomId);
      if (_disposed || _leaved) return;
      final convId = res?.conversation.id ?? 0;
      if (convId > 0) state = state.copyWith(groupConvId: convId);
    } catch (_) {}
  }

  Future<void> ensureGroupLoaded() async {
    if (state.groupConvId <= 0) await _initGroup();
    if (_groupLoaded) return;
    _groupLoaded = true;
    await _loadGroupHistory();
  }

  Future<void> _loadGroupHistory([int? beforeId]) async {
    if (state.groupConvId <= 0) return;
    try {
      final list =
          await listMessages(_dio, state.groupConvId, beforeId: beforeId);
      if (_disposed || _leaved) return;
      for (final m in list) {
        _appendGroup(m);
      }
      state = state.copyWith(groupHasMore: list.length >= 20);
    } catch (_) {}
  }

  Future<void> loadOlderGroup() async {
    final msgs = state.groupMsgs;
    if (msgs.isEmpty) return;
    await _loadGroupHistory(msgs.first.id);
  }

  /// WS 实时消息路由：班级群消息优先（老师群发的 sender_id 也是本班老师，
  /// 不先分流会误入师生单聊列表），再走师生单聊
  void _onChatWs(Map<String, dynamic> data) {
    if (_disposed || _leaved) return;
    final ChatMessage m;
    try {
      m = ChatMessage.fromJson(data);
    } catch (_) {
      return;
    }
    if (m.id <= 0) return;
    final mine = m.senderId == _myUserId;
    final s = state;
    // 班级群消息
    if (s.groupConvId > 0 && m.conversationId == s.groupConvId) {
      if (m.type == 7) return; // 通话记录消息丢弃
      _appendGroup(m);
      if (!mine) {
        if (s.drawerTab == 'group') {
          _markGroupRead();
        } else {
          state = state.copyWith(groupUnread: state.groupUnread + 1);
        }
      }
      return;
    }
    // 师生单聊（老师来信 / 本人消息回显，按 id 去重）
    final tid = _effectiveTeacherId;
    if (tid == 0) return;
    final related = m.senderId == tid ||
        (s.chatConvId > 0 && m.conversationId == s.chatConvId);
    if (!related) return;
    if (m.type == 7) return;
    if (m.conversationId > 0 && s.chatConvId == 0) {
      state = state.copyWith(chatConvId: m.conversationId);
    }
    _appendChat(m);
    if (!mine) {
      if (state.drawerTab == 'chat') {
        _markChatRead();
      } else {
        state = state.copyWith(unread: state.unread + 1);
      }
    }
  }

  // ============================================================
  // 白板观看（wb-state/wb-draw/wb-erase/wb-clear DataChannel）
  // ============================================================

  /// 按服务端权威状态初始化白板观看层（进房/重连/Reconnected 时调用）。
  /// 笔画整体替换为新的可变列表（后续 wb-draw 逐点追加），
  /// 避免对不可变默认列表原地修改
  void _resetWb(bool open) {
    _wbActive = null;
    state = state.copyWith(
      wbOpen: open,
      wbVisible: true,
      wbStrokes: <WbStroke>[],
      wbVersion: state.wbVersion + 1,
    );
  }

  /// 本地关闭/恢复白板层（对齐 H5 wbVisible）
  void setWbVisible(bool visible) {
    state = state.copyWith(wbVisible: visible);
  }

  void setShowLocalPip(bool visible) {
    state = state.copyWith(showLocalPip: visible);
  }

  /// 家长切换观看孩子
  void setWatchChild(int userId) {
    if (userId <= 0) return;
    state = state.copyWith(watchChildId: userId);
  }

  /// wb-draw payload：{x,y,p,c,sw,t,new}（归一化 0-1 坐标，p 压感可选）
  void _onWbData(List<int> data, String? topic) {
    if (_disposed || _leaved) return;
    if (topic == null || topic.isEmpty) return;
    Map<String, dynamic> j;
    try {
      j = jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (topic == WbTopics.state) {
      final open = j['open'] == true;
      _resetWb(open);
    } else if (topic == WbTopics.draw) {
      // p 为可选压感字段（0.0~1.0）：缺省/非法不记录，该笔画保持恒定线宽渲染
      final pressure = (j['p'] as num?)?.toDouble();
      final pt = WbPoint(
        x: (j['x'] as num?)?.toDouble() ?? 0,
        y: (j['y'] as num?)?.toDouble() ?? 0,
        pressure: pressure != null && pressure >= 0 && pressure <= 1
            ? pressure
            : null,
      );
      if (j['new'] == true || _wbActive == null) {
        _wbActive = WbStroke(
          color: (j['c'] as num?)?.toInt() ?? 0xFF000000,
          width: (j['sw'] as num?)?.toDouble() ?? 4,
          eraser: j['t'] == 'eraser',
          pts: [pt],
        );
        state.wbStrokes.add(_wbActive!);
      } else {
        _wbActive!.pts.add(pt);
      }
      state = state.copyWith(wbVersion: state.wbVersion + 1);
    } else if (topic == WbTopics.erase) {
      // 老师端橡皮：按笔画序号删除对应整笔并重绘（兼容 i/index/idx/strokeIndex）
      final raw = j['i'] ?? j['index'] ?? j['idx'] ?? j['strokeIndex'];
      final idx = raw is num ? raw.toInt() : -1;
      final strokes = state.wbStrokes;
      if (idx >= 0 && idx < strokes.length) {
        if (identical(_wbActive, strokes[idx])) _wbActive = null;
        strokes.removeAt(idx);
        state = state.copyWith(wbVersion: state.wbVersion + 1);
      }
    } else if (topic == WbTopics.clear) {
      _wbActive = null;
      state = state.copyWith(
        wbStrokes: <WbStroke>[],
        wbVersion: state.wbVersion + 1,
      );
    }
  }

  // ============================================================
  // 家长：孩子列表预取
  // ============================================================

  Future<void> _loadFamily() async {
    try {
      final fam = await getMyFamily(_dio);
      if (_disposed || _leaved) return;
      final children = fam?.members
              .where((m) =>
                  m.userType == 'student' && m.accountStatus == 'active')
              .toList() ??
          const <FamilyMemberItem>[];
      if (children.isEmpty) return;
      final ids = children.map((m) => m.id).toSet();
      state = state.copyWith(
        myChildrenIds: ids,
        watchChildId: children.first.id,
      );
    } catch (_) {}
  }

  // ============================================================
  // 离开与自愈
  // ============================================================

  void _toast(String msg) {
    if (_disposed || _leaved) return;
    state = state.copyWith(toast: msg, toastSeq: state.toastSeq + 1);
  }

  /// 用户主动离开：flushFocus → leaveRoom → disconnect → 幂等 teardown
  Future<void> leaveNow() async {
    if (_leaved) return;
    _leaved = true;
    try {
      await _focus.flushFocusEvents();
    } catch (_) {}
    try {
      await leaveRoom(_dio, _args.roomId);
    } catch (_) {}
    _teardown();
    if (!_disposed) {
      state = state.copyWith(phase: RoomPhase.ended);
    }
  }

  /// dispose 补偿：事件落库 + 离房（fire-and-forget，不阻塞 UI）
  Future<void> _leaveQuietly() async {
    try {
      await _focus.flushFocusEvents();
    } catch (_) {}
    try {
      await leaveRoom(_dio, _args.roomId);
    } catch (_) {}
  }

  /// 幂等 teardown：周期器/WS 监听/专注度/LiveKit 全部复位
  void _teardown() {
    _recomputeTimer?.cancel();
    _recomputeTimer = null;
    _unbindWs();
    _focus.stop();
    try {
      _room?.disconnect();
    } catch (_) {}
    _room = null;
  }
}

/// 房间 Provider（按房间参数化，autoDispose：页面关闭即销毁并释放资源）
final roomProvider = NotifierProvider.autoDispose
    .family<RoomNotifier, RoomUiState, RoomArgs>(
  RoomNotifier.new,
);
