import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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

const double _baseTimeChipWidth = 88;
const double _timeChipGap = 6;
const double _baseTimeSlotExtent = _baseTimeChipWidth + _timeChipGap;
const int _slotCount15m = (24 * 60) ~/ activityTimeSlotMinutes;

/// Pre-formatted static 15-minute clock labels (`12:00 AM`..`11:45 PM`), built
/// once so calendar drags and time scrolls do zero DateTime/String formatting.
final List<String> _slotLabels15m = List<String>.unmodifiable(
  List<String>.generate(_slotCount15m, (i) {
    final m = i * activityTimeSlotMinutes;
    return formatClock12h(DateTime(2026, 1, 1, m ~/ 60, m % 60));
  }),
);

/// Native Flutter calendar with draggable continuous range strip + 15-min
/// horizontal time picker for `/crew/create`.
Future<ActivityDateRangeDraft?> showActivityDateTimeSheet({
  required BuildContext context,
  required ActivityDateRangeDraft initial,
  DateTime Function()? clock,
}) {
  return showDragSheet<ActivityDateRangeDraft>(
    context: context,
    semanticLabel: 'Date & Time',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(18, 24, 18, 0),
      bottomPadding: 20,
    ),
    builder: (ctx) => _DateTimeSheetBody(
      initial: initial,
      clock: clock ?? DateTime.now,
    ),
  );
}

class _DateTimeSheetBody extends StatefulWidget {
  const _DateTimeSheetBody({
    required this.initial,
    required this.clock,
  });

  final ActivityDateRangeDraft initial;
  final DateTime Function() clock;

  @override
  State<_DateTimeSheetBody> createState() => _DateTimeSheetBodyState();
}

class _DateTimeSheetBodyState extends State<_DateTimeSheetBody> {
  late ActivityDateRangeDraft _draft = widget.initial;
  bool _editingEnd = false;
  late DateTime _visibleMonth = _initialMonth(widget.initial, widget.clock());
  late final ScrollController _timeScrollCtrl;
  bool _didSyncInitialScroll = false;

  static DateTime _initialMonth(ActivityDateRangeDraft d, DateTime now) {
    final seed = d.startDate ?? now;
    return DateTime(seed.year, seed.month);
  }

  DateTime get _now => widget.clock();

