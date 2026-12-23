import 'dart:convert';

import '../../../core/i18n/i18n_core.dart';

/// 会话模型 — 对齐后端 conversations 表
class ConversationModel {
  final int id;
  final int type; // 1单聊 2群聊 3会议群聊
  final String name;
  final String avatarUrl;
  final int ownerId;
  final int muteAll; // 1是 0否
  final int memberCount;
  final int meetingId;
  final LastMessage? lastMsg;
  final int unreadCount;
  final int lastReadMsgId;
  final bool hasAt; // 未读消息里有 @我（后端 has_at / at_unread 字段）

  ConversationModel({
    required this.id,
    required this.type,
    required this.name,
    this.avatarUrl = '',
    this.ownerId = 0,
    this.muteAll = 0,
    this.memberCount = 0,
    this.meetingId = 0,
    this.lastMsg,
    this.unreadCount = 0,
    this.lastReadMsgId = 0,
    this.hasAt = false,
  });

  factory ConversationModel.fromJson(Map<String, dynamic> json) {
    return ConversationModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      type: (json['type'] as num?)?.toInt() ?? 1,
      name: json['name'] as String? ?? '',
      avatarUrl: json['avatar_url'] as String? ?? '',
      ownerId: (json['owner_id'] as num?)?.toInt() ?? 0,
      muteAll: (json['mute_all'] as num?)?.toInt() ?? 0,
      memberCount: (json['member_count'] as num?)?.toInt() ?? 0,
      meetingId: (json['meeting_id'] as num?)?.toInt() ?? 0,
      lastMsg: json['last_msg'] != null
          ? LastMessage.fromJson(json['last_msg'] as Map<String, dynamic>)
          : null,
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      lastReadMsgId: (json['last_read_msg_id'] as num?)?.toInt() ?? 0,
      hasAt: json['has_at'] == true || json['at_unread'] == true,
    );
  }

  bool get isGroup {
    // 防御性判断：type=2/3 或 memberCount>2（排除单聊和会议 chat room）
    // 会议 chat room 走 type=3 (isMeeting)，单独判断
    if (type == 2) return true;
    if (type == 3 && !isMeeting) return true;
    // 兜底：如果后端 type 字段缺失/错值，用 memberCount 判断
    if (type == 0 && memberCount > 2) return true;
    return false;
  }

  bool get isMeeting => type == 3 && meetingId != 0;
  bool get isGroupChat => isGroup && !isMeeting;

  /// 显示名称兜底：群聊未命名时显示"群聊(成员数)成员"
  /// 兜底文本前端生成，后端可能不返回成员名单
  String get displayName {
    if (name.trim().isNotEmpty) return name;
    if (isGroup) return '群聊（$memberCount 成员）';
    return '未命名会话';
  }

  ConversationModel copyWith({
    int? unreadCount,
    int? lastReadMsgId,
    LastMessage? lastMsg,
    int? muteAll,
    String? name,
    String? avatarUrl,
    int? memberCount,
    bool? hasAt,
  }) {
    return ConversationModel(
      id: id,
      type: type,
      name: name ?? this.name,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      ownerId: ownerId,
      muteAll: muteAll ?? this.muteAll,
      memberCount: memberCount ?? this.memberCount,
      meetingId: meetingId,
      lastMsg: lastMsg ?? this.lastMsg,
      unreadCount: unreadCount ?? this.unreadCount,
      lastReadMsgId: lastReadMsgId ?? this.lastReadMsgId,
      hasAt: hasAt ?? this.hasAt,
    );
  }
}

/// 最后消息摘要
class LastMessage {
  final String content;
  final String senderName;
  final DateTime? createdAt;
  final int type; // 1文本 2图片 3文件 4系统 5视频 6会议录像 7通话记录
  final String fileName; // 文件/会议录像名（type 3/6）
  final bool revoked; // 是否已撤回

  LastMessage({
    required this.content,
    this.senderName = '',
    this.createdAt,
    this.type = 1,
    this.fileName = '',
    this.revoked = false,
  });

  factory LastMessage.fromJson(Map<String, dynamic> json) {
    return LastMessage(
      content: json['content'] as String? ?? '',
      senderName: json['sender_name'] as String? ?? '',
      type: (json['type'] as num?)?.toInt() ?? 1,
      fileName: json['file_name'] as String? ?? '',
      revoked: json['revoked'] == true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
    );
  }

  LastMessage copyWith({bool? revoked}) => LastMessage(
        content: content,
        senderName: senderName,
        createdAt: createdAt,
        type: type,
        fileName: fileName,
        revoked: revoked ?? this.revoked,
      );

  /// 显示文本（非文本类消息由原始 content 统一转换为占位文本）
  /// content 始终为原始值（REST 会话列表与 WS message.new 一致），
  /// 按当前语言本地生成，切换语言后即时生效
  String get displayText {
    if (revoked) return tr('im.revokedPlaceholder');
    switch (type) {
      case 2:
        return tr('im.typeImage');
      case 3:
        return fileName.isNotEmpty
            ? tr('im.typeFileWithName', [fileName])
            : tr('im.typeFile');
      case 5:
        return tr('im.typeVideo');
      case 6:
        // content 格式：'会议标题\n会议时间'，预览只取标题行
        final title = content.split('\n').first;
        return tr('im.typeRecording',
            [title.isNotEmpty ? title : fileName]);
      case 7:
        // 通话记录 content 为 JSON，本地解析状态/时长生成摘要
        return tr('im.typeCall', [callSummary]);
      case 8:
        // 会议邀请消息：content 为 JSON，预览显示"[会议邀请] 会议标题"
        return tr('im.typeMeetingInvite', [inviteTitle]);
      default:
        return content;
    }
  }

  /// 会议邀请标题（从 content JSON 解析 title，失败回退"会议邀请"）
  String get inviteTitle {
    try {
      final json = jsonDecode(content) as Map<String, dynamic>;
      final t = json['title'] as String? ?? '';
      return t.isNotEmpty ? t : tr('im.meetingInvite');
    } catch (_) {
      return tr('im.meetingInvite');
    }
  }

  /// 通话记录摘要（"视频通话 · 未接听"式，本地多语言）
  /// - content 为 JSON（call_id/type/status/duration）：解析状态与时长
  /// - 解析失败：回退"通话记录"占位
  String get callSummary {
    final trimmed = content.trim();
    if (!trimmed.startsWith('{')) return tr('im.callRecord');
    try {
      final json = jsonDecode(trimmed) as Map<String, dynamic>;
      final type = (json['type'] as num?)?.toInt() ?? 1;
      final status = (json['status'] as num?)?.toInt() ?? 3;
      final duration = (json['duration'] as num?)?.toInt() ?? 0;
      final label = type == 2 ? tr('im.videoCall') : tr('im.audioCall');
      switch (status) {
        case 4:
          return tr('im.callRejected', [label]);
        case 5:
          return tr('im.callMissed', [label]);
        case 6:
          return tr('im.callCanceled', [label]);
        case 7:
          return tr('im.callBusy', [label]);
        default:
          if (duration > 0) {
            final m = duration ~/ 60;
            final s = duration % 60;
            return tr('im.callDuration', [
              label,
              '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
            ]);
          }
          return tr('im.callEnded', [label]);
      }
    } catch (_) {
      return tr('im.callRecord');
    }
  }
}
