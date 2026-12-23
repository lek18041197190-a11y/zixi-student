/// 手写日期格式化工具（不引入 intl 等新依赖）
class ZxDate {
  ZxDate._();

  static const List<String> weekdayNames = [
    '周一', '周二', '周三', '周四', '周五', '周六', '周日',
  ];

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  /// yyyy-MM-dd
  static String ymd(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

  /// HH:mm
  static String hm(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

  /// yyyy-MM-dd HH:mm
  static String ymdhm(DateTime d) => '${ymd(d)} ${hm(d)}';

  /// 毫秒时间戳 → yyyy-MM-dd HH:mm（非法值返回 '-'）
  static String ts(int ms) {
    if (ms <= 0) return '-';
    return ymdhm(DateTime.fromMillisecondsSinceEpoch(ms));
  }

  /// ISO/RFC3339 字符串 → yyyy-MM-dd HH:mm（解析失败原样返回，空返回 '-'）
  static String iso(String s) {
    if (s.isEmpty) return '-';
    final d = DateTime.tryParse(s);
    return d != null ? ymdhm(d) : s;
  }

  /// yyyy-MM-dd 或 ISO 字符串 → 「M月d日」（解析失败原样返回）
  static String md(String dateStr) {
    final d = DateTime.tryParse(dateStr);
    if (d == null) return dateStr;
    return '${d.month}月${d.day}日';
  }

  /// 所在周的周一 00:00（周一为一周起点）
  static DateTime mondayOf(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return day.add(Duration(days: 1 - d.weekday));
  }
}
