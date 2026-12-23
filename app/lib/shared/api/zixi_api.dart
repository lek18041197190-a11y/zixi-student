import 'package:dio/dio.dart';

import '../../core/network/api_response.dart';
import '../../core/network/dio_client.dart';

// ============================================================
// 自习业务接口层 — 对齐 H5 src/api/zixi.ts（server zixiH5 路由组）
// 全部端点/字段名与 H5 精确一致；学生/家长共用，角色差异由服务端校验
// ============================================================

// ---- 个人课表 ----
class ScheduleItem {
  final int studentId;
  final String studentName;
  final int courseId;
  final String courseName;
  final String categoryName;
  final int teacherId;
  final String teacherName;
  final int roomId;
  final String roomName;
  final int slotId;
  final String date; // 2026-01-02
  final int weekday; // 1=周一 ... 7=周日
  final String startHm; // "HH:mm"
  final String endHm;
  final String status; // present/absent/leave/ongoing/upcoming
  final int leaveId;

  ScheduleItem({
    required this.studentId,
    required this.studentName,
    required this.courseId,
    required this.courseName,
    required this.categoryName,
    required this.teacherId,
    required this.teacherName,
    required this.roomId,
    required this.roomName,
    required this.slotId,
    required this.date,
    required this.weekday,
    required this.startHm,
    required this.endHm,
    required this.status,
    this.leaveId = 0,
  });

  factory ScheduleItem.fromJson(Map<String, dynamic> j) => ScheduleItem(
        studentId: (j['student_id'] as num?)?.toInt() ?? 0,
        studentName: j['student_name'] as String? ?? '',
        courseId: (j['course_id'] as num?)?.toInt() ?? 0,
        courseName: j['course_name'] as String? ?? '',
        categoryName: j['category_name'] as String? ?? '',
        teacherId: (j['teacher_id'] as num?)?.toInt() ?? 0,
        teacherName: j['teacher_name'] as String? ?? '',
        roomId: (j['room_id'] as num?)?.toInt() ?? 0,
        roomName: j['room_name'] as String? ?? '',
        slotId: (j['slot_id'] as num?)?.toInt() ?? 0,
        date: j['date'] as String? ?? '',
        weekday: (j['weekday'] as num?)?.toInt() ?? 1,
        startHm: j['start_hm'] as String? ?? '',
        endHm: j['end_hm'] as String? ?? '',
        status: j['status'] as String? ?? '',
        leaveId: (j['leave_id'] as num?)?.toInt() ?? 0,
      );
}

class ScheduleDay {
  final String date;
  final int weekday;
  final List<ScheduleItem> items;

  ScheduleDay({required this.date, required this.weekday, required this.items});

