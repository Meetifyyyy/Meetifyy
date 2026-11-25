import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/application/availability_check.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

void main() {
  test('debounces rapid edits into a single API call after 300 ms', () async {
    final calls = <String>[];
    final checker = AvailabilityCheck(
      (value, _) async {
        calls.add(value);
        return const Availability(available: true);
      },
      debounce: const Duration(milliseconds: 25),
    );
    addTearDown(checker.dispose);

    checker.update('a');
    checker.update('al');
    checker.update('alice');
    expect(calls, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(calls, ['alice']);
    expect(checker.status, AvailabilityStatus.available);
  });

  test('typing again cancels in-flight token and ignores stale responses', () async {
    final tokens = <CancelToken>[];
    var replyCount = 0;
    final checker = AvailabilityCheck(
      (value, cancel) async {
        tokens.add(cancel);
        final myIdx = ++replyCount;
        if (myIdx == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return const Availability(available: false, reason: 'stale taken');
        }
        return const Availability(available: true);
      },
      debounce: const Duration(milliseconds: 10),
    );
    addTearDown(checker.dispose);

    checker.update('first');
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(checker.status, AvailabilityStatus.checking);
    expect(tokens, hasLength(1));

    checker.update('second');
    expect(tokens.first.isCancelled, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(checker.status, AvailabilityStatus.available);

    // Wait past the first request's delayed completion to ensure it does not overwrite.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(checker.status, AvailabilityStatus.available);
    expect(checker.reason, isEmpty);
  });

  test('settled cache avoids duplicate request and disabled clears status', () async {
    var calls = 0;
    final checker = AvailabilityCheck(
      (value, _) async {
        calls++;
        return Availability(available: value == 'free', reason: value == 'free' ? '' : 'Taken');
      },
      debounce: const Duration(milliseconds: 10),
    );
    addTearDown(checker.dispose);

    checker.update('free');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(calls, 1);
    expect(checker.status, AvailabilityStatus.available);

    checker.update('taken');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(calls, 2);
    expect(checker.status, AvailabilityStatus.rejected);
    expect(checker.reason, 'Taken');

    // Switching back to cached 'free' answers synchronously with no extra call.
    checker.update('free');
    expect(calls, 2);
    expect(checker.status, AvailabilityStatus.available);

    checker.update('x', enabled: false);
    expect(checker.status, isNull);
  });

  test('maps 4xx non-429 to invalid and 429/5xx to error', () async {
    final checker = AvailabilityCheck(
      (value, _) async {
        if (value == 'bad') {
          throw const HttpFailure(status: 422, message: 'Bad format', code: 'invalid_email');
        }
        if (value == 'rate') {
          throw const HttpFailure(status: 429, message: 'Slow down');
        }
        if (value == 'down') {
          throw const NetworkFailure('No connection');
        }
        throw const HttpFailure(status: 500, message: 'Server error');
      },
      debounce: const Duration(milliseconds: 10),
    );
    addTearDown(checker.dispose);

    checker.update('bad');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(checker.status, AvailabilityStatus.invalid);
    expect(checker.code, 'invalid_email');
    expect(checker.reason, 'Bad format');

    checker.update('rate');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(checker.status, AvailabilityStatus.error);

    checker.update('boom');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(checker.status, AvailabilityStatus.error);
    expect(checker.failure, isA<HttpFailure>());
    expect(isConnectionFailure(checker.failure), isFalse);

    // The failure is kept so the message can name the connection only when
    // the connection is what failed.
    checker.update('down');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(checker.status, AvailabilityStatus.error);
    expect(isConnectionFailure(checker.failure), isTrue);
  });
}
