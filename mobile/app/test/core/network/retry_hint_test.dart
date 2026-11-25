import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/retry_hint.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// "Check your connection" is said only when the connection failed: a server
/// error or a bad answer would not be fixed by checking it.
void main() {
  test('a connection failure or timeout names the connection', () {
    expect(retryHint(const NetworkFailure('offline')), 'Check your connection and try again.');
    expect(retryHint(const TimeoutFailure()), 'Check your connection and try again.');
  });

  test('a server answer, a bad body or an unknown failure asks to try again', () {
    expect(retryHint(const HttpFailure(status: 500, message: 'Server error')), 'Please try again.');
    expect(retryHint(const HttpFailure(status: 429, message: 'Slow down')), 'Please try again.');
    expect(retryHint(const FormatException('bad json')), 'Please try again.');
    expect(retryHint(null), 'Please try again.');
  });
}