  factory ScheduleDay.fromJson(Map<String, dynamic> j) => ScheduleDay(
        date: j['date'] as String? ?? '',
        weekday: (j['weekday'] as num?)?.toInt() ?? 1,
        items: (j['items'] as List? ?? [])
            .map((e) => ScheduleItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// 学生本人/家长孩子(student_id)个人课表；from/to 缺省=本周
Future<List<ScheduleDay>> getSchedule(Dio dio,
    {String? from, String? to, int? studentId}) async {
  final resp = await getRequest<List<dynamic>>(dio, '/zixi/schedule', query: {
    if (from != null && from.isNotEmpty) 'from': from,
    if (to != null && to.isNotEmpty) 'to': to,
    'student_id': ?studentId,
  });
  if (!resp.isSuccess || resp.data == null) return [];
  return resp.data!
      .map((e) => ScheduleDay.fromJson(e as Map<String, dynamic>))
      .toList();
}

// ---- 请假 ----
class LeaveRecord {
  final int id;
  final int studentId;
  final String studentName;
  final int courseId;
  final String courseName;
  final String date;
  final int weekday;
  final int timeSlotId;
  final String slotDesc; // "全天时段" 或 "周三 18:00-20:00"
  final String reason;
  final int status; // 0待审核 1已批准 2已拒绝
  final String approverName;
  final String createdAt;

  LeaveRecord({
    required this.id,
    required this.studentId,
    required this.studentName,
    required this.courseId,
    required this.courseName,
    required this.date,
    required this.weekday,
    required this.timeSlotId,
    required this.slotDesc,
    required this.reason,
    required this.status,
    required this.approverName,
    required this.createdAt,
  });

  factory LeaveRecord.fromJson(Map<String, dynamic> j) => LeaveRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        studentId: (j['student_id'] as num?)?.toInt() ?? 0,
        studentName: j['student_name'] as String? ?? '',
        courseId: (j['course_id'] as num?)?.toInt() ?? 0,
        courseName: j['course_name'] as String? ?? '',
        date: j['date'] as String? ?? '',
        weekday: (j['weekday'] as num?)?.toInt() ?? 1,
        timeSlotId: (j['time_slot_id'] as num?)?.toInt() ?? 0,
        slotDesc: j['slot_desc'] as String? ?? '',
        reason: j['reason'] as String? ?? '',
        status: (j['status'] as num?)?.toInt() ?? 0,
        approverName: j['approver_name'] as String? ?? '',
        createdAt: j['created_at'] as String? ?? '',
      );
}

Future<List<LeaveRecord>> getMyLeaves(Dio dio, {int? studentId}) async {
  final resp = await getRequest<List<dynamic>>(dio, '/zixi/leaves',
      query: {'student_id': ?studentId});
  if (!resp.isSuccess || resp.data == null) return [];
  return resp.data!
      .map((e) => LeaveRecord.fromJson(e as Map<String, dynamic>))
      .toList();
}

/// 返回 (新请假 id, 错误消息)；错误消息非 null 表示失败
Future<(int, String?)> createLeave(Dio dio,
    {required int studentId,
    required int courseId,
    required String date,
    int? timeSlotId,
    required String reason}) async {
  try {
    final resp = await postRequest<Map<String, dynamic>>(dio, '/zixi/leaves',
        data: {
          'student_id': studentId,
          'course_id': courseId,
          'date': date,
          'time_slot_id': ?timeSlotId,
          'reason': reason,
        });
    if (resp.isSuccess) {
      return ((resp.data?['id'] as num?)?.toInt() ?? 0, null);
    }
    return (0, resp.message);
  } on DioException catch (e) {
    return (0, _dioErrMsg(e));
  }
}

// ---- 我的自习室 ----
class RoomWindow {
  final int weekday;
  final String start;
  final String end;

  RoomWindow({required this.weekday, required this.start, required this.end});

  factory RoomWindow.fromJson(Map<String, dynamic> j) => RoomWindow(
        weekday: (j['weekday'] as num?)?.toInt() ?? 1,
        start: j['start'] as String? ?? '',
        end: j['end'] as String? ?? '',
      );
}

class MyRoomItem {
  final int id;
  final String name;
  final int teacherId;
  final String teacherName;
  final String availableMode; // all_day/custom
  final List<RoomWindow>? customWindows;
  final bool canJoinNow;
  final int status;

  MyRoomItem({
    required this.id,
    required this.name,
    required this.teacherId,
    required this.teacherName,
    required this.availableMode,
    this.customWindows,
    required this.canJoinNow,
    required this.status,
  });

  factory MyRoomItem.fromJson(Map<String, dynamic> j) => MyRoomItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        teacherId: (j['teacher_id'] as num?)?.toInt() ?? 0,
        teacherName: j['teacher_name'] as String? ?? '',
        availableMode: j['available_mode'] as String? ?? 'all_day',
        customWindows: (j['custom_windows'] as List?)
            ?.map((e) => RoomWindow.fromJson(e as Map<String, dynamic>))
            .toList(),
        canJoinNow: j['can_join_now'] == true,
        status: (j['status'] as num?)?.toInt() ?? 0,
      );
}

Future<List<MyRoomItem>> getMyRooms(Dio dio) async {
  final resp = await getRequest<List<dynamic>>(dio, '/zixi/rooms');
  if (!resp.isSuccess || resp.data == null) return [];
  return resp.data!
      .map((e) => MyRoomItem.fromJson(e as Map<String, dynamic>))
      .toList();
}

// ---- 进出房 ----
class JoinRoomResult {
  final int roomId;
  final String roomName;
  final String livekitRoom;
  final String livekitToken;
  final String livekitHost;
  final String userType;
  final int sessionId;
  final bool whiteboardOpen; // 老师白板权威状态（进房/重连时初始化观看层）

  JoinRoomResult({
    required this.roomId,
    required this.roomName,
    required this.livekitRoom,
    required this.livekitToken,
    required this.livekitHost,
    required this.userType,
    required this.sessionId,
    required this.whiteboardOpen,
  });

