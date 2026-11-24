import 'package:meetifyy_api/meetifyy_api.dart';

/// Filter pills on `/crew` and `/crew/search` (`crewTabs.js`).
enum CrewTab {
  all('all', 'All'),
  college('college', 'College'),
  oneOnOne('1-on-1', '1-on-1'),
  myActivities('my-activities', 'My Activities'),
  saved('saved', 'Saved');

  const CrewTab(this.queryParam, this.defaultLabel);

  final String queryParam;
  final String defaultLabel;

  String label({String? collegeName}) =>
      this == CrewTab.college && collegeName != null && collegeName.trim().isNotEmpty
          ? collegeName.trim()
          : defaultLabel;

  static CrewTab fromQuery(String? raw, {bool hasCollege = true}) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final tab in values) {
      if (tab.queryParam == norm) {
        if (tab == CrewTab.college && !hasCollege) return CrewTab.all;
        return tab;
      }
    }
    return CrewTab.all;
  }

  static List<CrewTab> visibleTabs({required bool hasCollege}) => [
        CrewTab.all,
        if (hasCollege) CrewTab.college,
        CrewTab.oneOnOne,
        CrewTab.myActivities,
        CrewTab.saved,
      ];
}

enum CrewAllView { sections, forYou }

enum CrewTimeBucket { ongoing, upcoming, past }

CrewTimeBucket bucketActivity(CrewActivity activity, {DateTime? now}) {
  final current = (now ?? DateTime.now()).toUtc();
  if (activity.isEnded || activity.isCancelled) {
    return CrewTimeBucket.past;
  }
  final start = activity.startDate?.toUtc();
  final end = activity.effectiveEndDate?.toUtc();
  if (end != null && !end.isAfter(current)) {
    return CrewTimeBucket.past;
  }
  if (start != null && !start.isAfter(current)) {
    return CrewTimeBucket.ongoing;
  }
  return CrewTimeBucket.upcoming;
}

({
  List<CrewActivity> ongoing,
  List<CrewActivity> upcoming,
  List<CrewActivity> past,
}) partitionMyActivities(List<CrewActivity> items, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final ongoing = <CrewActivity>[];
  final upcoming = <CrewActivity>[];
  final past = <CrewActivity>[];
  for (final a in items) {
    switch (bucketActivity(a, now: current)) {
      case CrewTimeBucket.ongoing:
        ongoing.add(a);
      case CrewTimeBucket.upcoming:
        upcoming.add(a);
      case CrewTimeBucket.past:
        past.add(a);
    }
  }
  int timeMs(DateTime? dt) => dt?.millisecondsSinceEpoch ?? 0;
  ongoing.sort((a, b) => timeMs(a.effectiveEndDate).compareTo(timeMs(b.effectiveEndDate)));
  upcoming.sort((a, b) => timeMs(a.startDate).compareTo(timeMs(b.startDate)));
  past.sort((a, b) => timeMs(b.startDate ?? b.createdAt).compareTo(timeMs(a.startDate ?? a.createdAt)));
  return (ongoing: ongoing, upcoming: upcoming, past: past);
}

String truncateActivityTitle(String title, {int max = 30, String suffix = '..'}) {
  final t = title.trim();
  if (t.length <= max) return t;
  return '${t.substring(0, max)}$suffix';
}

const List<String> _shortMonths = <String>[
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

String formatClock12h(DateTime local) {
  final hour24 = local.hour;
  final suffix = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hour12:$mm $suffix';
}

bool _sameCalendarDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Formats date/time on `CrewCard` (`Mon D • H:MM AM – H:MM PM` or multi-day).
String formatActivityCardTime(DateTime? startUtc, DateTime? endUtc) {
  if (startUtc == null) return 'Date TBD';
  final start = startUtc.toLocal();
  final end = (endUtc ?? startUtc.add(const Duration(hours: 1))).toLocal();
  final startDateStr = '${_shortMonths[start.month - 1]} ${start.day}';
  final startTimeStr = formatClock12h(start);
  final endTimeStr = formatClock12h(end);
  if (_sameCalendarDay(start, end)) {
    return '$startDateStr • $startTimeStr – $endTimeStr';
  }
  final endDateStr = '${_shortMonths[end.month - 1]} ${end.day}';
  return '$startDateStr • $startTimeStr → $endDateStr • $endTimeStr';
}

/// Formats date/time on `ActivityDetailScreen` (includes year).
String formatActivityDetailTime(DateTime? startUtc, DateTime? endUtc) {
  if (startUtc == null) return 'Date & Time TBD';
  final start = startUtc.toLocal();
  final end = (endUtc ?? startUtc.add(const Duration(hours: 1))).toLocal();
  final startDateStr =
      '${_shortMonths[start.month - 1]} ${start.day}, ${start.year}';
  final startTimeStr = formatClock12h(start);
  final endTimeStr = formatClock12h(end);
  if (_sameCalendarDay(start, end)) {
    return '$startDateStr • $startTimeStr – $endTimeStr';
  }
  final endDateStr = '${_shortMonths[end.month - 1]} ${end.day}, ${end.year}';
  return '$startDateStr • $startTimeStr → $endDateStr • $endTimeStr';
}

/// Client-side filter for non-`All` tabs in `/crew/search`.
List<CrewActivity> filterActivitiesLocally(
  List<CrewActivity> items,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return items;
  return [
    for (final a in items)
      if (a.title.toLowerCase().contains(q) ||
          (a.location?.toLowerCase().contains(q) ?? false) ||
          (a.description?.toLowerCase().contains(q) ?? false) ||
          (a.creator?.shownName.toLowerCase().contains(q) ?? false) ||
          (a.creator?.username.toLowerCase().contains(q) ?? false))
        a,
  ];
}
