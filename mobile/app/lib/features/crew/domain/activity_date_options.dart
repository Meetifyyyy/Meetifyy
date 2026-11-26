import 'package:flutter/foundation.dart';

import 'crew_tabs.dart';

/// Activity date/time scheduling constraints (15-min intervals, 30-day max span).
const int activityTimeSlotMinutes = 15;
const Duration minActivityGap = Duration(minutes: 15);
const Duration maxActivitySpan = Duration(days: 30);
const int maxActivityStartHorizonDays = 365;
const int maxActivityTitleLength = 30;
const int maxActivityLocationLength = 100;
const int maxActivityDescriptionLength = 200;

@immutable
class ActivityDateRangeDraft {
  const ActivityDateRangeDraft({
    this.startDate,
    this.startMinutes,
    this.endDate,
    this.endMinutes,
  });

  final DateTime? startDate; // local year/month/day at 00:00
  final int? startMinutes; // 0..1425 in 15-min increments
  final DateTime? endDate;
  final int? endMinutes;

  bool get isEmpty =>
      startDate == null &&
      startMinutes == null &&
      endDate == null &&
      endMinutes == null;

  DateTime? get startDateTime {
    if (startDate == null || startMinutes == null) return null;
    return DateTime(
      startDate!.year,
      startDate!.month,
      startDate!.day,
      startMinutes! ~/ 60,
      startMinutes! % 60,
    );
  }

  DateTime? get endDateTime {
    if (endDate == null || endMinutes == null) return null;
    return DateTime(
      endDate!.year,
      endDate!.month,
      endDate!.day,
      endMinutes! ~/ 60,
      endMinutes! % 60,
    );
  }

  bool get isComplete => startDateTime != null && endDateTime != null;

  ActivityDateRangeDraft copyWith({
    Object? startDate = _sentinel,
    Object? startMinutes = _sentinel,
    Object? endDate = _sentinel,
    Object? endMinutes = _sentinel,
  }) =>
      ActivityDateRangeDraft(
        startDate: identical(startDate, _sentinel)
            ? this.startDate
            : startDate as DateTime?,
        startMinutes: identical(startMinutes, _sentinel)
            ? this.startMinutes
            : startMinutes as int?,
        endDate:
            identical(endDate, _sentinel) ? this.endDate : endDate as DateTime?,
        endMinutes: identical(endMinutes, _sentinel)
            ? this.endMinutes
            : endMinutes as int?,
      );

  /// Updates start day/time while preserving existing duration when possible
  /// (never inventing a missing half).
  ActivityDateRangeDraft withStart({
    DateTime? date,
    int? minutes,
  }) {
    final prevStart = startDateTime;
    final prevEnd = endDateTime;
    final nextStartDate = date != null ? _dayOnly(date) : startDate;
    final nextStartMin = minutes ?? startMinutes;

    var nextEndDate = endDate;
    var nextEndMin = endMinutes;

    if (nextStartDate != null && nextStartMin != null) {
      final newStart = DateTime(
        nextStartDate.year,
        nextStartDate.month,
        nextStartDate.day,
        nextStartMin ~/ 60,
        nextStartMin % 60,
      );
      if (prevStart != null && prevEnd != null && prevEnd.isAfter(prevStart)) {
        final prevDur = prevEnd.difference(prevStart);
        final clampedDur = prevDur > maxActivitySpan
            ? maxActivitySpan
            : (prevDur < minActivityGap ? const Duration(hours: 1) : prevDur);
        final shiftedEnd = newStart.add(clampedDur);
        nextEndDate = _dayOnly(shiftedEnd);
        nextEndMin = _roundDownSlot(shiftedEnd.hour * 60 + shiftedEnd.minute);
      } else if (nextEndDate != null && nextEndMin != null) {
        final curEnd = DateTime(
          nextEndDate.year,
          nextEndDate.month,
          nextEndDate.day,
          nextEndMin ~/ 60,
          nextEndMin % 60,
        );
        if (!curEnd.isAfter(newStart) ||
            curEnd.difference(newStart) > maxActivitySpan) {
          final fallbackEnd = newStart.add(const Duration(hours: 1));
          nextEndDate = _dayOnly(fallbackEnd);
          nextEndMin = _roundDownSlot(fallbackEnd.hour * 60 + fallbackEnd.minute);
        }
      }
    }

    return ActivityDateRangeDraft(
      startDate: nextStartDate,
      startMinutes: nextStartMin,
      endDate: nextEndDate,
      endMinutes: nextEndMin,
    );
  }

