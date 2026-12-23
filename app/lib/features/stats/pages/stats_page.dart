import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../../shared/utils/zx_date.dart';
import '../../auth/providers/auth_provider.dart';

/// 学习统计页（首页 tab 直嵌）：周区间统计 + 专注异常分布 + 一对一讲解明细
/// + 最近自习 + 成就徽章 + 学习周报；家长身份顶部学生切换
class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});

  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  int _weekOffset = 0; // 0=本周 -1=上周 1=下周
  StudentStatsResult? _stats;
  AchievementSummary? _achv;
  List<WeeklyReportItem> _reports = const [];
  bool _loading = false;
  String? _error;

  /// 家长身份：孩子（学生）列表
  List<FamilyMemberItem> _students = const [];
  int? _studentId;

  @override
  void initState() {
    super.initState();
    _initLoad();
  }

  DateTime get _monday =>
      ZxDate.mondayOf(DateTime.now()).add(Duration(days: 7 * _weekOffset));

  int get _effectiveStudentId =>
      _studentId ?? ref.read(authProvider).user?.id ?? 0;

  Future<void> _initLoad() async {
    final user = ref.read(authProvider).user;
    if (user?.userType == 'parent') {
      try {
        final detail = await getMyFamily(ref.read(dioProvider));
        final students = detail?.members
                .where((m) => m.userType == 'student')
                .toList() ??
            <FamilyMemberItem>[];
        if (!mounted) return;
        setState(() {
          _students = students;
          _studentId = students.isNotEmpty ? students.first.id : null;
        });
      } catch (_) {
        // 家庭信息拉取失败：按本人统计兜底
      }
    }
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final dio = ref.read(dioProvider);
    final from = ZxDate.ymd(_monday);
    final to = ZxDate.ymd(_monday.add(const Duration(days: 6)));
    try {
      final sid = _effectiveStudentId;
      final statsRes = await getStudentStats(dio, sid, from, to);
      final achv = await getAchievements(dio, studentId: sid);
      final reports = await getWeeklyReports(dio, studentId: sid);
      if (!mounted) return;
      setState(() {
        _stats = statsRes.$1;
        _achv = achv;
        _reports = reports;
        _error = statsRes.$2;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '统计加载失败，请重试';
      });
    }
  }

  void _shiftWeek(int delta) {
    setState(() => _weekOffset += delta);
    _loadAll();
  }

  void _backToThisWeek() {
    if (_weekOffset == 0) return;
    setState(() => _weekOffset = 0);
    _loadAll();
  }

  /// 秒 → 「x 小时 y 分」
  static String _fmtDur(int sec) {
    if (sec <= 0) return '0 分钟';
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    return h > 0 ? '$h 小时 $m 分' : '$m 分钟';
  }

  /// 专注异常类型中文映射
  static String _focusName(String type) {
    switch (type) {
      case 'hidden':
        return '切后台';
      case 'blur':
        return '切屏离开';
      case 'no_response':
        return '无响应';
      case 'focus':
        return '专注';
      case 'visible':
        return '在线';
      default:
        return type.isEmpty ? '未知' : type;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('学习统计')),
      body: Column(
        children: [
          _weekBar(),
          if (_students.length > 1) _studentBar(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _weekBar() {
    final start = ZxDate.md(ZxDate.ymd(_monday));
    final end = ZxDate.md(ZxDate.ymd(_monday.add(const Duration(days: 6))));
    return Container(
      color: AppTheme.surface,
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: () => _shiftWeek(-1),
            icon: const Icon(Icons.chevron_left),
            tooltip: '上一周',
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$start - $end',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.text,
                  ),
                ),
                if (_weekOffset != 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: GestureDetector(
                      onTap: _backToThisWeek,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.brandLight,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text('回到本周',
                            style: TextStyle(
                                fontSize: 11, color: AppTheme.brand)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _shiftWeek(1),
            icon: const Icon(Icons.chevron_right),
            tooltip: '下一周',
          ),
        ],
      ),
    );
  }

  Widget _studentBar() {
    return Container(
      color: AppTheme.surface,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Row(
        children: [
          const Icon(Icons.school_outlined, size: 18, color: AppTheme.text3),
          const SizedBox(width: 8),
          const Text('查看孩子：',
              style: TextStyle(fontSize: 13, color: AppTheme.text2)),
          Expanded(
            child: DropdownButton<int>(
              value: _studentId,
              isExpanded: true,
              isDense: true,
              underline: const SizedBox.shrink(),
              items: [
                for (final s in _students)
                  DropdownMenuItem(
                    value: s.id,
                    child: Text(s.name,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.text)),
                  ),
              ],
              onChanged: (v) {
                if (v == null || v == _studentId) return;
                setState(() => _studentId = v);
                _loadAll();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _stats == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppTheme.text3)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _loadAll, child: const Text('重试')),
          ],
        ),
      );
    }
    final s = _stats;
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          _studyCard(s),
          _qaCard(s),
          _focusCard(s),
          _sessionsCard(s),
          if (_achv != null) _achvCard(),
          if (_reports.isNotEmpty) _reportsCard(),
        ],
      ),
    );
  }

  // ---- 卡片骨架 ----

  Widget _card({required String title, required List<Widget> children}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.text)),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _metric(String value, String label, {Color color = AppTheme.text}) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(label,
              style: const TextStyle(fontSize: 12, color: AppTheme.text3)),
        ],
      ),
    );
  }

  // ---- 自习概览 ----

  Widget _studyCard(StudentStatsResult? s) {
    final study = s?.study;
    return _card(title: '自习概览', children: [
      Row(
        children: [
          _metric('${study?.sessionCount ?? 0}', '自习次数'),
          _metric(_fmtDur(study?.totalSec ?? 0), '自习时长'),
          _metric('${study?.openCount ?? 0}', '进行中', color: AppTheme.brand),
        ],
      ),
    ]);
  }

  // ---- 一对一讲解 ----

  Widget _qaCard(StudentStatsResult? s) {
    final qa = s?.qa;
    final list = s?.recentQa ?? const <QACallItem>[];
    return _card(title: '一对一讲解', children: [
      Row(
        children: [
          _metric('${qa?.callCount ?? 0}', '讲解次数'),
          _metric(_fmtDur(qa?.totalSec ?? 0), '讲解时长'),
        ],
      ),
      if (list.isEmpty) ...[
        const SizedBox(height: 10),
        const Text('本周暂无讲解记录',
            style: TextStyle(fontSize: 12, color: AppTheme.text3)),
      ] else ...[
        const SizedBox(height: 6),
        for (final c in list) _qaTile(c),
      ],
    ]);
  }

  Widget _qaTile(QACallItem c) {
    final isVideo = c.type == 2;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            isVideo ? Icons.videocam_outlined : Icons.call_outlined,
            size: 18,
            color: AppTheme.brand,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${c.peerName} · ${isVideo ? '视频' : '语音'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppTheme.text),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(ZxDate.iso(c.startedAt),
                  style: const TextStyle(fontSize: 11, color: AppTheme.text3)),
              const SizedBox(height: 2),
              Text(_fmtDur(c.durationSec),
                  style:
                      const TextStyle(fontSize: 12, color: AppTheme.text2)),
            ],
          ),
        ],
      ),
    );
  }

  // ---- 专注异常分布 ----

  Widget _focusCard(StudentStatsResult? s) {
    final list = s?.focus ?? const <FocusTypeStat>[];
    return _card(title: '专注异常分布', children: [
      if (list.isEmpty)
        const Text('本周无专注异常',
            style: TextStyle(fontSize: 12, color: AppTheme.text3))
      else
        for (final f in list) _focusRow(f),
    ]);
  }

  Widget _focusRow(FocusTypeStat f) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(_focusName(f.type),
              style: const TextStyle(fontSize: 13, color: AppTheme.text)),
          const Spacer(),
          Text('${f.count} 次',
              style: const TextStyle(fontSize: 12, color: AppTheme.text2)),
          const SizedBox(width: 12),
          Text(_fmtDur(f.totalSec),
              style: const TextStyle(fontSize: 12, color: AppTheme.text3)),
        ],
      ),
    );
  }

  // ---- 最近自习 ----

  Widget _sessionsCard(StudentStatsResult? s) {
    final list = s?.recentSessions ?? const <SessionItem>[];
    return _card(title: '最近自习', children: [
      if (list.isEmpty)
        const Text('本周暂无自习记录',
            style: TextStyle(fontSize: 12, color: AppTheme.text3))
      else
        for (final it in list) _sessionTile(it),
    ]);
  }

  Widget _sessionTile(SessionItem it) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.meeting_room_outlined,
              size: 18, color: AppTheme.brand),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              it.room,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppTheme.text),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(ZxDate.iso(it.joinedAt),
                  style: const TextStyle(fontSize: 11, color: AppTheme.text3)),
              const SizedBox(height: 2),
              Text(_fmtDur(it.durationSec),
                  style:
                      const TextStyle(fontSize: 12, color: AppTheme.text2)),
            ],
          ),
        ],
      ),
    );
  }

  // ---- 自习成就 ----

  Widget _achvCard() {
    final a = _achv!;
    final badges = <Widget>[
      for (final it in a.items)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppTheme.brandLight,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            it.kind == 'streak'
                ? '连续打卡 ${it.value} 天'
                : it.kind == 'hours'
                    ? '累计自习 ${it.value} 小时'
                    : '${it.kind} ${it.value}',
            style: const TextStyle(fontSize: 12, color: AppTheme.brand),
          ),
        ),
    ];
    return _card(title: '自习成就', children: [
      Row(
        children: [
          _metric('${a.streakDays}', '连续打卡（天）', color: AppTheme.brand),
          _metric('${a.totalHours}', '累计自习（小时）', color: AppTheme.brand),
        ],
      ),
      if (badges.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: badges),
      ],
    ]);
  }

  // ---- 学习周报 ----

  Widget _reportsCard() {
    return _card(
      title: '学习周报',
      children: [
        for (final r in _reports)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.surface2,
              borderRadius: BorderRadius.circular(AppTheme.radius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${ZxDate.md(r.weekStart)} ~ ${ZxDate.md(r.weekEnd)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.text,
                  ),
                ),
                if (r.summary.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    r.summary,
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.text2, height: 1.4),
                  ),
                ],
                if (_statsLine(r.stats).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _statsLine(r.stats),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.text3),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  /// 周报 stats JSON → 展示行（自习/时长/异常/讲解）
  String _statsLine(String raw) {
    Map<String, dynamic>? m;
    try {
      final v = jsonDecode(raw);
      if (v is Map<String, dynamic>) m = v;
    } catch (_) {
      return '';
    }
    if (m == null) return '';
    final sess = (m['session_count'] as num?)?.toInt() ?? 0;
    final sec = (m['total_sec'] as num?)?.toInt() ?? 0;
    final adverse = (m['adverse_count'] as num?)?.toInt() ?? 0;
    final calls = (m['call_count'] as num?)?.toInt() ?? 0;
    return '自习 $sess 次 · ${_fmtDur(sec)} · 异常 $adverse 次 · 讲解 $calls 次';
  }
}
