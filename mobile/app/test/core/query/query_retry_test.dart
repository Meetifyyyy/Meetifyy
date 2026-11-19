import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/query/query_retry.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

HttpFailure _http(int status) => HttpFailure(status: status, message: 'status $status');

void main() {
  group('queryRetry (the web QueryClient rule)', () {
    test('never retries the server answering 4xx, 401 and 429 included', () {
      for (final status in [400, 401, 403, 404, 409, 422, 429]) {
        expect(queryRetry(0, _http(status)), isNull, reason: '$status');
      }
    });

    test('never retries a cancelled request, an ended session, a bad body or a bug', () {
      expect(queryRetry(0, const CancelledFailure()), isNull);
      expect(queryRetry(0, const SessionExpiredFailure()), isNull);
      expect(queryRetry(0, const DecodeFailure('bad')), isNull);
      expect(queryRetry(0, StateError('bug')), isNull);
    });

    test('retries a 5xx, no network or a timeout once, after 0.5 to 1 s', () {
      for (final error in [_http(500), _http(503), const NetworkFailure('down'), const TimeoutFailure()]) {
        final low = queryRetry(0, error, random: _Fixed(0));
        final high = queryRetry(0, error, random: _Fixed(0.999999));
        expect(low, const Duration(milliseconds: 500));
        expect(high!.inMilliseconds, inInclusiveRange(999, 1000));
        expect(queryRetry(1, error), isNull, reason: 'only once');
      }
    });

    testWidgets('in a container: a 404 runs once; a 500 runs twice', (tester) async {
      final container = ProviderContainer(retry: queryRetry);
      addTearDown(container.dispose);
      var notFound = 0;
      var serverError = 0;
      final missing = FutureProvider<int>((ref) async {
        notFound++;
        throw _http(404);
      });
      final flaky = FutureProvider<int>((ref) async {
        serverError++;
        throw _http(500);
      });
      container
        ..listen(missing, (_, _) {})
        ..listen(flaky, (_, _) {});
      await tester.pump(const Duration(seconds: 5));
      expect(notFound, 1);
      expect(serverError, 2);
    });
  });
}

class _Fixed implements math.Random {
  _Fixed(this.value);

  final double value;

  @override
  double nextDouble() => value;

  @override
  bool nextBool() => value >= 0.5;

  @override
  int nextInt(int max) => (value * max).floor();
}

