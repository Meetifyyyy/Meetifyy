import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/floating_glass_card.dart';
import '../../campus/campus.dart';
import '../domain/event_date_time.dart';

/// When, where and by whom: the event page's cards.
class CampusEventFacts extends StatelessWidget {
  const CampusEventFacts({super.key, required this.event});

  final CampusEvent event;

  @override
  Widget build(BuildContext context) {
    final venue = event.venue?.trim() ?? '';
    final host = event.hostedBy.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _WhenCard(start: event.startTime, end: event.endTime),
        if (venue.isNotEmpty) ...[
          const SizedBox(height: 10),
          _FactRow(color: CampusPalette.lime, icon: MeetifyyIcons.mapPin, label: 'Venue', value: venue),
        ],
        if (host.isNotEmpty) ...[
          const SizedBox(height: 10),
          _FactRow(color: CampusPalette.pink, icon: MeetifyyIcons.users, label: 'Organizer', value: host),
        ],
      ],
    );
  }
}

const List<String> _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "Sat, 5 Sep" — with the year only when it is not this year.
String _dayLabel(DateTime d) {
  final year = d.year == DateTime.now().year ? '' : ' ${d.year}';
  return '${_wd[d.weekday - 1]}, ${d.day} ${_mo[d.month - 1]}$year';
}

/// "2h 30m", "45m", "3 days".
String? _duration(DateTime start, DateTime? end) {
  if (end == null || !end.isAfter(start)) return null;
  if (!_sameDay(start, end)) {
    final days = DateTime(end.year, end.month, end.day).difference(DateTime(start.year, start.month, start.day)).inDays + 1;
    return '$days days';
  }
  final m = end.difference(start).inMinutes;
  final h = m ~/ 60, r = m % 60;
  return h == 0 ? '${r}m' : (r == 0 ? '${h}h' : '${h}h ${r}m');
}

/// When the event happens, in one full-width block. One day: the date large,
/// the time range under it. Several days: Starts and Ends side by side, each
/// with its own date and time, so nothing is squeezed into one line.
class _WhenCard extends StatelessWidget {
  const _WhenCard({required this.start, required this.end});

  final DateTime start;
  final DateTime? end;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final s = start.toLocal();
    final e = end?.toLocal();
    final multiDay = e != null && !_sameDay(s, e);
    final length = _duration(s, e);
    final sTime = formatTime12FromClock(s.hour, s.minute);
    const accent = CampusPalette.yellow;

    Widget label(String t) => Text(
          t.toUpperCase(),
          style: MeetifyyFonts.interStyle(size: 11, weight: FontWeight.w700, letterSpacingEm: 0.08, color: colors.textMuted),
        );
    Widget big(String t) => Text(t, style: campusHeading(19, colors.textMain, height: 1.15));
    Widget small(String t) =>
        Text(t, style: MeetifyyFonts.interStyle(size: 14.5, weight: FontWeight.w500, height: 1.3, color: colors.textMuted));

    return FloatingGlassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const _IconDot(icon: MeetifyyIcons.calendar, tint: accent),
                const SizedBox(width: 10),
                Expanded(child: label(multiDay ? 'Dates' : 'When')),
                if (length != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: CampusPalette.accentSoft(colors),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MeetifyyIcon(MeetifyyIcons.clock, size: 12, color: CampusPalette.accent(colors)),
                        const SizedBox(width: 4),
                        Text(
                          length,
                          style: MeetifyyFonts.interStyle(
                            size: 12,
                            weight: FontWeight.w700,
                            color: CampusPalette.accent(colors),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (!multiDay) ...[
              big(_dayLabel(s)),
              const SizedBox(height: 2),
              small(e == null ? sTime : '$sTime – ${formatTime12FromClock(e.hour, e.minute)}'),
            ] else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [label('Starts'), const SizedBox(height: 4), big(_dayLabel(s)), small(sTime)],
                      ),
                    ),
                    Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 12), color: colors.borderLight),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          label('Ends'),
                          const SizedBox(height: 4),
                          big(_dayLabel(e)),
                          small(formatTime12FromClock(e.hour, e.minute)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _IconDot extends StatelessWidget {
  const _IconDot({required this.icon, required this.tint});

  final IconPathData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final dark = context.colors.isDark;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: dark ? 0.18 : 0.22),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: MeetifyyIcon(icon, size: 15, color: dark ? tint : CampusPalette.ink),
    );
  }
}

/// Venue or organizer: a full-width floating glass row whose value wraps as
/// far as it needs, so a long hall name or club name is never cut.
class _FactRow extends StatelessWidget {
  const _FactRow({required this.color, required this.icon, required this.label, required this.value});

  final Color color;
  final IconPathData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return FloatingGlassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _IconDot(icon: icon, tint: color),
                const SizedBox(width: 10),
                Text(
                  label.toUpperCase(),
                  style: MeetifyyFonts.interStyle(size: 11, weight: FontWeight.w700, letterSpacingEm: 0.08, color: colors.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(value, style: campusHeading(18, colors.textMain, height: 1.25)),
          ],
        ),
      ),
    );
  }
}
