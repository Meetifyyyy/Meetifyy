import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/crew/domain/activity_date_options.dart';

/// The date and time rules of the create-activity form
/// (activityDateOptions.js, CreateActivityPage.jsx).
void main() {
  final day = DateTime(2026, 12, 1);
  final nextDay = DateTime(2026, 12, 2);
  const nine = 9 * 60;
  const ten = 10 * 60;

  ActivityDateRangeDraft range(DateTime sDay, int sMin, DateTime eDay, int eMin) =>
      ActivityDateRangeDraft(startDate: sDay, startMinutes: sMin, endDate: eDay, endMinutes: eMin);

  group('moving the start', () {
    test('keeps the duration when both ends were set', () {
      final moved = range(day, nine, day, ten + 30).withStart(minutes: 14 * 60);
      expect(moved.startDateTime, DateTime(2026, 12, 1, 14));
      expect(moved.endDateTime, DateTime(2026, 12, 1, 15, 30));
    });

    test('carries the end across midnight', () {
      final moved = range(day, nine, day, ten).withStart(minutes: 23 * 60 + 30);
      expect(moved.endDateTime, DateTime(2026, 12, 2, 0, 30));
    });

    test('moving the start day moves the end day with it', () {
      final moved = range(day, nine, day, ten).withStart(date: nextDay);
      expect(moved.startDateTime, DateTime(2026, 12, 2, 9));
      expect(moved.endDateTime, DateTime(2026, 12, 2, 10));
    });

    test('a span over 30 days is clamped to 30 days', () {
      final long = range(day, nine, DateTime(2027, 1, 15), nine);
      final moved = long.withStart(minutes: ten);
      expect(moved.endDateTime!.difference(moved.startDateTime!), maxActivitySpan);
    });

    test('an end that is not after the start becomes start + 1 hour', () {
      final draft = const ActivityDateRangeDraft().withEnd(date: day, minutes: nine);
      final moved = draft.withStart(date: day, minutes: ten);
      expect(moved.endDateTime, DateTime(2026, 12, 1, 11));
    });

    test('a missing end is never invented', () {
      final moved = const ActivityDateRangeDraft().withStart(date: day, minutes: nine);
      expect(moved.startDateTime, DateTime(2026, 12, 1, 9));
      expect(moved.endDate, isNull);
      expect(moved.endMinutes, isNull);
      expect(moved.isComplete, isFalse);
    });

    test('the start date is kept as a day only', () {
      final moved = const ActivityDateRangeDraft().withStart(date: DateTime(2026, 12, 1, 17, 42));
      expect(moved.startDate, DateTime(2026, 12, 1));
    });
  });

  test('moving the end changes only the end', () {
    final moved = range(day, nine, day, ten).withEnd(minutes: 12 * 60);
    expect(moved.startDateTime, DateTime(2026, 12, 1, 9));
    expect(moved.endDateTime, DateTime(2026, 12, 1, 12));
  });

  test('the summary asks for what is missing', () {
    expect(const ActivityDateRangeDraft().formattedSummary(), 'Date & Time');
    expect(
      const ActivityDateRangeDraft().withStart(date: day, minutes: nine).formattedSummary(),
      'Select date & time',
    );
  });

  group('the first reason publishing is blocked, in the website\'s order', () {
    final now = DateTime(2026, 11, 30, 12);
    final ok = range(day, nine, day, ten);
    String? reason({
      String title = 'Football',
      String location = 'Ground',
      String description = '',
      ActivityDateRangeDraft? dates,
    }) =>
        activityPublishBlockReason(
          title: title,
          location: location,
          description: description,
          dateRange: dates ?? ok,
          now: now,
        );

    test('a complete form publishes', () => expect(reason(), isNull));
    test('title', () {
      expect(reason(title: '   '), 'Add a title to publish');
      expect(reason(title: 'x' * 31), 'Title must be 30 characters or less');
      expect(reason(title: '  ${'x' * 30}  '), isNull, reason: 'trimmed first');
    });
    test('location', () {
      expect(reason(location: ''), 'Add a location to publish');
      expect(reason(location: 'x' * 101), 'Location must be 100 characters or less');
    });
    test('dates', () {
      expect(reason(dates: const ActivityDateRangeDraft()), 'Choose a date and time');
      expect(
        reason(dates: range(DateTime(2026, 11, 30), 11 * 60, day, nine)),
        'Start time has passed - pick a new time',
      );
      expect(reason(dates: range(day, ten, day, ten)), 'End time must be after the start time');
      expect(
        reason(dates: range(day, nine, DateTime(2027, 1, 5), nine)),
        'An activity can run for at most 30 days',
      );
    });
    test('the title is checked before the dates', () {
      expect(reason(title: '', dates: const ActivityDateRangeDraft()), 'Add a title to publish');
    });
  });

  test('a day has 96 fifteen-minute slots, the past ones disabled today', () {
    final slots = buildActivityTimeSlots(day: day, minDateTime: DateTime(2026, 12, 1, 9, 2));
    expect(slots, hasLength(96));
    expect(slots.first.minutes, 0);
    expect(slots.last.minutes, 1425);
    expect(slots.firstWhere((s) => !s.disabled).minutes, 9 * 60 + 15);
    expect(
      firstAvailableActivityTimeSlot(day: day, minDateTime: DateTime(2026, 12, 1, 9, 2)),
      9 * 60 + 15,
    );
    expect(
      firstAvailableActivityTimeSlot(day: day, minDateTime: DateTime(2026, 12, 1, 23, 50)),
      isNull,
    );
  });
}
