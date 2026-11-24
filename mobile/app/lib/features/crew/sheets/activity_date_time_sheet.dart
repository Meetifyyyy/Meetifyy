import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/activity_date_options.dart';
import '../domain/crew_tabs.dart';

const List<String> _monthNames = <String>[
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

const List<String> _weekdays = <String>['S', 'M', 'T', 'W', 'T', 'F', 'S'];

/// Native Flutter calendar + 5-min wheel time sheet for `/crew/create`
/// (replaces nested web `<DateTimeDropdown>` selects while preserving every
/// constraint from `activityDateOptions.js`).
Future<ActivityDateRangeDraft?> showActivityDateTimeSheet({
  required BuildContext context,
  required ActivityDateRangeDraft initial,
}) {
  return showDragSheet<ActivityDateRangeDraft>(
    context: context,
    semanticLabel: 'Date & Time',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 0),
      bottomPadding: 20,
    ),
    builder: (ctx) => _DateTimeSheetBody(initial: initial),
  );
}

class _DateTimeSheetBody extends StatefulWidget {
  const _DateTimeSheetBody({required this.initial});

  final ActivityDateRangeDraft initial;

  @override
  State<_DateTimeSheetBody> createState() => _DateTimeSheetBodyState();
}

class _DateTimeSheetBodyState extends State<_DateTimeSheetBody> {
  late ActivityDateRangeDraft _draft = widget.initial;
  bool _editingEnd = false;
  late DateTime _visibleMonth = _initialMonth(widget.initial);