  DateTime get _today {
    final n = _now;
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

  @override
  void initState() {
    super.initState();
    final initialMinutes = _initialTargetMinutes();
    final initialIndex =
        (initialMinutes ~/ activityTimeSlotMinutes).clamp(0, 95);
    _timeScrollCtrl = ScrollController(
      initialScrollOffset: initialIndex * _baseTimeSlotExtent,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didSyncInitialScroll) {
      _didSyncInitialScroll = true;
      final target = _initialTargetMinutes();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToMinutes(target, animate: false);
      });
    }
  }

  @override
  void dispose() {
    _timeScrollCtrl.dispose();
    super.dispose();
  }

  int _initialTargetMinutes() {
    if (_draft.startMinutes != null) return _draft.startMinutes!;
    final day = _draft.startDate ?? _today;
    final slot = firstAvailableActivityTimeSlot(
      day: day,
      minDateTime: _isSameDay(day, _today) ? _now : null,
    );
    return slot ?? 0;
  }

  double _timeSlotExtent(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.8);
    return _baseTimeChipWidth * scale + _timeChipGap;
  }

  void _scrollToMinutes(int minutes, {bool animate = true}) {
    if (!_timeScrollCtrl.hasClients) return;
    final extent = _timeSlotExtent(context);
    final idx = (minutes ~/ activityTimeSlotMinutes).clamp(0, 95);
    final maxExtent = _timeScrollCtrl.position.maxScrollExtent;
    final target = (idx * extent).clamp(0.0, maxExtent);
    if ((_timeScrollCtrl.offset - target).abs() < 1.0) return;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!animate || reduceMotion) {
      _timeScrollCtrl.jumpTo(target);
    } else {
      unawaited(
        _timeScrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  int? _resolveTodayStartSlot(DateTime now) => firstAvailableActivityTimeSlot(
        day: DateTime(now.year, now.month, now.day),
        minDateTime: now,
      );

  bool _shouldAutoMoveStartToCurrent(DateTime today, DateTime now) {
    if (_draft.startMinutes == null) return true;
    if (!_isSameDay(_draft.startDate, today)) return true;
    final existing = DateTime(
      today.year,
      today.month,
      today.day,
      _draft.startMinutes! ~/ 60,
      _draft.startMinutes! % 60,
    );
    return existing.isBefore(now);
  }

  void _selectDay(DateTime day) {
    final now = _now;
    final today = DateTime(now.year, now.month, now.day);
    int? scrollTarget;

    setState(() {
      if (_editingEnd) {
        var nextEndMinutes = _draft.endMinutes;
        final startDt = _draft.startDateTime;
        if (startDt != null && nextEndMinutes != null) {
          final candidate = DateTime(
            day.year,
            day.month,
            day.day,
            nextEndMinutes ~/ 60,
            nextEndMinutes % 60,
          );
          final minEnd = startDt.add(minActivityGap);
          final maxEnd = startDt.add(maxActivitySpan);
          if (candidate.isBefore(minEnd) || candidate.isAfter(maxEnd)) {
            nextEndMinutes = firstAvailableActivityTimeSlot(
              day: day,
              minDateTime: minEnd,
              maxDateTime: maxEnd,
            );
          }
        }
        _draft = ActivityDateRangeDraft(
          startDate: _draft.startDate,
          startMinutes: _draft.startMinutes,
          endDate: DateTime(day.year, day.month, day.day),
          endMinutes: nextEndMinutes,
        );
        scrollTarget = _draft.endMinutes ??
            firstAvailableActivityTimeSlot(
              day: day,
              minDateTime: startDt?.add(minActivityGap),
              maxDateTime: startDt?.add(maxActivitySpan),
            );
      } else {
        if (_isSameDay(day, today)) {
          final currentSlot = _resolveTodayStartSlot(now);
          final moveToCurrent =
              currentSlot != null && _shouldAutoMoveStartToCurrent(today, now);
          _draft = moveToCurrent
              ? _draft.withStart(date: day, minutes: currentSlot)
              : _draft.withStart(date: day);
          scrollTarget = _draft.startMinutes ?? currentSlot;
        } else {
          _draft = _draft.withStart(date: day);
          scrollTarget = _draft.startMinutes;
        }
      }
    });

    if (scrollTarget != null) {
      _scrollToMinutes(scrollTarget!);
    }
  }

  void _onRangeDragUpdate(DateTime start, DateTime end) {
    final now = _now;
    final today = DateTime(now.year, now.month, now.day);
    final normalizedStart = DateTime(start.year, start.month, start.day);
    final normalizedEnd = DateTime(end.year, end.month, end.day);

    setState(() {
      var nextStartMin = _draft.startMinutes;
      if (_isSameDay(normalizedStart, today)) {
        final currentSlot = _resolveTodayStartSlot(now);
        if (currentSlot != null &&
            (nextStartMin == null ||
                !_isSameDay(_draft.startDate, today) ||
                DateTime(
                  today.year,
                  today.month,
                  today.day,
                  nextStartMin ~/ 60,
                  nextStartMin % 60,
                ).isBefore(now))) {
          nextStartMin = currentSlot;
        }
      }

      var nextEndMin = _draft.endMinutes;
      if (nextStartMin != null && nextEndMin != null) {
        final startDt = DateTime(
          normalizedStart.year,
          normalizedStart.month,
          normalizedStart.day,
          nextStartMin ~/ 60,
          nextStartMin % 60,
        );
        final endDt = DateTime(
          normalizedEnd.year,
          normalizedEnd.month,
          normalizedEnd.day,
          nextEndMin ~/ 60,
          nextEndMin % 60,
        );
        final minEnd = startDt.add(minActivityGap);
        final maxEnd = startDt.add(maxActivitySpan);
        if (endDt.isBefore(minEnd) || endDt.isAfter(maxEnd)) {
          nextEndMin = firstAvailableActivityTimeSlot(
            day: normalizedEnd,
            minDateTime: minEnd,
            maxDateTime: maxEnd,
          );
        }
      }

      _draft = ActivityDateRangeDraft(
        startDate: normalizedStart,
        startMinutes: nextStartMin,
        endDate: normalizedEnd,
        endMinutes: nextEndMin,
      );
    });
  }

  void _onRangeDragEnd() {
    final now = _now;
    final activeDay = _selectedDay ?? _minDay;
    int? target;
    if (_editingEnd) {
      final startDt = _draft.startDateTime;
      target = _draft.endMinutes ??
          firstAvailableActivityTimeSlot(
            day: activeDay,
            minDateTime: startDt?.add(minActivityGap),
            maxDateTime: startDt?.add(maxActivitySpan),
          );
    } else {
      target = _draft.startMinutes ??
          firstAvailableActivityTimeSlot(
            day: activeDay,
            minDateTime: _isSameDay(activeDay, _today) ? now : null,
          );
    }
    if (target != null) _scrollToMinutes(target);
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

  void _switchTab({required bool editingEnd}) {
    final now = _now;
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      _editingEnd = editingEnd;
      final focusDay = editingEnd
          ? (_draft.endDate ?? _draft.startDate ?? today)
          : (_draft.startDate ?? today);
      _visibleMonth = DateTime(focusDay.year, focusDay.month);
    });
    final activeDay = _selectedDay ?? _minDay;
    int? target;
    if (editingEnd) {
      final startDt = _draft.startDateTime;
      target = _draft.endMinutes ??
          firstAvailableActivityTimeSlot(
            day: activeDay,
            minDateTime: startDt?.add(minActivityGap),
            maxDateTime: startDt?.add(maxActivitySpan),
          );
    } else {
      target = _draft.startMinutes ??
          firstAvailableActivityTimeSlot(
            day: activeDay,
            minDateTime: _isSameDay(activeDay, today) ? now : null,
          );
    }
    if (target != null) _scrollToMinutes(target);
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
    final now = _now;
    final today = DateTime(now.year, now.month, now.day);
    final activeDay = _selectedDay ?? _minDay;

    DateTime? minDt;
    DateTime? maxDt;
    if (_editingEnd && _draft.startDateTime != null) {
      minDt = _draft.startDateTime!.add(minActivityGap);
      maxDt = _draft.startDateTime!.add(maxActivitySpan);
    } else if (!_editingEnd) {
      minDt = now;
    }

    final slotExtent = _timeSlotExtent(context);
    final activeDayStart = DateTime(activeDay.year, activeDay.month, activeDay.day);

    final startDt = _draft.startDateTime;
    final endDt = _draft.endDateTime;
    final rangeError =
        (startDt != null && endDt != null && !endDt.isAfter(startDt))
            ? 'End time must be after start time'
            : (startDt != null &&
                    endDt != null &&
                    endDt.difference(startDt) > maxActivitySpan)
                ? 'An activity can run for at most 30 days'
                : null;

    return Column(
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
                onTap: () => _switchTab(editingEnd: false),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SegmentBox(
                label: 'End',
                value: _formatPart(_draft.endDate, _draft.endMinutes),
                selected: _editingEnd,
                onTap: () => _switchTab(editingEnd: true),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // Interactive month calendar with continuous range strip & drag support.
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
              _CalendarRangeGrid(
                visibleMonth: _visibleMonth,
                today: today,
                minDay: _minDay,
                maxDay: _maxDay,
                startDate: _draft.startDate,
                endDate: _draft.endDate,
                editingEnd: _editingEnd,
                onDayTap: _selectDay,
                onRangeDragUpdate: _onRangeDragUpdate,
                onRangeDragEnd: _onRangeDragEnd,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 15-minute time slot chips (O(1) itemExtent horizontal scroll).
        Text(
          _editingEnd
              ? 'End time (15-min intervals)'
              : 'Start time (15-min intervals)',
          style: MeetifyyFonts.interStyle(
            size: 12.5,
            weight: FontWeight.w600,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: RepaintBoundary(
            child: ListView.builder(
              controller: _timeScrollCtrl,
              scrollDirection: Axis.horizontal,
              addAutomaticKeepAlives: false,
              itemCount: _slotCount15m,
              itemExtent: slotExtent,
              itemBuilder: (context, index) {
                final minutes = index * activityTimeSlotMinutes;
                final label = _slotLabels15m[index];
                final slotDt = DateTime(
                  activeDayStart.year,
                  activeDayStart.month,
                  activeDayStart.day,
                  minutes ~/ 60,
                  minutes % 60,
                );
                final disabled = (minDt != null && slotDt.isBefore(minDt)) ||
                    (maxDt != null && slotDt.isAfter(maxDt));
                final selected = _selectedMinutes == minutes;
                return Padding(
                  padding: const EdgeInsets.only(right: _timeChipGap),
                  child: Pressable(
                    onTap: disabled ? null : () => _selectMinutes(minutes),
                    semanticLabel: label,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: selected
                            ? colors.primary
                            : (disabled
                                ? colors.bgSoft.withValues(alpha: 0.45)
                                : colors.bgSoft),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected
                              ? colors.primary
                              : (disabled
                                  ? colors.borderLight.withValues(alpha: 0.45)
                                  : colors.borderLight),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          style: MeetifyyFonts.interStyle(
                            size: 12.8,
                            weight: FontWeight.w600,
                            color: selected
                                ? const Color(0xFFFFFFFF)
                                : (disabled
                                    ? colors.textMain.withValues(alpha: 0.35)
                                    : colors.textMain),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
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
                onPressed: () => DragSheet.of(context).close(
                  const ActivityDateRangeDraft(),
                ),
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
    );
  }
}

enum _CalendarDragMode { rangeFromAnchor, dragEnd, dragStart }

/// Optimized 7-column month calendar with a GPU-painted continuous range strip
/// and 120 Hz smooth drag selection across cells and week rows.
class _CalendarRangeGrid extends StatefulWidget {
  const _CalendarRangeGrid({
    required this.visibleMonth,
    required this.today,
    required this.minDay,
    required this.maxDay,
    required this.startDate,
    required this.endDate,
    required this.editingEnd,
    required this.onDayTap,
    required this.onRangeDragUpdate,
    required this.onRangeDragEnd,
  });

  final DateTime visibleMonth;
  final DateTime today;
  final DateTime minDay;
  final DateTime maxDay;
  final DateTime? startDate;
  final DateTime? endDate;
  final bool editingEnd;
  final ValueChanged<DateTime> onDayTap;
  final void Function(DateTime start, DateTime end) onRangeDragUpdate;
  final VoidCallback onRangeDragEnd;

  @override
  State<_CalendarRangeGrid> createState() => _CalendarRangeGridState();
}

class _CalendarRangeGridState extends State<_CalendarRangeGrid>
    with SingleTickerProviderStateMixin {
  static const double _rowHeight = 40;
  static const double _rowGap = 4;
  static const double _rowStride = _rowHeight + _rowGap;

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
    value: 1,
  );

  bool _hasRange = false;
  bool _hasStartCap = false;
  bool _hasEndCap = false;
  double _fromStart = 0;
  double _toStart = 0;
  double _fromEnd = 0;
  double _toEnd = 0;

  double _gridWidth = 0;
  bool _dragging = false;
  _CalendarDragMode _dragMode = _CalendarDragMode.rangeFromAnchor;
  DateTime? _dragAnchor;
  DateTime? _lastDragStart;
  DateTime? _lastDragEnd;

  int get _daysInMonth =>
      DateTime(widget.visibleMonth.year, widget.visibleMonth.month + 1, 0).day;

  int get _firstWeekday =>
      DateTime(widget.visibleMonth.year, widget.visibleMonth.month, 1).weekday %
      7;

  int get _rowCount => (_firstWeekday + _daysInMonth + 6) ~/ 7;

  @override
  void initState() {
    super.initState();
    _syncRangeTargets(animate: false);
  }

  @override
  void didUpdateWidget(_CalendarRangeGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    final monthChanged = oldWidget.visibleMonth != widget.visibleMonth;
    final rangeChanged = oldWidget.startDate != widget.startDate ||
        oldWidget.endDate != widget.endDate;
    if (monthChanged) {
      _syncRangeTargets(animate: false);
    } else if (rangeChanged) {
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      _syncRangeTargets(animate: !reduceMotion);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  ({
    bool hasRange,
    bool hasStartCap,
    bool hasEndCap,
    double startCell,
    double endCell,
  }) _resolveTargets() {
    final firstCell = _firstWeekday;
    final lastCell = firstCell + _daysInMonth - 1;
    final monthFirst =
        DateTime(widget.visibleMonth.year, widget.visibleMonth.month, 1);
    final monthLast = DateTime(
      widget.visibleMonth.year,
      widget.visibleMonth.month,
      _daysInMonth,
    );

    final s = widget.startDate;
    final e = widget.endDate;

    if (s == null && e == null) {
      return (
        hasRange: false,
        hasStartCap: false,
        hasEndCap: false,
        startCell: 0,
        endCell: 0,
      );
    }

    if (s == null || e == null) {
      final single = (s ?? e)!;
      if (single.isBefore(monthFirst) || single.isAfter(monthLast)) {
        return (
          hasRange: false,
          hasStartCap: false,
          hasEndCap: false,
          startCell: 0,
          endCell: 0,
        );
      }
      final idx = (firstCell + single.day - 1).toDouble();
      return (
        hasRange: true,
        hasStartCap: true,
        hasEndCap: true,
        startCell: idx,
        endCell: idx,
      );
    }

    final rangeStart = s.isAfter(e) ? e : s;
    final rangeEnd = s.isAfter(e) ? s : e;

    if (rangeEnd.isBefore(monthFirst) || rangeStart.isAfter(monthLast)) {
      return (
        hasRange: false,
        hasStartCap: false,
        hasEndCap: false,
        startCell: 0,
        endCell: 0,
      );
    }

    final hasStartCap = !rangeStart.isBefore(monthFirst);
    final hasEndCap = !rangeEnd.isAfter(monthLast);
    final startCell = hasStartCap
        ? (firstCell + rangeStart.day - 1).toDouble()
        : firstCell.toDouble();
    final endCell = hasEndCap
        ? (firstCell + rangeEnd.day - 1).toDouble()
        : lastCell.toDouble();

    return (
      hasRange: true,
      hasStartCap: hasStartCap,
      hasEndCap: hasEndCap,
      startCell: startCell,
      endCell: endCell,
    );
  }

  void _syncRangeTargets({required bool animate}) {
    final prevHadRange = _hasRange;
    final eased = Curves.easeOutCubic.transform(_anim.value);
    final curStart = lerpDouble(_fromStart, _toStart, eased) ?? _toStart;
    final curEnd = lerpDouble(_fromEnd, _toEnd, eased) ?? _toEnd;

    final next = _resolveTargets();
    _hasRange = next.hasRange;
    _hasStartCap = next.hasStartCap;
    _hasEndCap = next.hasEndCap;

    if (!animate || !prevHadRange || !next.hasRange) {
      _fromStart = _toStart = next.startCell;
      _fromEnd = _toEnd = next.endCell;
      _anim.value = 1;
      return;
    }

    _fromStart = curStart;
    _fromEnd = curEnd;
    _toStart = next.startCell;
    _toEnd = next.endCell;
    _anim.duration = _dragging
        ? const Duration(milliseconds: 90)
        : const Duration(milliseconds: 170);
    unawaited(_anim.forward(from: 0));
  }

  DateTime? _dayAtLocalPosition(Offset local, {required bool clamp}) {
    if (_gridWidth <= 0) return null;
    final colWidth = _gridWidth / 7.0;
    final maxRow = _rowCount - 1;
    var col = (local.dx / colWidth).floor();
    var row = (local.dy / _rowStride).floor();

    if (clamp) {
      col = col.clamp(0, 6);
      row = row.clamp(0, maxRow);
    } else {
      if (col < 0 || col > 6 || row < 0 || row > maxRow) return null;
    }

    var cellIndex = row * 7 + col;
    final firstCell = _firstWeekday;
    final lastCell = firstCell + _daysInMonth - 1;
    if (clamp) {
      cellIndex = cellIndex.clamp(firstCell, lastCell);
    } else if (cellIndex < firstCell || cellIndex > lastCell) {
      return null;
    }

    final dayNum = cellIndex - firstCell + 1;
    return DateTime(
      widget.visibleMonth.year,
      widget.visibleMonth.month,
      dayNum,
    );
  }

  bool _isDayDisabled(DateTime dt) =>
      dt.isBefore(widget.minDay) || dt.isAfter(widget.maxDay);

  bool _canStartPointer(Offset local) {
    final day = _dayAtLocalPosition(local, clamp: false);
    if (day == null) return false;
    return !_isDayDisabled(day);
  }

  void _handleTap(Offset local) {
    final day = _dayAtLocalPosition(local, clamp: false);
    if (day == null || _isDayDisabled(day)) return;
    widget.onDayTap(day);
  }

  void _handleDragStart(Offset downLocal, Offset currentLocal) {
    final downDay = _dayAtLocalPosition(downLocal, clamp: false);
    if (downDay == null || _isDayDisabled(downDay)) return;

    final s = widget.startDate;
    final e = widget.endDate;
    _dragging = true;
    _lastDragStart = s;
    _lastDragEnd = e;

    if (widget.editingEnd && s != null) {
      _dragMode = _CalendarDragMode.dragEnd;
      _dragAnchor = s;
    } else if (s != null && e != null && !_isSameDay(s, e)) {
      if (_isSameDay(downDay, e)) {
        _dragMode = _CalendarDragMode.dragEnd;
        _dragAnchor = s;
      } else if (_isSameDay(downDay, s)) {
        _dragMode = _CalendarDragMode.dragStart;
        _dragAnchor = e;
      } else {
        _dragMode = _CalendarDragMode.rangeFromAnchor;
        _dragAnchor = downDay;
      }
    } else {
      _dragMode = _CalendarDragMode.rangeFromAnchor;
      _dragAnchor = downDay;
    }

    _handleDragMove(currentLocal);
  }

  void _handleDragMove(Offset local) {
    if (!_dragging || _dragAnchor == null) return;
    final hovered = _dayAtLocalPosition(local, clamp: true);
    if (hovered == null) return;

    final anchor = _dragAnchor!;
    final earliestStart = widget.today;
    final latestStart =
        widget.today.add(const Duration(days: maxActivityStartHorizonDays));

    DateTime nextStart;
    DateTime nextEnd;

    switch (_dragMode) {
      case _CalendarDragMode.dragEnd:
        final maxEnd = anchor.add(maxActivitySpan);
        final clamped = hovered.isBefore(anchor)
            ? anchor
            : (hovered.isAfter(maxEnd) ? maxEnd : hovered);
        nextStart = anchor;
        nextEnd = clamped;
      case _CalendarDragMode.dragStart:
        if (hovered.isAfter(anchor)) {
          final maxEnd = anchor.add(maxActivitySpan);
          nextStart = anchor;
          nextEnd = hovered.isAfter(maxEnd) ? maxEnd : hovered;
        } else {
          final minAllowed = anchor.subtract(maxActivitySpan);
          final floor =
              minAllowed.isBefore(earliestStart) ? earliestStart : minAllowed;
          nextStart = hovered.isBefore(floor) ? floor : hovered;
          nextEnd = anchor;
        }
      case _CalendarDragMode.rangeFromAnchor:
        var clamped = hovered;
        if (clamped.isBefore(earliestStart)) clamped = earliestStart;
        if (clamped.isAfter(latestStart)) clamped = latestStart;
        if (clamped.isBefore(anchor)) {
          final minAllowed = anchor.subtract(maxActivitySpan);
          final floor =
              minAllowed.isBefore(earliestStart) ? earliestStart : minAllowed;
          nextStart = clamped.isBefore(floor) ? floor : clamped;
          nextEnd = anchor;
        } else {
          final maxEnd = anchor.add(maxActivitySpan);
          nextStart = anchor;
          nextEnd = clamped.isAfter(maxEnd) ? maxEnd : clamped;
        }
    }

    if (_isSameDay(nextStart, _lastDragStart) &&
        _isSameDay(nextEnd, _lastDragEnd)) {
      return;
    }

    _lastDragStart = nextStart;
    _lastDragEnd = nextEnd;
    unawaited(HapticFeedback.selectionClick());
    widget.onRangeDragUpdate(nextStart, nextEnd);
  }

  void _handleDragEnd() {
    if (!_dragging) return;
    _dragging = false;
    _dragAnchor = null;
    widget.onRangeDragEnd();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final firstWeekday = _firstWeekday;
    final daysInMonth = _daysInMonth;
    final rowCount = _rowCount;
    final totalHeight = rowCount * _rowHeight + (rowCount - 1) * _rowGap;

    final start = widget.startDate;
    final end = widget.endDate;
    final rangeMin = (start != null && end != null && start.isAfter(end))
        ? end
        : start;
    final rangeMax = (start != null && end != null && start.isAfter(end))
        ? start
        : end;

    final todayInMonth = widget.today.year == widget.visibleMonth.year &&
        widget.today.month == widget.visibleMonth.month;
    final todayCell =
        todayInMonth ? firstWeekday + widget.today.day - 1 : null;

    return DragSheetNoDrag(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _gridWidth = constraints.maxWidth;
          return SizedBox(
            width: _gridWidth,
            height: totalHeight,
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                _CalendarRangeGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        _CalendarRangeGestureRecognizer>(
                  () => _CalendarRangeGestureRecognizer(debugOwner: this),
                  (_CalendarRangeGestureRecognizer instance) {
                    instance
                      ..resolveLocal = (global) {
                        final ro = context.findRenderObject();
                        if (ro is RenderBox && ro.hasSize) {
                          return ro.globalToLocal(global);
                        }
                        return Offset.zero;
                      }
                      ..canStart = _canStartPointer
                      ..onTap = _handleTap
                      ..onDragStart = _handleDragStart
                      ..onDragUpdate = _handleDragMove
                      ..onDragEnd = _handleDragEnd;
                  },
                ),
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Layer 1: GPU-painted continuous strip + animated endpoint caps.
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _CalendarRangePainter(
                        animation: _anim,
                        hasRange: _hasRange,
                        hasStartCap: _hasStartCap,
                        hasEndCap: _hasEndCap,
                        fromStart: _fromStart,
                        toStart: _toStart,
                        fromEnd: _fromEnd,
                        toEnd: _toEnd,
                        firstCell: firstWeekday,
                        lastCell: firstWeekday + daysInMonth - 1,
                        todayCell: todayCell,
                        rowHeight: _rowHeight,
                        rowGap: _rowGap,
                        primary: colors.primary,
                        isDark: colors.isDark,
                      ),
                    ),
                  ),
                  // Layer 2: Lightweight static day number rows (passive;
                  // RawGestureDetector above owns tap + 2D drag gestures).
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var r = 0; r < rowCount; r++) ...[
                        if (r > 0) const SizedBox(height: _rowGap),
                        SizedBox(
                          height: _rowHeight,
                          child: Row(
                            children: [
                              for (var c = 0; c < 7; c++)
                                Expanded(
                                  child: _buildDayCell(
                                    cellIndex: r * 7 + c,
                                    firstWeekday: firstWeekday,
                                    daysInMonth: daysInMonth,
                                    rangeMin: rangeMin,
                                    rangeMax: rangeMax,
                                    colors: colors,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDayCell({
    required int cellIndex,
    required int firstWeekday,
    required int daysInMonth,
    required DateTime? rangeMin,
    required DateTime? rangeMax,
    required MeetifyyColors colors,
  }) {
    if (cellIndex < firstWeekday || cellIndex >= firstWeekday + daysInMonth) {
      return const SizedBox.shrink();
    }
    final dayNum = cellIndex - firstWeekday + 1;
    final dt = DateTime(
      widget.visibleMonth.year,
      widget.visibleMonth.month,
      dayNum,
    );
    final disabled = _isDayDisabled(dt);
    final isStart = _isSameDay(dt, rangeMin);
    final isEnd = _isSameDay(dt, rangeMax);
    final isEndpoint = isStart || isEnd;
    final isInRange = !isEndpoint &&
        rangeMin != null &&
        rangeMax != null &&
        dt.isAfter(rangeMin) &&
        dt.isBefore(rangeMax);

    final Color textColor;
    final FontWeight weight;
    if (isEndpoint) {
      textColor = const Color(0xFFFFFFFF);
      weight = FontWeight.w700;
    } else if (isInRange) {
      textColor =
          colors.isDark ? const Color(0xFFFFFFFF) : colors.primaryHover;
      weight = FontWeight.w600;
    } else if (disabled) {
      textColor = colors.textLight.withValues(alpha: 0.4);
      weight = FontWeight.w500;
    } else {
      textColor = colors.textMain;
      weight = FontWeight.w500;
    }

    return Semantics(
      label: '${_monthNames[dt.month - 1]} $dayNum, ${dt.year}',
      selected: isEndpoint,
      enabled: !disabled,
      child: Center(
        child: Text(
          '$dayNum',
          style: MeetifyyFonts.interStyle(
            size: 13,
            weight: weight,
            color: textColor,
          ),
        ),
      ),
    );
  }
}

class _CalendarRangePainter extends CustomPainter {
  _CalendarRangePainter({
    required this.animation,
    required this.hasRange,
    required this.hasStartCap,
    required this.hasEndCap,
    required this.fromStart,
    required this.toStart,
    required this.fromEnd,
    required this.toEnd,
    required this.firstCell,
    required this.lastCell,
    required this.todayCell,
    required this.rowHeight,
    required this.rowGap,
    required this.primary,
    required this.isDark,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final bool hasRange;
  final bool hasStartCap;
  final bool hasEndCap;
  final double fromStart;
  final double toStart;
  final double fromEnd;
  final double toEnd;
  final int firstCell;
  final int lastCell;
  final int? todayCell;
  final double rowHeight;
  final double rowGap;
  final Color primary;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final colWidth = size.width / 7.0;
    final rowStride = rowHeight + rowGap;
    final circleR = math.min(colWidth, rowHeight) * 0.44;
    final stripTopOffset = (rowHeight - circleR * 2) * 0.5;

    final t = Curves.easeOutCubic.transform(animation.value);
    final rawS = lerpDouble(fromStart, toStart, t) ?? toStart;
    final rawE = lerpDouble(fromEnd, toEnd, t) ?? toEnd;
    final s = math.min(rawS, rawE);
    final e = math.max(rawS, rawE);

    // Subtle ring for today when it is not covered by an endpoint circle.
    if (todayCell != null) {
      final isTodayEndpoint = hasRange &&
          ((hasStartCap && (s - todayCell!).abs() < 0.25) ||
              (hasEndCap && (e - todayCell!).abs() < 0.25));
      if (!isTodayEndpoint) {
        final r = todayCell! ~/ 7;
        final c = todayCell! % 7;
        final center = Offset(
          (c + 0.5) * colWidth,
          r * rowStride + rowHeight * 0.5,
        );
        canvas.drawCircle(
          center,
          circleR - 0.75,
          Paint()
            ..color = (isDark ? const Color(0xFF3B82F6) : primary)
                .withValues(alpha: isDark ? 0.65 : 0.38)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }

    if (!hasRange) return;

    // 1. Continuous colored range strip across every spanned week row.
    if (e - s > 0.001 || !hasStartCap || !hasEndCap) {
      final stripPaint = Paint()
        ..color = (isDark ? const Color(0xFF3B82F6) : primary)
            .withValues(alpha: isDark ? 0.24 : 0.18)
        ..style = PaintingStyle.fill;

      final firstRow = math.max(firstCell ~/ 7, s.floor() ~/ 7);
      final lastRow = math.min(lastCell ~/ 7, e.ceil() ~/ 7);

      for (var r = firstRow; r <= lastRow; r++) {
        final rowFirst = math.max(r * 7, firstCell);
        final rowLast = math.min(r * 7 + 6, lastCell);
        if (rowFirst > rowLast) continue;

        final double leftX;
        final double rightX;
        final double leftRadius;
        final double rightRadius;

        if (s > rowLast + 0.5 || e < rowFirst - 0.5) continue;

        // Compute left edge of this row's strip.
        if (s <= rowFirst - 0.5) {
          leftX = (rowFirst - r * 7) * colWidth;
          leftRadius = circleR;
        } else if (s < rowFirst) {
          // Smooth row-wrap entry from left edge into first cell.
          final p = (s - (rowFirst - 0.5)) * 2.0; // 0..1
          final startEdge = (rowFirst - r * 7) * colWidth;
          final capLeft = ((rowFirst - r * 7) + 0.5) * colWidth - circleR;
          leftX = lerpDouble(startEdge, capLeft, p)!;
          leftRadius = circleR;
        } else if (s > rowLast) {
          // Smooth row-wrap exit from last cell to right edge.
          final p = (s - rowLast) * 2.0; // 0..1
          final capLeft = ((rowLast - r * 7) + 0.5) * colWidth - circleR;
          final endEdge = (rowLast - r * 7 + 1) * colWidth;
          leftX = lerpDouble(capLeft, endEdge, p)!;
          leftRadius = circleR;
        } else {
          final colPos = s - r * 7;
          if (hasStartCap) {
            leftX = (colPos + 0.5) * colWidth - circleR;
          } else {
            leftX = colPos * colWidth;
          }
          leftRadius = circleR;
        }

        // Compute right edge of this row's strip.
        if (e >= rowLast + 0.5) {
          rightX = (rowLast - r * 7 + 1) * colWidth;
          rightRadius = circleR;
        } else if (e > rowLast) {
          // Smooth row-wrap exit from last cell to right edge.
          final p = (e - rowLast) * 2.0; // 0..1
          final capRight = ((rowLast - r * 7) + 0.5) * colWidth + circleR;
          final endEdge = (rowLast - r * 7 + 1) * colWidth;
          rightX = lerpDouble(capRight, endEdge, p)!;
          rightRadius = circleR;
        } else if (e < rowFirst) {
          // Smooth row-wrap entry from left edge into first cell.
          final p = (e - (rowFirst - 0.5)) * 2.0; // 0..1
          final startEdge = (rowFirst - r * 7) * colWidth;
          final capRight = ((rowFirst - r * 7) + 0.5) * colWidth + circleR;
          rightX = lerpDouble(startEdge, capRight, p)!;
          rightRadius = circleR;
        } else {
          final colPos = e - r * 7;
          if (hasEndCap) {
            rightX = (colPos + 0.5) * colWidth + circleR;
          } else {
            rightX = (colPos + 1) * colWidth;
          }
          rightRadius = circleR;
        }

        if (rightX <= leftX + 0.5) continue;

        final top = r * rowStride + stripTopOffset;
        final rect = Rect.fromLTRB(leftX, top, rightX, top + circleR * 2);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect,
            topLeft: Radius.circular(leftRadius),
            bottomLeft: Radius.circular(leftRadius),
            topRight: Radius.circular(rightRadius),
            bottomRight: Radius.circular(rightRadius),
          ),
          stripPaint,
        );
      }
    }

    // 2. Crisp filled circles for Start and End endpoints.
    final capPaint = Paint()
      ..color = primary
      ..style = PaintingStyle.fill;

    Offset centerForCell(double pos) {
      final clamped = pos.clamp(firstCell.toDouble(), lastCell.toDouble());
      final nearestRow = clamped.round() ~/ 7;
      final minCol = nearestRow * 7;
      final maxCol = minCol + 6;
      final colInRow = (clamped.clamp(minCol.toDouble(), maxCol.toDouble())) -
          minCol;
      return Offset(
        (colInRow + 0.5) * colWidth,
        nearestRow * rowStride + rowHeight * 0.5,
      );
    }

    if (hasStartCap) {
      canvas.drawCircle(centerForCell(s), circleR, capPaint);
    }
    if (hasEndCap && (!hasStartCap || (e - s) > 0.001)) {
      canvas.drawCircle(centerForCell(e), circleR, capPaint);
    }
  }

  @override
  bool shouldRepaint(_CalendarRangePainter old) =>
      old.hasRange != hasRange ||
      old.hasStartCap != hasStartCap ||
      old.hasEndCap != hasEndCap ||
      old.fromStart != fromStart ||
      old.toStart != toStart ||
      old.fromEnd != fromEnd ||
      old.toEnd != toEnd ||
      old.firstCell != firstCell ||
      old.lastCell != lastCell ||
      old.todayCell != todayCell ||
      old.primary != primary ||
      old.isDark != isDark;
}

/// Lightweight 2D tap + drag recognizer for the calendar grid.
/// Claims movement immediately after 6 px in any direction so smooth horizontal
/// and cross-week vertical drags never lose to parent scrollables.
class _CalendarRangeGestureRecognizer extends OneSequenceGestureRecognizer {
  _CalendarRangeGestureRecognizer({super.debugOwner});

  Offset Function(Offset global)? resolveLocal;
  bool Function(Offset local)? canStart;
  ValueChanged<Offset>? onTap;
  void Function(Offset downLocal, Offset currentLocal)? onDragStart;
  ValueChanged<Offset>? onDragUpdate;
  VoidCallback? onDragEnd;

  static const double _dragThreshold = 6.0;

  int? _pointer;
  Offset _downGlobal = Offset.zero;
  Offset _downLocal = Offset.zero;
  bool _dragging = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_pointer != null) return;
    final local = resolveLocal?.call(event.position) ?? Offset.zero;
    if (!(canStart?.call(local) ?? false)) return;
    _pointer = event.pointer;
    _downGlobal = event.position;
    _downLocal = local;
    _dragging = false;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      final local = resolveLocal?.call(event.position) ?? Offset.zero;
      if (!_dragging) {
        if ((event.position - _downGlobal).distance >= _dragThreshold) {
          _dragging = true;
          resolve(GestureDisposition.accepted);
          onDragStart?.call(_downLocal, local);
        }
      } else {
        onDragUpdate?.call(local);
      }
    } else if (event is PointerUpEvent) {
      final wasDragging = _dragging;
      final downLocal = _downLocal;
      _dragging = false;
      resolve(GestureDisposition.accepted);
      stopTrackingPointer(event.pointer);
      if (wasDragging) {
        onDragEnd?.call();
      } else {
        onTap?.call(downLocal);
      }
    } else if (event is PointerCancelEvent) {
      final wasDragging = _dragging;
      _dragging = false;
      resolve(GestureDisposition.rejected);
      stopTrackingPointer(event.pointer);
      if (wasDragging) onDragEnd?.call();
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer && _dragging) {
      _dragging = false;
      onDragEnd?.call();
    }
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    _dragging = false;
  }

  @override
  String get debugDescription => 'calendar range gesture';
}

bool _isSameDay(DateTime? a, DateTime? b) =>
    a != null && b != null && a.year == b.year && a.month == b.month && a.day == b.day;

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
          color: selected ? colors.primarySoft : colors.bgSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colors.primaryInk : colors.borderLight,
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
                color: selected ? colors.primaryInk : colors.textMuted,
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
