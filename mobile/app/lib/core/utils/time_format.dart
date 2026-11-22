/// Relative and exact timestamp formatting for posts and comments
/// (`shared/utils/time.js` and `Post.jsx` `formatExactDate`).
library;

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

final _agoRegex = RegExp(
  r'(\d+)\s+(min|minute|hr|hour|d|day|w|week|mo|month)s?\s+ago',
  caseSensitive: false,
);

/// Compact relative age (`"1s"`, `"42m"`, `"3h"`, `"2d"`, `"Nov 18"`, `"Nov 18, 2025"`).
String timeAgo(String? timestamp, {DateTime? now}) {
  if (timestamp == null || timestamp.trim().isEmpty) return '';
  final ref = (now ?? DateTime.now()).toLocal();
  final parsed = _parseDate(timestamp, ref);
  if (parsed == null) return timestamp;
  final date = parsed.toLocal();

  final diffSeconds = ref.difference(date).inSeconds;
  final seconds = diffSeconds < 0 ? 0 : diffSeconds;
  if (seconds < 1) return '1s';
  if (seconds < 60) return '${seconds}s';

  final minutes = seconds ~/ 60;
  if (minutes < 60) return '${minutes}m';

  final hours = minutes ~/ 60;
  if (hours < 24) return '${hours}h';

  final days = hours ~/ 24;
  if (days < 3) return '${days}d';

  final month = _months[date.month - 1];
  if (date.year != ref.year) {
    return '$month ${date.day}, ${date.year}';
  }
  return '$month ${date.day}';
}

/// Exact timestamp line on the Post Detail view (`"2:16 AM · Nov 22, 2026"`).
String formatExactPostDate(String? timestamp, {DateTime? now}) {
  if (timestamp == null || timestamp.trim().isEmpty) return '';
  final parsed = DateTime.tryParse(timestamp);
  if (parsed == null) return timestamp;
  final local = parsed.toLocal();
  final hour24 = local.hour;
  final period = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final min = local.minute.toString().padLeft(2, '0');
  final month = _months[local.month - 1];
  return '$hour12:$min $period · $month ${local.day}, ${local.year}';
}

String formatTimeAgo(String? timestamp, {DateTime? now}) =>
    timeAgo(timestamp, now: now);

String formatDetailedDateTime(String? timestamp, {DateTime? now}) =>
    formatExactPostDate(timestamp, now: now);

DateTime? _parseDate(String raw, DateTime now) {
  final direct = DateTime.tryParse(raw);
  if (direct != null) return direct;
  final lower = raw.trim().toLowerCase();
  if (lower == 'just now') return now;
  final match = _agoRegex.firstMatch(lower);
  if (match != null) {
    final val = int.tryParse(match.group(1)!) ?? 0;
    final unit = match.group(2)!.toLowerCase();
    if (unit.startsWith('min')) return now.subtract(Duration(minutes: val));
    if (unit.startsWith('h')) return now.subtract(Duration(hours: val));
    if (unit.startsWith('d')) return now.subtract(Duration(days: val));
    if (unit.startsWith('w')) return now.subtract(Duration(days: val * 7));
    if (unit.startsWith('mo')) return now.subtract(Duration(days: val * 30));
  }
  return null;
}