  static DateTime _initialMonth(ActivityDateRangeDraft d) {
    final seed = d.startDate ?? DateTime.now();
    return DateTime(seed.year, seed.month);
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  DateTime get _minDay {
    if (_editingEnd && _draft.startDate != null) {
      return _draft.startDate!;
    }
    return _today;
  }

  DateTime get _maxDay {
    if (_editingEnd && _draft.startDate != null) {
      return _draft.startDate!.add(maxActivitySpan);
    }
    return _today.add(const Duration(days: maxActivityStartHorizonDays));
  }

  DateTime? get _selectedDay => _editingEnd ? _draft.endDate : _draft.startDate;
  int? get _selectedMinutes =>
      _editingEnd ? _draft.endMinutes : _draft.startMinutes;

  void _selectDay(DateTime day) {
    setState(() {
      if (_editingEnd) {
        _draft = _draft.withEnd(date: day);
      } else {
        _draft = _draft.withStart(date: day);
      }
    });
  }

  void _selectMinutes(int minutes) {
    setState(() {
      if (_editingEnd) {
        _draft = _draft.withEnd(minutes: minutes);
      } else {
        _draft = _draft.withStart(minutes: minutes);
      }
    });
  }

  void _shiftMonth(int delta) {
    final next = DateTime(_visibleMonth.year, _visibleMonth.month + delta);
    final minM = DateTime(_minDay.year, _minDay.month);
    final maxM = DateTime(_maxDay.year, _maxDay.month);
    if (next.isBefore(minM) || next.isAfter(maxM)) return;
    setState(() => _visibleMonth = next);
  }

  String _formatPart(DateTime? day, int? minutes) {
    if (day == null && minutes == null) return 'Not set';
    final dStr = day != null
        ? '${_monthNames[day.month - 1]} ${day.day}'
        : 'Pick date';
    final tStr = minutes != null
        ? formatClock12h(DateTime(2026, 1, 1, minutes ~/ 60, minutes % 60))
        : 'Pick time';
    return '$dStr · $tStr';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final now = DateTime.now();
    final activeDay = _selectedDay ?? _minDay;

    DateTime? minDt;
    DateTime? maxDt;
    if (_editingEnd && _draft.startDateTime != null) {
      minDt = _draft.startDateTime!.add(minActivityGap);
      maxDt = _draft.startDateTime!.add(maxActivitySpan);
    } else if (!_editingEnd) {
      minDt = now;
    }

    final slots = buildActivityTimeSlots(
      day: activeDay,
      minDateTime: minDt,
      maxDateTime: maxDt,
    );

    final daysInMonth =
        DateTime(_visibleMonth.year, _visibleMonth.month + 1, 0).day;
    final firstWeekday =
        DateTime(_visibleMonth.year, _visibleMonth.month, 1).weekday % 7;

    final startDt = _draft.startDateTime;
    final endDt = _draft.endDateTime;
    final rangeError = (startDt != null && endDt != null && !endDt.isAfter(startDt))
        ? 'End time must be after start time'
        : (startDt != null &&
                endDt != null &&
                endDt.difference(startDt) > maxActivitySpan)
            ? 'An activity can run for at most 30 days'
            : null;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Date & Time',
                  style: MeetifyyFonts.interStyle(
                    size: 18,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
              ),
              Pressable(
                onTap: () => DragSheet.of(context).close(null),
                semanticLabel: 'Close',
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.x,
                    size: 16,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Start / End segmented tabs.
          Row(
            children: [
              Expanded(
                child: _SegmentBox(
                  label: 'Start',
                  value: _formatPart(_draft.startDate, _draft.startMinutes),
                  selected: !_editingEnd,
                  onTap: () => setState(() {
                    _editingEnd = false;
                    final s = _draft.startDate ?? _today;
                    _visibleMonth = DateTime(s.year, s.month);
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SegmentBox(
                  label: 'End',
                  value: _formatPart(_draft.endDate, _draft.endMinutes),
                  selected: _editingEnd,
                  onTap: () => setState(() {
                    _editingEnd = true;
                    final e = _draft.endDate ?? _draft.startDate ?? _today;
                    _visibleMonth = DateTime(e.year, e.month);
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Interactive month calendar.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.borderLight),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Pressable(
                      onTap: () => _shiftMonth(-1),
                      semanticLabel: 'Previous month',
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 18,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${_monthNames[_visibleMonth.month - 1]} ${_visibleMonth.year}',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 14.5,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    Pressable(
                      onTap: () => _shiftMonth(1),
                      semanticLabel: 'Next month',
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronRight,
                            size: 18,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final wd in _weekdays)
                      Expanded(
                        child: Text(
                          wd,
                          textAlign: TextAlign.center,
                          style: MeetifyyFonts.interStyle(
                            size: 11.5,
                            weight: FontWeight.w600,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                  ),
                  itemCount: firstWeekday + daysInMonth,
                  itemBuilder: (context, index) {
                    if (index < firstWeekday) return const SizedBox.shrink();
                    final dayNum = index - firstWeekday + 1;
                    final dt = DateTime(
                      _visibleMonth.year,
                      _visibleMonth.month,
                      dayNum,
                    );
                    final disabled =
                        dt.isBefore(_minDay) || dt.isAfter(_maxDay);
                    final isSelected = _selectedDay != null &&
                        _selectedDay!.year == dt.year &&
                        _selectedDay!.month == dt.month &&
                        _selectedDay!.day == dt.day;
                    return Pressable(
                      onTap: disabled ? null : () => _selectDay(dt),
                      semanticLabel:
                          '${_monthNames[dt.month - 1]} $dayNum, ${dt.year}',
                      child: Container(
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colors.primary
                              : const Color(0x00000000),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '$dayNum',
                          style: MeetifyyFonts.interStyle(
                            size: 13,
                            weight:
                                isSelected ? FontWeight.w700 : FontWeight.w500,
                            color: isSelected
                                ? const Color(0xFFFFFFFF)
                                : (disabled
                                    ? colors.textLight.withValues(alpha: 0.4)
                                    : colors.textMain),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 5-minute time slot chips (horizontal quick scroll).
          Text(
            _editingEnd ? 'End time (5-min intervals)' : 'Start time (5-min intervals)',
            style: MeetifyyFonts.interStyle(
              size: 12.5,
              weight: FontWeight.w600,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: slots.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final slot = slots[index];
                final selected = _selectedMinutes == slot.minutes;
                return Opacity(
                  opacity: slot.disabled ? 0.35 : 1.0,
                  child: Pressable(
                    onTap: slot.disabled
                        ? null
                        : () => _selectMinutes(slot.minutes),
                    semanticLabel: slot.label,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: selected ? colors.primary : colors.bgSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected ? colors.primary : colors.borderLight,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        slot.label,
                        style: MeetifyyFonts.interStyle(
                          size: 12.8,
                          weight: FontWeight.w600,
                          color: selected
                              ? const Color(0xFFFFFFFF)
                              : colors.textMain,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (rangeError != null) ...[
            const SizedBox(height: 8),
            Text(
              rangeError,
              style: MeetifyyFonts.interStyle(
                size: 12.5,
                weight: FontWeight.w500,
                color: colors.danger,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ActionButton(
                  label: 'Clear',
                  tone: ActionButtonTone.secondary,
                  onPressed: () =>
                      DragSheet.of(context).close(const ActivityDateRangeDraft()),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ActionButton(
                  label: 'Done',
                  tone: ActionButtonTone.primary,
                  onPressed: rangeError != null
                      ? null
                      : () => DragSheet.of(context).close(_draft),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SegmentBox extends StatelessWidget {
  const _SegmentBox({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: '$label: $value',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.10)
              : colors.bgSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colors.primary : colors.borderLight,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 11,
                weight: FontWeight.w600,
                color: selected ? colors.primary : colors.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeetifyyFonts.interStyle(
                size: 13.2,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
