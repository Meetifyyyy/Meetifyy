import 'package:flutter/foundation.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

const List<String> _monthsShort = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

const List<String> _monthsUpper = <String>[
  'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
  'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
];

const List<String> _weekdaysFull = <String>[
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

enum WhenSummaryTone { hint, warning, ok }

@immutable
class WhenSummary {
  const WhenSummary({required this.text, required this.tone});

  final String text;
  final WhenSummaryTone tone;
}

@immutable
class TimeSlotOption {
  const TimeSlotOption({
    required this.value,
    required this.label,
    required this.minutes,
  });

  final String value;
  final String label;
  final int minutes;
}

/// Formats `05 SEP` for the notched pill straddling event cards (`formatEvent.js`).
String formatEventCardDate(DateTime startTime) {
  final local = startTime.toLocal();
  final day = local.day.toString().padLeft(2, '0');
  final month = _monthsUpper[local.month - 1];
  return '$day $month';
}

/// Formats `Friday, 5 Sep 2026` or `5 Sep – 7 Sep 2026` for Event Detail.
String formatEventDetailDate(DateTime startTime, DateTime? endTime) {
  final start = startTime.toLocal();
  final end = endTime?.toLocal();
  if (end != null && !_isSameLocalDate(start, end)) {
    final startLabel = '${start.day} ${_monthsShort[start.month - 1]}';
    final endLabel = '${end.day} ${_monthsShort[end.month - 1]} ${end.year}';
    return start.year == end.year
        ? '$startLabel – $endLabel'
        : '$startLabel ${start.year} – $endLabel';
  }
  final weekday = _weekdaysFull[start.weekday - 1];
  return '$weekday, ${start.day} ${_monthsShort[start.month - 1]} ${start.year}';
}

/// Formats `4:00 PM – 6:30 PM` or `4:00 PM`.
String formatEventDetailTime(DateTime startTime, DateTime? endTime) {
  final start = startTime.toLocal();
  final startStr = formatTime12FromClock(start.hour, start.minute);
  if (endTime == null) return startStr;
  final end = endTime.toLocal();
  final endStr = formatTime12FromClock(end.hour, end.minute);
  return '$startStr – $endStr';
}

String formatTime12FromClock(int hour24, int minute) {
  final period = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  return '$hour12:${minute.toString().padLeft(2, '0')} $period';
}

String toIsoDateString(DateTime d) {
  final local = d.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

DateTime? parseIsoDateString(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final parts = raw.trim().split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

String toLocalTimeString(DateTime d) {
  final local = d.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

int? timeToMinutes(String? hhmm) {
  if (hhmm == null || hhmm.trim().isEmpty) return null;
  final parts = hhmm.trim().split(':');
  if (parts.length != 2) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
    return null;
  }
  return h * 60 + m;
}

String? minutesToTimeString(int totalMinutes) {
  if (totalMinutes < 0 || totalMinutes >= 24 * 60) return null;
  final h = totalMinutes ~/ 60;
  final m = totalMinutes % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}

String formatTime12(String hhmm) {
  final mins = timeToMinutes(hhmm);
  if (mins == null) return hhmm;
  return formatTime12FromClock(mins ~/ 60, mins % 60);
}

String formatDateLabel(String isoDate) {
  final d = parseIsoDateString(isoDate);
  if (d == null) return isoDate;
  return '${_monthsShort[d.month - 1]} ${d.day}, ${d.year}';
}

String formatDurationLabel(int totalMinutes) {
  if (totalMinutes <= 0) return '0m';
  final days = totalMinutes ~/ (24 * 60);
  final hours = (totalMinutes % (24 * 60)) ~/ 60;
  final mins = totalMinutes % 60;
  final parts = <String>[
    if (days > 0) '${days}d',
    if (hours > 0) '${hours}h',
    if (mins > 0) '${mins}m',
  ];
  return parts.join(' ');
}

DateTime? combineDateAndTime(String isoDate, String hhmm) {
  final d = parseIsoDateString(isoDate);
  final mins = timeToMinutes(hhmm);
  if (d == null || mins == null) return null;
  return DateTime(d.year, d.month, d.day, mins ~/ 60, mins % 60);
}

/// Shifts [currentEndTime] when [nextStartTime] changes so the duration stays
/// fixed (or defaults to +60 min if [currentEndTime] was empty).
String? shiftEndKeepingDuration({
  required String? prevStartTime,
  required String? nextStartTime,
  required String? currentEndTime,
  required bool sameDay,
}) {
  if (!sameDay) return currentEndTime;
  final start = timeToMinutes(nextStartTime);
  if (start == null) return currentEndTime;
  final prevStart = timeToMinutes(prevStartTime);
  final prevEnd = timeToMinutes(currentEndTime);
  int? length;
  if (prevEnd == null) {
    length = 60;
  } else if (prevStart != null && prevEnd > prevStart) {
    length = prevEnd - prevStart;
  }
  if (length == null) return currentEndTime;
  return minutesToTimeString(start + length) ?? currentEndTime;
}

WhenSummary? buildWhenSummary({
  required bool multiDay,
  required String startDate,
  required String startTime,
  required String endDate,
  required String endTime,
}) {
  final effectiveEndDate = multiDay ? endDate : startDate;
  final start = combineDateAndTime(startDate, startTime);
  final end = combineDateAndTime(effectiveEndDate, endTime);
  if (start == null || end == null) {
    return null;
  }
  if (!end.isAfter(start)) {
    return WhenSummary(
      text: multiDay
          ? 'The end is not after the start.'
          : 'The end is not after the start. Ends after midnight? Choose Multi-day.',
      tone: WhenSummaryTone.warning,
    );
  }
  final length = formatDurationLabel(end.difference(start).inMinutes);
  final endsSameDay = effectiveEndDate == startDate;
  final text = endsSameDay
      ? '${formatDateLabel(startDate)} · ${formatTime12(startTime)} to ${formatTime12(endTime)}'
      : '${formatDateLabel(startDate)}, ${formatTime12(startTime)} to ${formatDateLabel(effectiveEndDate)}, ${formatTime12(endTime)}';
  return WhenSummary(text: '$text · $length', tone: WhenSummaryTone.ok);
}

/// Generates 96 time slots at 15-minute intervals (`00:00`..`23:45`).
final List<TimeSlotOption> eventTimeSlots = List<TimeSlotOption>.unmodifiable([
  for (var mins = 0; mins < 24 * 60; mins += 15)
    TimeSlotOption(
      value: minutesToTimeString(mins)!,
      label: formatTime12FromClock(mins ~/ 60, mins % 60),
      minutes: mins,
    ),
]);

bool isSafeRegistrationUrl(String? raw) {
  if (raw == null) return false;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}

CampusEventScope resolveEventScopeForDisplay(CampusEvent event, DateTime now) =>
    event.computedState(now);

bool _isSameLocalDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