  ActivityDateRangeDraft withEnd({
    DateTime? date,
    int? minutes,
  }) {
    return ActivityDateRangeDraft(
      startDate: startDate,
      startMinutes: startMinutes,
      endDate: date != null ? _dayOnly(date) : endDate,
      endMinutes: minutes ?? endMinutes,
    );
  }

  String formattedSummary() {
    if (isEmpty) return 'Date & Time';
    final s = startDateTime;
    final e = endDateTime;
    if (s == null || e == null) return 'Select date & time';
    if (s.year != e.year) {
      return formatActivityDetailTime(s.toUtc(), e.toUtc());
    }
    return formatActivityCardTime(s.toUtc(), e.toUtc());
  }
}

/// First blocking reason matching `CreateActivityPage.jsx` validation order.
String? activityPublishBlockReason({
  required String title,
  required String location,
  required String description,
  required ActivityDateRangeDraft dateRange,
  DateTime? now,
}) {
  final cleanTitle = title.trim();
  if (cleanTitle.isEmpty) return 'Add a title to publish';
  if (cleanTitle.length > maxActivityTitleLength) {
    return 'Title must be 30 characters or less';
  }
  final cleanLocation = location.trim();
  if (cleanLocation.isEmpty) return 'Add a location to publish';
  if (cleanLocation.length > maxActivityLocationLength) {
    return 'Location must be 100 characters or less';
  }
  if (description.trim().length > 500) {
    return 'Description must be 500 characters or less';
  }
  final start = dateRange.startDateTime;
  final end = dateRange.endDateTime;
  if (start == null || end == null) return 'Choose a date and time';
  final current = now ?? DateTime.now();
  if (!start.isAfter(current.subtract(const Duration(minutes: 1)))) {
    return 'Start time has passed - pick a new time';
  }
  if (!end.isAfter(start)) return 'End time must be after the start time';
  if (end.difference(start) > maxActivitySpan) {
    return 'An activity can run for at most 30 days';
  }
  return null;
}

/// Generates all 96 15-minute slots (`0..1425`) for a day, marking past slots
/// when [day] is today.
List<({int minutes, String label, bool disabled})> buildActivityTimeSlots({
  required DateTime day,
  DateTime? minDateTime,
  DateTime? maxDateTime,
}) {
  final dayStart = _dayOnly(day);
  final slots = <({int minutes, String label, bool disabled})>[];
  for (var m = 0; m < 24 * 60; m += activityTimeSlotMinutes) {
    final dt = DateTime(dayStart.year, dayStart.month, dayStart.day, m ~/ 60, m % 60);
    final tooEarly = minDateTime != null && dt.isBefore(minDateTime);
    final tooLate = maxDateTime != null && dt.isAfter(maxDateTime);
    slots.add((
      minutes: m,
      label: formatClock12h(dt),
      disabled: tooEarly || tooLate,
    ));
  }
  return slots;
}

/// First 15-minute slot on [day] that is not before [minDateTime] and not after
/// [maxDateTime], or `null` if no slot on [day] fits.
int? firstAvailableActivityTimeSlot({
  required DateTime day,
  DateTime? minDateTime,
  DateTime? maxDateTime,
}) {
  final dayStart = _dayOnly(day);
  for (var m = 0; m < 24 * 60; m += activityTimeSlotMinutes) {
    final dt = DateTime(dayStart.year, dayStart.month, dayStart.day, m ~/ 60, m % 60);
    final tooEarly = minDateTime != null && dt.isBefore(minDateTime);
    final tooLate = maxDateTime != null && dt.isAfter(maxDateTime);
    if (!tooEarly && !tooLate) return m;
  }
  return null;
}

DateTime _dayOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

int _roundDownSlot(int minutes) =>
    ((minutes ~/ activityTimeSlotMinutes) * activityTimeSlotMinutes)
        .clamp(0, 24 * 60 - activityTimeSlotMinutes);

const Object _sentinel = Object();
