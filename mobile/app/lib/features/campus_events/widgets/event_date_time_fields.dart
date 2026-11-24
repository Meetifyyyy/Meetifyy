import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/event_date_time.dart';

/// "When" card containing the `Single day | Multi-day` segmented switch,
/// Date/Time chips opening native `DragSheet` month calendar & 15-min slot
/// pickers, and live `whenSummary` (`EventDateTimeFields.jsx`).
class EventDateTimeFields extends StatelessWidget {
  const EventDateTimeFields({
    super.key,
    required this.multiDay,
    required this.startDate,
    required this.startTime,
    required this.endDate,
    required this.endTime,
    required this.minDateIso,
    required this.onMultiDayChanged,
    required this.onStartDateChanged,
    required this.onStartTimeChanged,
    required this.onEndDateChanged,
    required this.onEndTimeChanged,
  });

  final bool multiDay;
  final String startDate;
  final String startTime;
  final String endDate;
  final String endTime;
  final String minDateIso;
  final ValueChanged<bool> onMultiDayChanged;
  final ValueChanged<String> onStartDateChanged;
  final ValueChanged<String> onStartTimeChanged;
  final ValueChanged<String> onEndDateChanged;
  final ValueChanged<String> onEndTimeChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final summary = buildWhenSummary(
      multiDay: multiDay,
      startDate: startDate,
      startTime: startTime,
      endDate: endDate,
      endTime: endTime,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.04)
            : colors.bgSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A Wrap: with large text the Single day / Multi-day toggle moves
          // under the label instead of running off the card (D-099).
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              Text(
                'When',
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: colors.isDark
                      ? const Color.fromRGBO(255, 255, 255, 0.08)
                      : colors.bgWhite,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.borderLight),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SegmentChip(
                      label: 'Single day',
                      selected: !multiDay,
                      onTap: () => onMultiDayChanged(false),
                    ),
                    _SegmentChip(
                      label: 'Multi-day',
                      selected: multiDay,
                      onTap: () => onMultiDayChanged(true),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!multiDay) ...[
            _PickerTriggerField(
              label: 'Date',
              icon: MeetifyyIcons.calendar,
              display: startDate.isEmpty ? 'Select date' : formatDateLabel(startDate),
              isEmpty: startDate.isEmpty,
              onTap: () => unawaited(
                _pickDate(
                  context,
                  title: 'Event date',
                  value: startDate,
                  minDateIso: minDateIso,
                  onPick: onStartDateChanged,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _PickerTriggerField(
                    label: 'Start',
                    icon: MeetifyyIcons.clock,
                    display: startTime.isEmpty
                        ? 'Select time'
                        : formatTime12(startTime),
                    isEmpty: startTime.isEmpty,
                    onTap: () => unawaited(
                      _pickTime(
                        context,
                        title: 'Start time',
                        value: startTime,
                        onPick: onStartTimeChanged,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PickerTriggerField(
                    label: 'End',
                    icon: MeetifyyIcons.clock,
                    display:
                        endTime.isEmpty ? 'Select time' : formatTime12(endTime),
                    isEmpty: endTime.isEmpty,
                    onTap: () => unawaited(
                      _pickTime(
                        context,
                        title: 'End time',
                        value: endTime,
                        referenceStartMinutes: timeToMinutes(startTime),
                        sameDay: true,
                        onPick: onEndTimeChanged,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: _PickerTriggerField(
                    label: 'Start date',
                    icon: MeetifyyIcons.calendar,
                    display: startDate.isEmpty
                        ? 'Select date'
                        : formatDateLabel(startDate),
                    isEmpty: startDate.isEmpty,
                    onTap: () => unawaited(
                      _pickDate(
                        context,
                        title: 'Start date',
                        value: startDate,
                        minDateIso: minDateIso,
                        onPick: onStartDateChanged,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PickerTriggerField(
                    label: 'Start time',
                    icon: MeetifyyIcons.clock,
                    display: startTime.isEmpty
                        ? 'Select time'
                        : formatTime12(startTime),
                    isEmpty: startTime.isEmpty,
                    onTap: () => unawaited(
                      _pickTime(
                        context,
                        title: 'Start time',
                        value: startTime,
                        onPick: onStartTimeChanged,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _PickerTriggerField(
                    label: 'End date',
                    icon: MeetifyyIcons.calendar,
                    display: endDate.isEmpty
                        ? 'Select date'
                        : formatDateLabel(endDate),
                    isEmpty: endDate.isEmpty,
                    onTap: () => unawaited(
                      _pickDate(
                        context,
                        title: 'End date',
                        value: endDate,
                        minDateIso: startDate.isNotEmpty ? startDate : minDateIso,
                        onPick: onEndDateChanged,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PickerTriggerField(
                    label: 'End time',
                    icon: MeetifyyIcons.clock,
                    display:
                        endTime.isEmpty ? 'Select time' : formatTime12(endTime),
                    isEmpty: endTime.isEmpty,
                    onTap: () => unawaited(
                      _pickTime(
                        context,
                        title: 'End time',
                        value: endTime,
                        referenceStartMinutes: timeToMinutes(startTime),
                        sameDay: endDate.isNotEmpty && endDate == startDate,
                        onPick: onEndTimeChanged,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (summary != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: summary.tone == WhenSummaryTone.warning
                    ? const Color.fromRGBO(245, 158, 11, 0.14)
                    : colors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                summary.text,
                style: MeetifyyFonts.interStyle(
                  size: 12.6,
                  weight: FontWeight.w500,
                  height: 1.35,
                  color: summary.tone == WhenSummaryTone.warning
                      ? const Color(0xFFD97706)
                      : colors.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickDate(
    BuildContext context, {
    required String title,
    required String value,
    required String minDateIso,
    required ValueChanged<String> onPick,
  }) async {
    final picked = await showDragSheet<String>(
      context: context,
      semanticLabel: title,
      style: const DragSheetStyle(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
        bottomPadding: 16,
      ),
      builder: (sheetCtx) => _MonthCalendarSheet(
        title: title,
        initialIso: value,
        minDateIso: minDateIso,
      ),
    );
    if (picked != null) onPick(picked);
  }

  Future<void> _pickTime(
    BuildContext context, {
    required String title,
    required String value,
    int? referenceStartMinutes,
    bool sameDay = false,
    required ValueChanged<String> onPick,
  }) async {
    final picked = await showDragSheet<String>(
      context: context,
      semanticLabel: title,
      style: const DragSheetStyle(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
        bottomPadding: 16,
      ),
      builder: (sheetCtx) => _TimeSlotPickerSheet(
        title: title,
        initialValue: value,
        referenceStartMinutes: referenceStartMinutes,
        sameDay: sameDay,
      ),
    );
    if (picked != null) onPick(picked);
  }
}

class _SegmentChip extends StatelessWidget {
  const _SegmentChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? colors.primary : const Color(0x00000000),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: 12,
            weight: FontWeight.w600,
            color: selected ? const Color(0xFFFFFFFF) : colors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _PickerTriggerField extends StatelessWidget {
  const _PickerTriggerField({
    required this.label,
    required this.icon,
    required this.display,
    required this.isEmpty,
    required this.onTap,
  });

  final String label;
  final IconPathData icon;
  final String display;
  final bool isEmpty;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: 11.8,
            weight: FontWeight.w600,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 5),
        Pressable(
          onTap: onTap,
          semanticLabel: '$label: $display',
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: colors.isDark
                  ? const Color.fromRGBO(255, 255, 255, 0.08)
                  : colors.bgWhite,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                MeetifyyIcon(icon, size: 15, color: colors.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    display,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 13.6,
                      weight: isEmpty ? FontWeight.w400 : FontWeight.w500,
                      color: isEmpty ? colors.textMuted : colors.textMain,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MonthCalendarSheet extends StatefulWidget {
  const _MonthCalendarSheet({
    required this.title,
    required this.initialIso,
    required this.minDateIso,
  });

  final String title;
  final String initialIso;
  final String minDateIso;

  @override
  State<_MonthCalendarSheet> createState() => _MonthCalendarSheetState();
}

class _MonthCalendarSheetState extends State<_MonthCalendarSheet> {
  static const _monthNames = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static const _weekHeaders = <String>['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

  late DateTime _month;

  @override
  void initState() {
    super.initState();
    final initial =
        parseIsoDateString(widget.initialIso) ??
        parseIsoDateString(widget.minDateIso) ??
        DateTime.now();
    _month = DateTime(initial.year, initial.month, 1);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selectedDate = parseIsoDateString(widget.initialIso);
    final minDate = parseIsoDateString(widget.minDateIso);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leadingBlanks = _month.weekday - 1;
    final totalCells = leadingBlanks + daysInMonth;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(
                  size: 17,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Pressable(
              onTap: () => setState(() {
                _month = DateTime(_month.year, _month.month - 1, 1);
              }),
              semanticLabel: 'Previous month',
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: MeetifyyIcon(
                  MeetifyyIcons.chevronLeft,
                  size: 18,
                  color: colors.textMain,
                ),
              ),
            ),
            Text(
              '${_monthNames[_month.month - 1]} ${_month.year}',
              style: MeetifyyFonts.interStyle(
                size: 14,
                weight: FontWeight.w600,
                color: colors.textMain,
              ),
            ),
            Pressable(
              onTap: () => setState(() {
                _month = DateTime(_month.year, _month.month + 1, 1);
              }),
              semanticLabel: 'Next month',
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: MeetifyyIcon(
                  MeetifyyIcons.chevronRight,
                  size: 18,
                  color: colors.textMain,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final h in _weekHeaders)
              Expanded(
                child: Center(
                  child: Text(
                    h,
                    style: MeetifyyFonts.interStyle(
                      size: 11.8,
                      weight: FontWeight.w600,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: totalCells,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
          ),
          itemBuilder: (context, index) {
            if (index < leadingBlanks) return const SizedBox.shrink();
            final day = index - leadingBlanks + 1;
            final date = DateTime(_month.year, _month.month, day);
            final disabled = minDate != null && date.isBefore(minDate);
            final selected = selectedDate != null &&
                selectedDate.year == date.year &&
                selectedDate.month == date.month &&
                selectedDate.day == date.day;
            return Pressable(
              onTap: disabled
                  ? null
                  : () => DragSheet.of(context).close(toIsoDateString(date)),
              enabled: !disabled,
              child: Container(
                decoration: BoxDecoration(
                  color: selected ? colors.primary : null,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  '$day',
                  style: MeetifyyFonts.interStyle(
                    size: 14,
                    weight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: disabled
                        ? colors.textMuted.withValues(alpha: 0.4)
                        : (selected ? const Color(0xFFFFFFFF) : colors.textMain),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _TimeSlotPickerSheet extends StatelessWidget {
  const _TimeSlotPickerSheet({
    required this.title,
    required this.initialValue,
    this.referenceStartMinutes,
    this.sameDay = false,
  });

  final String title;
  final String initialValue;
  final int? referenceStartMinutes;
  final bool sameDay;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: MeetifyyFonts.interStyle(
            size: 17,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 290,
          child: ListView.builder(
            itemCount: eventTimeSlots.length,
            itemBuilder: (context, index) {
              final slot = eventTimeSlots[index];
              final selected = slot.value == initialValue;
              final diff = (sameDay && referenceStartMinutes != null)
                  ? slot.minutes - referenceStartMinutes!
                  : null;
              final suffix = (diff != null && diff > 0)
                  ? ' · ${formatDurationLabel(diff)}'
                  : '';
              return Pressable(
                onTap: () => DragSheet.of(context).close(slot.value),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.primary.withValues(alpha: 0.12)
                        : null,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Text(
                        slot.label,
                        style: MeetifyyFonts.interStyle(
                          size: 15,
                          weight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? colors.primary : colors.textMain,
                        ),
                      ),
                      if (suffix.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          suffix,
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
