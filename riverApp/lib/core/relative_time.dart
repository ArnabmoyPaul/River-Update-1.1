const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', //
  'Friday', 'Saturday', 'Sunday'];

/// "Just now" / "45m ago" / "2h ago" / "Yesterday" / "Monday" / "Jul 1, 2025".
///
/// "Yesterday" is calendar-based, not 24h-based: a 23:00 report seen at noon
/// the next day is "Yesterday" even though it is only 13h old.
String relativeTime(DateTime time, {DateTime? now}) {
  final t = time.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  final diff = n.difference(t);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  if (day == today) return '${diff.inHours}h ago';
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
  if (today.difference(day).inDays < 7) return _weekdays[t.weekday - 1];
  return '${_months[t.month - 1]} ${t.day}, ${t.year}';
}

/// "Jul 1, 2025 — 3:45 PM", local time.
String absoluteTime(DateTime time) {
  final t = time.toLocal();
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final ampm = t.hour < 12 ? 'AM' : 'PM';
  return '${_months[t.month - 1]} ${t.day}, ${t.year} — '
      '$h:${t.minute.toString().padLeft(2, '0')} $ampm';
}
