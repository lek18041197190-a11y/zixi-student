import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../../shared/utils/zx_date.dart';
import '../../auth/providers/auth_provider.dart';

/// 课表页（首页 tab 直嵌）：本周视图（周一~周日分组）+ 周切换 + 请假/请假记录。
/// WS 'notify.schedule_changed' 到达后自动刷新（对应 H5 useScheduleWs）；
/// 家长身份时顶部提供学生切换下拉（数据取 FamilyDetail.members 的学生）
class SchedulePage extends ConsumerStatefulWidget {
  const SchedulePage({super.key});

  @override
  ConsumerState<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends ConsumerState<SchedulePage> {
  int _weekOffset = 0; // 0=本周 -1=上周 1=下周
  List<ScheduleDay> _days = const [];
  bool _loading = false;
  String? _error;

  /// 家长身份：孩子（学生）列表
  List<FamilyMemberItem> _students = const [];
  int? _studentId;

  WsClient? _ws;

  @override
  void initState() {
    super.initState();
    _ws = ref.read(wsClientProvider);
    _ws!.on('notify.schedule_changed', _onScheduleChanged);
    _initLoad();
  }

  @override
  void dispose() {
    _ws?.off('notify.schedule_changed', _onScheduleChanged);
    super.dispose();
  }

  void _onScheduleChanged(Map<String, dynamic> _) => _reload();

  DateTime get _monday =>
      ZxDate.mondayOf(DateTime.now()).add(Duration(days: 7 * _weekOffset));

  /// 数据查询学生 id：家长=选中的孩子，学生=本人
  int? get _effectiveStudentId => _studentId ?? ref.read(authProvider).user?.id;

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
        // 家庭信息拉取失败：按本人课表兜底
      }
    }
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final days = await getSchedule(
        ref.read(dioProvider),
        from: ZxDate.ymd(_monday),
        to: ZxDate.ymd(_monday.add(const Duration(days: 6))),
        studentId: _effectiveStudentId,
      );
      if (!mounted) return;
      setState(() {
        _days = days;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '课表加载失败，请重试';
      });
    }
  }

  void _shiftWeek(int delta) {
    setState(() => _weekOffset += delta);
    _reload();
  }

  void _backToThisWeek() {
    if (_weekOffset == 0) return;
    setState(() => _weekOffset = 0);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('课表'),
        actions: [
          TextButton.icon(
            onPressed: _openLeaveForm,
            icon: const Icon(Icons.edit_calendar_outlined, size: 18),
            label: const Text('请假'),
          ),
          TextButton.icon(
            onPressed: _openLeaveRecords,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('记录'),
          ),
        ],
      ),
      body: Column(
        children: [
          _weekBar(),
          if (_students.length > 1) _studentBar(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  /// 周切换栏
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
                        child: const Text(
                          '回到本周',
                          style: TextStyle(
                              fontSize: 11, color: AppTheme.brand),
                        ),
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

  /// 家长学生切换栏（多孩时展示）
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
                _reload();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _days.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppTheme.text3)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: const Text('重试')),
          ],
        ),
      );
    }
    final total = _days.fold<int>(0, (n, d) => n + d.items.length);
    if (total == 0) {
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 120),
            Center(
              child: Text('本周暂无课程',
                  style: TextStyle(color: AppTheme.text3, fontSize: 14)),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        itemCount: _days.length,
        itemBuilder: (context, i) {
          final day = _days[i];
          if (day.items.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                child: Text(
                  '${ZxDate.weekdayNames[day.weekday - 1]}  ${ZxDate.md(day.date)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.text2,
                  ),
                ),
              ),
              for (final item in day.items) _CourseCard(item: item),
            ],
          );
        },
      ),
    );
  }

  /// 请假表单（提交后刷新课表与记录）
  Future<void> _openLeaveForm() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LeaveFormSheet(
        dio: ref.read(dioProvider),
        studentId: _effectiveStudentId ?? 0,
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _openLeaveRecords() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LeaveRecordsSheet(
        dio: ref.read(dioProvider),
        studentId: _effectiveStudentId,
      ),
    );
  }
}

/// 课程条目卡片（进行中/待上高亮）
class _CourseCard extends StatelessWidget {
  final ScheduleItem item;
  const _CourseCard({required this.item});

  static const Map<String, (String, Color)> _statusMap = {
    'present': ('已上', AppTheme.success),
    'absent': ('缺勤', AppTheme.danger),
    'leave': ('请假', AppTheme.warning),
    'ongoing': ('进行中', AppTheme.brand),
    'upcoming': ('待上', AppTheme.brand),
  };