  factory JoinRoomResult.fromJson(Map<String, dynamic> j) => JoinRoomResult(
        roomId: (j['room_id'] as num?)?.toInt() ?? 0,
        roomName: j['room_name'] as String? ?? '',
        livekitRoom: j['livekit_room'] as String? ?? '',
        livekitToken: j['livekit_token'] as String? ?? '',
        livekitHost: j['livekit_host'] as String? ?? '',
        userType: j['user_type'] as String? ?? '',
        sessionId: (j['session_id'] as num?)?.toInt() ?? 0,
        whiteboardOpen: j['whiteboard_open'] == true,
      );
}

/// 返回 (结果, 错误消息)
Future<(JoinRoomResult?, String?)> joinRoom(Dio dio, int roomId,
    {String? goal}) async {
  try {
    final resp = await postRequest<JoinRoomResult>(
        dio, '/zixi/rooms/$roomId/join',
        data: (goal != null && goal.isNotEmpty) ? {'goal': goal} : null,
        fromJsonT: (d) =>
            JoinRoomResult.fromJson(d as Map<String, dynamic>));
    if (resp.isSuccess && resp.data != null) return (resp.data!, null);
    return (null, resp.message);
  } on DioException catch (e) {
    return (null, _dioErrMsg(e));
  }
}

/// 一对一通话白板权威状态（接通后初始化观看层；wb-state 即时消息对中途进入者不可见）
Future<bool> getCallWhiteboard(Dio dio, int callId) async {
  final resp = await getRequest<Map<String, dynamic>>(
      dio, '/zixi/calls/$callId/whiteboard');
  return resp.isSuccess && resp.data?['open'] == true;
}

Future<String?> leaveRoom(Dio dio, int roomId) async {
  try {
    final resp = await postRequest<dynamic>(dio, '/zixi/rooms/$roomId/leave');
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (e) {
    return _dioErrMsg(e);
  }
}

// ---- 举手 ----
Future<String?> handRaise(Dio dio, int roomId) async {
  try {
    final resp = await postRequest<dynamic>(dio, '/zixi/rooms/$roomId/hand-raise');
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (e) {
    return _dioErrMsg(e);
  }
}

Future<String?> handLower(Dio dio, int roomId) async {
  try {
    final resp = await postRequest<dynamic>(dio, '/zixi/rooms/$roomId/hand-lower');
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (e) {
    return _dioErrMsg(e);
  }
}

// ---- 专注度上报 ----
class FocusEventInput {
  final String type; // hidden/blur/no_response/focus/visible
  final String startedAt; // RFC3339
  final String? endedAt;

  FocusEventInput({required this.type, required this.startedAt, this.endedAt});

  Map<String, dynamic> toMap() => {
        'type': type,
        'started_at': startedAt,
        if (endedAt != null) 'ended_at': endedAt,
      };
}

Future<String?> reportFocusEvents(
    Dio dio, int sessionId, List<FocusEventInput> events) async {
  try {
    final resp = await postRequest<dynamic>(dio, '/zixi/focus-events', data: {
      'session_id': sessionId,
      'events': events.map((e) => e.toMap()).toList(),
    });
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (_) {
    return 'network';
  }
}

// ---- 师生聊天（服务端 teacher↔student 白名单；家长不参与） ----
class ChatMessage {
  final int id;
  final int conversationId;
  final int senderId;
  final String? senderName;
  final String content;
  final int type; // 1文本 2图片 3文件 4系统 5视频 6会议录像 7通话记录（媒体消息渲染 file_url）
  final String? fileUrl;
  final String? fileName;
  final int? fileSize;
  final String? thumbnailUrl;
  final String createdAt;

  ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.senderName,
    required this.content,
    this.type = 1,
    this.fileUrl,
    this.fileName,
    this.fileSize,
    this.thumbnailUrl,
    required this.createdAt,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: (j['id'] as num?)?.toInt() ?? 0,
        conversationId: (j['conversation_id'] as num?)?.toInt() ?? 0,
        senderId: (j['sender_id'] as num?)?.toInt() ?? 0,
        senderName: j['sender_name'] as String?,
        content: j['content'] as String? ?? '',
        type: (j['type'] as num?)?.toInt() ?? 1,
        fileUrl: j['file_url'] as String?,
        fileName: j['file_name'] as String?,
        fileSize: (j['file_size'] as num?)?.toInt(),
        thumbnailUrl: j['thumbnail_url'] as String?,
        createdAt: j['created_at'] as String? ?? '',
      );
}

/// 返回 (消息, 错误消息)
Future<(ChatMessage?, String?)> sendChat(Dio dio, int peerId, String content,
    {int? mediaType, String? fileUrl, String? fileName, int? fileSize}) async {
  try {
    final resp = await postRequest<ChatMessage>(dio, '/zixi/chat', data: {
      'peer_id': peerId,
      'content': content,
      'type': ?mediaType,
      'file_url': ?fileUrl,
      'file_name': ?fileName,
      'file_size': ?fileSize,
    }, fromJsonT: (d) => ChatMessage.fromJson(d as Map<String, dynamic>));
    if (resp.isSuccess && resp.data != null) return (resp.data!, null);
    return (null, resp.message);
  } on DioException catch (e) {
    return (null, _dioErrMsg(e));
  }
}

// ---- 通用文件上传（IM 附件；POST /files/upload 字段 file；视频返回 thumbnail_url） ----
class UploadResult {
  final String fileUrl; // avatar_url 字段承载通用文件地址
  final String? thumbnailUrl;

  UploadResult({required this.fileUrl, this.thumbnailUrl});

  factory UploadResult.fromJson(Map<String, dynamic> j) => UploadResult(
        fileUrl: j['avatar_url'] as String? ?? '',
        thumbnailUrl: j['thumbnail_url'] as String?,
      );
}

/// 上传可达 100MB，放宽超时
Future<(UploadResult?, String?)> uploadFile(Dio dio, MultipartFile file) async {
  try {
    final resp = await dio.post('/files/upload',
        data: FormData.fromMap({'file': file}),
        options: Options(contentType: 'multipart/form-data', sendTimeout: const Duration(seconds: 120), receiveTimeout: const Duration(seconds: 120)));
    final apiResp = ApiResponse.fromJson(
        resp.data, (d) => UploadResult.fromJson(d as Map<String, dynamic>));
    if (apiResp.isSuccess && apiResp.data != null) return (apiResp.data!, null);
    return (null, apiResp.message);
  } on DioException catch (e) {
    return (null, _dioErrMsg(e));
  }
}

// ---- 会话 ----
class ConversationItem {
  final int id;
  final String? name;
  final int? type;
  final int? memberCount;
  final String? lastMessageAt;

  /// 服务端 last_msg 速览（GET /conversations 返回：
  /// {content,sender_name,created_at,type,file_name,revoked}），
  /// 用于会话列表初始预览与未读数（WS 只在在线期间增量推送）
  final Map<String, dynamic>? lastMsg;

  /// 服务端未读数（unread_count）
  final int? unreadCount;

  ConversationItem({
    required this.id,
    this.name,
    this.type,
    this.memberCount,
    this.lastMessageAt,
    this.lastMsg,
    this.unreadCount,
  });

  factory ConversationItem.fromJson(Map<String, dynamic> j) =>
      ConversationItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String?,
        type: (j['type'] as num?)?.toInt(),
        memberCount: (j['member_count'] as num?)?.toInt(),
        lastMessageAt: j['last_message_at'] as String?,
        lastMsg: j['last_msg'] as Map<String, dynamic>?,
        unreadCount: (j['unread_count'] as num?)?.toInt(),
      );

  /// 服务端 last_msg → 列表预览用 ChatMessage（id=0 仅预览，
  /// 不进聊天页消息列表；revoked 显示撤回文案）
  ChatMessage? get serverLastPreview {
    final lm = lastMsg;
    if (lm == null) return null;
    final revoked = lm['revoked'] == true;
    return ChatMessage(
      id: 0,
      conversationId: id,
      senderId: 0,
      senderName: lm['sender_name'] as String?,
      content: revoked ? '消息已撤回' : lm['content'] as String? ?? '',
      type: (lm['type'] as num?)?.toInt() ?? 1,
      fileName: lm['file_name'] as String?,
      createdAt: lm['created_at'] as String? ?? '',
    );
  }
}

Future<List<ConversationItem>> listConversations(Dio dio) async {
  final resp = await getRequest<List<dynamic>>(dio, '/conversations');
  if (!resp.isSuccess || resp.data == null) return [];
  return resp.data!
      .map((e) => ConversationItem.fromJson(e as Map<String, dynamic>))
      .toList();
}

/// 分页响应 {list:[...],total,page,page_size}——取 list
Future<List<ChatMessage>> listMessages(Dio dio, int conversationId,
    {int? beforeId}) async {
  final resp = await getRequest<Map<String, dynamic>>(
      dio, '/conversations/$conversationId/messages',
      query: {'before_id': ?beforeId});
  if (!resp.isSuccess || resp.data == null) return [];
  final rawList =
      resp.data!['list'] as List<dynamic>? ?? const <dynamic>[];
  return rawList
      .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
      .toList();
}

// ---- 班级群（懒创建；老师群发、学生/家长只读；已读回执复用 IM） ----
class ClassGroupResult {
  final ConversationItem conversation;
  final bool? created;

  ClassGroupResult({required this.conversation, this.created});

  factory ClassGroupResult.fromJson(Map<String, dynamic> j) =>
      ClassGroupResult(
        conversation:
            ConversationItem.fromJson(j['conversation'] as Map<String, dynamic>),
        created: j['created'] as bool?,
      );
}

Future<ClassGroupResult?> getClassGroup(Dio dio, int roomId) async {
  final resp = await getRequest<Map<String, dynamic>>(
      dio, '/zixi/rooms/$roomId/class-group');
  if (!resp.isSuccess || resp.data == null) return null;
  return ClassGroupResult.fromJson(resp.data!);
}

// ---- 双向呼叫（老师↔学生；家长不参与） ----
class CallUserInfo {
  final int userId;
  final String name;
  final String? avatarUrl;

  CallUserInfo({required this.userId, required this.name, this.avatarUrl});

  factory CallUserInfo.fromJson(Map<String, dynamic> j) => CallUserInfo(
        userId: (j['user_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        avatarUrl: j['avatar_url'] as String?,
      );
}

class CallStartResult {
  final int callId;
  final int conversationId;
  final int type; // 1语音 2视频
  final String roomName;
  final String livekitUrl;
  final String livekitToken;
  final CallUserInfo caller;
  final CallUserInfo callee;

  CallStartResult({
    required this.callId,
    required this.conversationId,
    required this.type,
    required this.roomName,
    required this.livekitUrl,
    required this.livekitToken,
    required this.caller,
    required this.callee,
  });

  factory CallStartResult.fromJson(Map<String, dynamic> j) =>
      CallStartResult(
        callId: (j['call_id'] as num?)?.toInt() ?? 0,
        conversationId: (j['conversation_id'] as num?)?.toInt() ?? 0,
        type: (j['type'] as num?)?.toInt() ?? 1,
        roomName: j['room_name'] as String? ?? '',
        livekitUrl: j['livekit_url'] as String? ?? '',
        livekitToken: j['livekit_token'] as String? ?? '',
        caller: CallUserInfo.fromJson(
            (j['caller'] as Map<String, dynamic>?) ?? {}),
        callee: CallUserInfo.fromJson(
            (j['callee'] as Map<String, dynamic>?) ?? {}),
      );
}

/// 返回 (结果, 错误消息)
Future<(CallStartResult?, String?)> initiateCall(
    Dio dio, int calleeId, int type,
    {String context = ''}) async {
  try {
    final resp = await postRequest<CallStartResult>(dio, '/zixi/calls', data: {
      'callee_id': calleeId,
      'type': type,
      'context': context,
    }, fromJsonT: (d) => CallStartResult.fromJson(d as Map<String, dynamic>));
    if (resp.isSuccess && resp.data != null) return (resp.data!, null);
    return (null, resp.message);
  } on DioException catch (e) {
    return (null, _dioErrMsg(e));
  }
}

// ---- 教师库（在线老师自选呼叫/评分） ----
class TeacherCard {
  final int teacherId;
  final String name;
  final String? avatarUrl;
  final String? subject;
  final String? bio;
  final String status; // idle/busy/wrap_up/offline
  final bool dnd; // 勿扰暂不接单
  final double ratingAvg;
  final int ratingCount;
  final int servedCount;

  TeacherCard({
    required this.teacherId,
    required this.name,
    this.avatarUrl,
    this.subject,
    this.bio,
    required this.status,
    required this.dnd,
    required this.ratingAvg,
    required this.ratingCount,
    required this.servedCount,
  });

  factory TeacherCard.fromJson(Map<String, dynamic> j) => TeacherCard(
        teacherId: (j['teacher_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        avatarUrl: j['avatar_url'] as String?,
        subject: j['subject'] as String?,
        bio: j['bio'] as String?,
        status: j['status'] as String? ?? 'offline',
        dnd: j['dnd'] == true,
        ratingAvg: (j['rating_avg'] as num?)?.toDouble() ?? 0,
        ratingCount: (j['rating_count'] as num?)?.toInt() ?? 0,
        servedCount: (j['served_count'] as num?)?.toInt() ?? 0,
      );
}

Future<List<TeacherCard>> getOnlineTeachers(Dio dio) async {
  final resp = await getRequest<Map<String, dynamic>>(dio, '/zixi/teachers/online');
  if (!resp.isSuccess || resp.data == null) return [];
  return ((resp.data!['items'] as List?) ?? [])
      .map((e) => TeacherCard.fromJson(e as Map<String, dynamic>))
      .toList();
}

/// 通话结束学生评分（1-5，仅接通结束的通话可评，每次一条）
Future<String?> rateCall(Dio dio, int callId, int rating) async {
  try {
    final resp =
        await postRequest<dynamic>(dio, '/zixi/calls/$callId/rating', data: {'rating': rating});
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (e) {
    return _dioErrMsg(e);
  }
}

// ---- 学习统计 ----
class StudySummary {
  final int sessionCount;
  final int totalSec;
  final int openCount;

  StudySummary({required this.sessionCount, required this.totalSec, required this.openCount});

  factory StudySummary.fromJson(Map<String, dynamic> j) => StudySummary(
        sessionCount: (j['session_count'] as num?)?.toInt() ?? 0,
        totalSec: (j['total_sec'] as num?)?.toInt() ?? 0,
        openCount: (j['open_count'] as num?)?.toInt() ?? 0,
      );
}

class FocusTypeStat {
  final String type;
  final int count;
  final int totalSec;

  FocusTypeStat({required this.type, required this.count, required this.totalSec});

  factory FocusTypeStat.fromJson(Map<String, dynamic> j) => FocusTypeStat(
        type: j['type'] as String? ?? '',
        count: (j['count'] as num?)?.toInt() ?? 0,
        totalSec: (j['total_sec'] as num?)?.toInt() ?? 0,
      );
}

class QASummary {
  final int callCount;
  final int totalSec;

  QASummary({required this.callCount, required this.totalSec});

  factory QASummary.fromJson(Map<String, dynamic> j) => QASummary(
        callCount: (j['call_count'] as num?)?.toInt() ?? 0,
        totalSec: (j['total_sec'] as num?)?.toInt() ?? 0,
      );
}

class QACallItem {
  final int id;
  final String peerName; // 对方名称（学生视角=老师名）
  final int type; // 1语音 2视频
  final String startedAt; // 接通时间
  final String? endedAt;
  final int durationSec;
  final String createdAt; // 发起时间

  QACallItem({
    required this.id,
    required this.peerName,
    required this.type,
    required this.startedAt,
    this.endedAt,
    required this.durationSec,
    required this.createdAt,
  });

  factory QACallItem.fromJson(Map<String, dynamic> j) => QACallItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        peerName: j['peer_name'] as String? ?? '',
        type: (j['type'] as num?)?.toInt() ?? 1,
        startedAt: j['started_at'] as String? ?? '',
        endedAt: j['ended_at'] as String?,
        durationSec: (j['duration_sec'] as num?)?.toInt() ?? 0,
        createdAt: j['created_at'] as String? ?? '',
      );
}

class SessionItem {
  final int id;
  final int roomId;
  final String room;
  final String joinedAt;
  final String? leftAt;
  final int durationSec;

  SessionItem({
    required this.id,
    required this.roomId,
    required this.room,
    required this.joinedAt,
    this.leftAt,
    required this.durationSec,
  });

  factory SessionItem.fromJson(Map<String, dynamic> j) => SessionItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        roomId: (j['room_id'] as num?)?.toInt() ?? 0,
        room: j['room'] as String? ?? '',
        joinedAt: j['joined_at'] as String? ?? '',
        leftAt: j['left_at'] as String?,
        durationSec: (j['duration_sec'] as num?)?.toInt() ?? 0,
      );
}

class StudentStatsResult {
  final int studentId;
  final String studentName;
  final String from;
  final String to;
  final StudySummary study;
  final List<FocusTypeStat> focus;
  final QASummary qa;
  final List<QACallItem> recentQa;
  final List<SessionItem> recentSessions;

  StudentStatsResult({
    required this.studentId,
    required this.studentName,
    required this.from,
    required this.to,
    required this.study,
    required this.focus,
    required this.qa,
    required this.recentQa,
    required this.recentSessions,
  });

  factory StudentStatsResult.fromJson(Map<String, dynamic> j) =>
      StudentStatsResult(
        studentId: (j['student_id'] as num?)?.toInt() ?? 0,
        studentName: j['student_name'] as String? ?? '',
        from: j['from'] as String? ?? '',
        to: j['to'] as String? ?? '',
        study: StudySummary.fromJson((j['study'] as Map<String, dynamic>?) ?? {}),
        focus: (j['focus'] as List? ?? [])
            .map((e) => FocusTypeStat.fromJson(e as Map<String, dynamic>))
            .toList(),
        qa: QASummary.fromJson((j['qa'] as Map<String, dynamic>?) ?? {}),
        recentQa: (j['recent_qa'] as List? ?? [])
            .map((e) => QACallItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        recentSessions: (j['recent_sessions'] as List? ?? [])
            .map((e) => SessionItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// 返回 (结果, 错误消息)
Future<(StudentStatsResult?, String?)> getStudentStats(
    Dio dio, int studentId, String from, String to) async {
  try {
    final resp = await getRequest<StudentStatsResult>(
        dio, '/zixi/stats/student/$studentId',
        query: {'from': from, 'to': to},
        fromJsonT: (d) => StudentStatsResult.fromJson(d as Map<String, dynamic>));
    if (resp.isSuccess && resp.data != null) return (resp.data!, null);
    return (null, resp.message);
  } on DioException catch (e) {
    return (null, _dioErrMsg(e));
  }
}

// ---- 家庭 ----
class FamilyResult {
  final int id;
  final String name;
  final String contactPhone;
  final int status;
  final int memberCount;
  final int studentCount;
  final String parentName;
  final String parentUsername;
  final String createdAt;

  FamilyResult({
    required this.id,
    required this.name,
    required this.contactPhone,
    required this.status,
    required this.memberCount,
    required this.studentCount,
    required this.parentName,
    required this.parentUsername,
    required this.createdAt,
  });

  factory FamilyResult.fromJson(Map<String, dynamic> j) => FamilyResult(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        contactPhone: j['contact_phone'] as String? ?? '',
        status: (j['status'] as num?)?.toInt() ?? 0,
        memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
        studentCount: (j['student_count'] as num?)?.toInt() ?? 0,
        parentName: j['parent_name'] as String? ?? '',
        parentUsername: j['parent_username'] as String? ?? '',
        createdAt: j['created_at'] as String? ?? '',
      );
}

class FamilyMemberItem {
  final int id;
  final String username;
  final String name;
  final String phone;
  final String userType; // student/parent
  final String accountStatus; // active/pending_approval/disabled
  final int mustChangePassword;
  final String createdAt;
  final String? lastLoginAt;

  FamilyMemberItem({
    required this.id,
    required this.username,
    required this.name,
    required this.phone,
    required this.userType,
    required this.accountStatus,
    required this.mustChangePassword,
    required this.createdAt,
    this.lastLoginAt,
  });

  factory FamilyMemberItem.fromJson(Map<String, dynamic> j) =>
      FamilyMemberItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        username: j['username'] as String? ?? '',
        name: j['name'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        userType: j['user_type'] as String? ?? '',
        accountStatus: j['account_status'] as String? ?? '',
        mustChangePassword: (j['must_change_password'] as num?)?.toInt() ?? 0,
        createdAt: j['created_at'] as String? ?? '',
        lastLoginAt: j['last_login_at'] as String?,
      );
}

class FamilyDetail {
  final FamilyResult family;
  final List<FamilyMemberItem> members;

  FamilyDetail({required this.family, required this.members});

  factory FamilyDetail.fromJson(Map<String, dynamic> j) => FamilyDetail(
        family:
            FamilyResult.fromJson((j['family'] as Map<String, dynamic>?) ?? {}),
        members: (j['members'] as List? ?? [])
            .map((e) => FamilyMemberItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

Future<FamilyDetail?> getMyFamily(Dio dio) async {
  final resp = await getRequest<FamilyDetail>(dio, '/families/mine',
      fromJsonT: (d) => FamilyDetail.fromJson(d as Map<String, dynamic>));
  if (!resp.isSuccess || resp.data == null) return null;
  return resp.data;
}

class FamilyCredentials {
  final int familyId;
  final String familyName;
  final String username;
  final String password;
  final String name;
  final String userType;
  final String? accountStatus;

  FamilyCredentials({
    required this.familyId,
    required this.familyName,
    required this.username,
    required this.password,
    required this.name,
    required this.userType,
    this.accountStatus,
  });

  factory FamilyCredentials.fromJson(Map<String, dynamic> j) =>
      FamilyCredentials(
        familyId: (j['family_id'] as num?)?.toInt() ?? 0,
        familyName: j['family_name'] as String? ?? '',
        username: j['username'] as String? ?? '',
        password: j['password'] as String? ?? '',
        name: j['name'] as String? ?? '',
        userType: j['user_type'] as String? ?? '',
        accountStatus: j['account_status'] as String?,
      );
}

/// 返回 (凭据, 错误消息)
Future<(FamilyCredentials?, String?)> createFamilyMember(Dio dio,
    {required String userType, required String name, String? phone}) async {
  try {
    final resp = await postRequest<FamilyCredentials>(
        dio, '/families/mine/members',
        data: {'user_type': userType, 'name': name, 'phone': ?phone},
        fromJsonT: (d) => FamilyCredentials.fromJson(d as Map<String, dynamic>));
    if (resp.isSuccess && resp.data != null) return (resp.data!, null);
    return (null, resp.message);
  } on DioException catch (e) {
    return (null, _dioErrMsg(e));
  }
}

// ---- 站内通知中心 ----
class NotificationItem {
  final int id;
  final String type; // schedule_changed/approval/missed_call/child_room/course_soon
  final String title;
  final String content;
  final bool isRead;
  final int createdAt; // 毫秒时间戳

  NotificationItem({
    required this.id,
    required this.type,
    required this.title,
    required this.content,
    required this.isRead,
    required this.createdAt,
  });

  factory NotificationItem.fromJson(Map<String, dynamic> j) =>
      NotificationItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        type: j['type'] as String? ?? '',
        title: j['title'] as String? ?? '',
        content: j['content'] as String? ?? '',
        isRead: j['is_read'] == true,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      );
}

class NotificationPage {
  final List<NotificationItem> list;
  final int total;

  NotificationPage({required this.list, required this.total});

  factory NotificationPage.fromJson(Map<String, dynamic> j) =>
      NotificationPage(
        list: (j['list'] as List? ?? [])
            .map((e) => NotificationItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        total: (j['total'] as num?)?.toInt() ?? 0,
      );
}

Future<NotificationPage?> getNotifications(Dio dio,
    {int page = 1, int pageSize = 20, int? unread}) async {
  final resp = await getRequest<NotificationPage>(dio, '/zixi/notifications',
      query: {
        'page': page,
        'page_size': pageSize,
        'unread': ?unread,
      },
      fromJsonT: (d) => NotificationPage.fromJson(d as Map<String, dynamic>));
  if (!resp.isSuccess || resp.data == null) return null;
  return resp.data;
}

Future<int> getUnreadCount(Dio dio) async {
  final resp = await getRequest<Map<String, dynamic>>(
      dio, '/zixi/notifications/unread-count');
  if (!resp.isSuccess || resp.data == null) return 0;
  return (resp.data!['count'] as num?)?.toInt() ?? 0;
}

/// ids 空 = 全部已读
Future<String?> markNotificationsRead(Dio dio, List<int> ids) async {
  try {
    final resp = await postRequest<dynamic>(dio, '/zixi/notifications/read',
        data: {'ids': ids});
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (e) {
    return _dioErrMsg(e);
  }
}

// ---- 教师库排队留言 ----
class QueueMessageItem {
  final int id;
  final int studentId;
  final String student;
  final String content;
  final String status; // pending/done
  final int createdAt;
  final String? doneAt;

  QueueMessageItem({
    required this.id,
    required this.studentId,
    required this.student,
    required this.content,
    required this.status,
    required this.createdAt,
    this.doneAt,
  });

  factory QueueMessageItem.fromJson(Map<String, dynamic> j) =>
      QueueMessageItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        studentId: (j['student_id'] as num?)?.toInt() ?? 0,
        student: j['student'] as String? ?? '',
        content: j['content'] as String? ?? '',
        status: j['status'] as String? ?? 'pending',
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
        doneAt: j['done_at'] as String?,
      );
}

Future<String?> createQueueMessage(Dio dio, int teacherId, String content) async {
  try {
    final resp = await postRequest<dynamic>(dio, '/zixi/queue-messages',
        data: {'teacher_id': teacherId, 'content': content});
    return resp.isSuccess ? null : resp.message;
  } on DioException catch (e) {
    return _dioErrMsg(e);
  }
}

// ---- 自习成就 ----
class AchievementItem {
  final String kind; // streak/hours
  final int value;
  final int createdAt;

  AchievementItem({required this.kind, required this.value, required this.createdAt});

  factory AchievementItem.fromJson(Map<String, dynamic> j) => AchievementItem(
        kind: j['kind'] as String? ?? '',
        value: (j['value'] as num?)?.toInt() ?? 0,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      );
}

class AchievementSummary {
  final int streakDays;
  final int totalHours;
  final List<AchievementItem> items;

  AchievementSummary({
    required this.streakDays,
    required this.totalHours,
    required this.items,
  });

  factory AchievementSummary.fromJson(Map<String, dynamic> j) =>
      AchievementSummary(
        streakDays: (j['streak_days'] as num?)?.toInt() ?? 0,
        totalHours: (j['total_hours'] as num?)?.toInt() ?? 0,
        items: (j['items'] as List? ?? [])
            .map((e) => AchievementItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

Future<AchievementSummary?> getAchievements(Dio dio, {int? studentId}) async {
  final resp = await getRequest<AchievementSummary>(dio, '/zixi/achievements',
      query: {'student_id': ?studentId},
      fromJsonT: (d) => AchievementSummary.fromJson(d as Map<String, dynamic>));
  if (!resp.isSuccess || resp.data == null) return null;
  return resp.data;
}

// ---- 学习周报 ----
class WeeklyReportItem {
  final int id;
  final String weekStart;
  final String weekEnd;
  final String summary;
  final String stats; // JSON: session_count/total_sec/adverse_count/call_count
  final int createdAt;

  WeeklyReportItem({
    required this.id,
    required this.weekStart,
    required this.weekEnd,
    required this.summary,
    required this.stats,
    required this.createdAt,
  });

  factory WeeklyReportItem.fromJson(Map<String, dynamic> j) =>
      WeeklyReportItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        weekStart: j['week_start'] as String? ?? '',
        weekEnd: j['week_end'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        stats: j['stats'] as String? ?? '',
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      );
}

Future<List<WeeklyReportItem>> getWeeklyReports(Dio dio,
    {int? studentId, int page = 1, int pageSize = 10}) async {
  final resp = await getRequest<Map<String, dynamic>>(dio, '/zixi/weekly-reports',
      query: {
        'student_id': ?studentId,
        'page': page,
        'page_size': pageSize,
      });
  if (!resp.isSuccess || resp.data == null) return [];
  return ((resp.data!['list'] as List?) ?? [])
      .map((e) => WeeklyReportItem.fromJson(e as Map<String, dynamic>))
      .toList();
}

/// DioException → 用户可读错误消息
String _dioErrMsg(DioException e) {
  final data = e.response?.data;
  if (data is Map && data['message'] is String) return data['message'] as String;
  return '网络错误，请稍后重试';
}
