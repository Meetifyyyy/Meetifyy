import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Where a live availability check stands (useAvailabilityCheck.js).
enum AvailabilityStatus {
  checking,
  available,

  /// The server answered no (taken, refused domain, reserved name).
  rejected,

  /// A 4xx that is not a rate limit: the value itself was refused.
  invalid,

  /// No answer we can trust (network, 5xx, 429): the step stays closed.
  error,
}

/// Asks the server whether a value (an email, a username) is free, 300 ms
/// after it stops changing, cancelling the request in flight when it changes
/// again, and remembering settled answers for the life of the step.
class AvailabilityCheck extends ChangeNotifier {
  AvailabilityCheck(this._ask, {this.debounce = const Duration(milliseconds: 300)});

  final Future<Availability> Function(String value, CancelToken cancel) _ask;
  final Duration debounce;

  final _settled = <String, ({AvailabilityStatus status, String code, String reason})>{};
  Timer? _timer;
  CancelToken? _inFlight;
  String _value = '';
  bool _disposed = false;

  AvailabilityStatus? _status;
  String _code = '';
  String _reason = '';
  ApiFailure? _failure;

  /// Null: nothing to check (empty, or not checkable yet).
  AvailabilityStatus? get status => _status;
  String get code => _code;
  String get reason => _reason;

  /// Why the status is [AvailabilityStatus.error], so the message can say
  /// whether the connection or the server failed.
  ApiFailure? get failure => _failure;

  /// The value changed. [enabled] false (an incomplete address, a username
  /// with a format error) clears the status and asks nothing.
  void update(String value, {bool enabled = true}) {
    if (value == _value && (_status != null || !enabled)) return;
    _value = value;
    _timer?.cancel();
    _inFlight?.cancel();
    _inFlight = null;
    if (!enabled || value.isEmpty) {
      _set(null);
      return;
    }
    final cached = _settled[value];
    if (cached != null) {
      _set(cached.status, code: cached.code, reason: cached.reason);
      return;
    }
    _timer = Timer(debounce, () => unawaited(_run(value)));
  }

  Future<void> _run(String value) async {
    final cancel = CancelToken();
    _inFlight = cancel;
    _set(AvailabilityStatus.checking);
    try {
      final answer = await _ask(value, cancel);
      if (cancel.isCancelled || _disposed || value != _value) return;
      final settled = answer.available
          ? (status: AvailabilityStatus.available, code: '', reason: '')
          : (status: AvailabilityStatus.rejected, code: answer.code, reason: answer.reason);
      _settled[value] = settled;
      _set(settled.status, code: settled.code, reason: settled.reason);
    } on ApiFailure catch (failure) {
      if (cancel.isCancelled || _disposed || value != _value || failure is CancelledFailure) return;
      switch (failure) {
        case HttpFailure(status: 429):
          _set(AvailabilityStatus.error, failure: failure);
        case HttpFailure(:final status, :final message, :final code) when status >= 400 && status < 500:
          _set(AvailabilityStatus.invalid, code: code ?? '', reason: message);
        case _:
          _set(AvailabilityStatus.error, failure: failure);
      }
    }
  }

  void _set(AvailabilityStatus? status, {String code = '', String reason = '', ApiFailure? failure}) {
    if (_disposed) return;
    if (status == _status && code == _code && reason == _reason && failure == _failure) return;
    _failure = failure;
    _status = status;
    _code = code;
    _reason = reason;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _inFlight?.cancel();
    super.dispose();
  }
}