  @override
  Widget build(BuildContext context) {
    final highlight = item.status == 'ongoing' || item.status == 'upcoming';
    final st = _statusMap[item.status] ?? ('—', AppTheme.text3);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: highlight ? AppTheme.brandLight : AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radius),
        border: Border.all(color: highlight ? AppTheme.brand : AppTheme.border),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.startHm,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: highlight ? AppTheme.brand : AppTheme.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(item.endHm,
                  style: const TextStyle(fontSize: 12, color: AppTheme.text3)),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.courseName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: st.$2.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        st.$1,
                        style: TextStyle(fontSize: 11, color: st.$2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${item.teacherName} · ${item.roomName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppTheme.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 请假表单弹层：课程选自指定日期的课表条目，date/reason 必填
class _LeaveFormSheet extends StatefulWidget {
  final Dio dio;
  final int studentId;
  const _LeaveFormSheet({required this.dio, required this.studentId});

  @override
  State<_LeaveFormSheet> createState() => _LeaveFormSheetState();
}

class _LeaveFormSheetState extends State<_LeaveFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final _reasonCtrl = TextEditingController();
  DateTime _date = DateTime.now();
  List<ScheduleItem> _items = const [];
  ScheduleItem? _course;
  bool _loadingItems = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    setState(() => _loadingItems = true);
    try {
      final days = await getSchedule(
        widget.dio,
        from: ZxDate.ymd(_date),
        to: ZxDate.ymd(_date),
        studentId: widget.studentId,
      );
      final items = <ScheduleItem>[];
      for (final d in days) {
        items.addAll(d.items);
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _course = null;
        _loadingItems = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingItems = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 180)),
    );
    if (picked == null || !mounted) return;
    setState(() => _date = picked);
    _loadItems();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final course = _course;
    if (course == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请选择要请假的课程')));
      return;
    }
    setState(() => _submitting = true);
    final (_, err) = await createLeave(
      widget.dio,
      studentId: widget.studentId,
      courseId: course.courseId,
      date: ZxDate.ymd(_date),
      timeSlotId: course.slotId,
      reason: _reasonCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('请假已提交，等待审核')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('申请请假',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.text)),
              const SizedBox(height: 16),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '请假日期',
                    suffixIcon:
                        Icon(Icons.calendar_today_outlined, size: 18),
                  ),
                  child: Text(ZxDate.ymd(_date)),
                ),
              ),
              const SizedBox(height: 12),
              if (_loadingItems)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (_items.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('该日期暂无课程',
                      style: TextStyle(
                          fontSize: 13, color: AppTheme.text3)),
                )
              else
                DropdownButtonFormField<ScheduleItem>(
                  // 日期切换后重建（initialValue 仅首次生效）
                  key: ValueKey('course-${ZxDate.ymd(_date)}'),
                  initialValue: _course,
                  decoration: const InputDecoration(labelText: '请假课程'),
                  items: [
                    for (final it in _items)
                      DropdownMenuItem(
                        value: it,
                        child: Text(
                          '${it.courseName} ${it.startHm}-${it.endHm}',
                          style: const TextStyle(fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _course = v),
                  validator: (v) => v == null ? '请选择课程' : null,
                ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reasonCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                    labelText: '请假原因', alignLabelWithHint: true),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? '请填写请假原因' : null,
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  child: Text(_submitting ? '提交中…' : '提交申请'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 请假记录弹层：状态 0 待审核 / 1 已批准 / 2 已拒绝
class _LeaveRecordsSheet extends StatefulWidget {
  final Dio dio;
  final int? studentId;
  const _LeaveRecordsSheet({required this.dio, this.studentId});

  @override
  State<_LeaveRecordsSheet> createState() => _LeaveRecordsSheetState();
}

class _LeaveRecordsSheetState extends State<_LeaveRecordsSheet> {
  static const Map<int, (String, Color)> _statusMap = {
    0: ('待审核', AppTheme.warning),
    1: ('已批准', AppTheme.success),
    2: ('已拒绝', AppTheme.danger),
  };

  List<LeaveRecord>? _records;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _records = null;
      _error = null;
    });
    try {
      final list = await getMyLeaves(widget.dio, studentId: widget.studentId);
      if (!mounted) return;
      setState(() => _records = list);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '加载失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7),
      color: AppTheme.surface2,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text('请假记录',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text)),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _list() {
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppTheme.text3)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_records == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_records!.isEmpty) {
      return const Center(
        child: Text('暂无请假记录',
            style: TextStyle(color: AppTheme.text3, fontSize: 14)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _records!.length,
      itemBuilder: (context, i) {
        final r = _records![i];
        final st = _statusMap[r.status] ?? ('未知', AppTheme.text3);
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(AppTheme.radius),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      r.courseName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: st.$2.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(st.$1,
                        style: TextStyle(fontSize: 11, color: st.$2)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${ZxDate.md(r.date)} · ${r.slotDesc}',
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.text2),
              ),
              if (r.reason.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '原因：${r.reason}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.text3),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                '申请于 ${ZxDate.iso(r.createdAt)}'
                '${r.approverName.isEmpty ? '' : ' · 审批人 ${r.approverName}'}',
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.text3),
              ),
            ],
          ),
        );
      },
    );
  }
}
