import 'package:meetifyy_api/meetifyy_api.dart';

/// Machine reason keys matching `sendFailure.js`.
enum SendFailureReason {
  network,
  rateLimited,
  auth,
  notMember,
  unavailable,
  verification,
  notAccepting,
  refused,
  unknown;

  /// Why, in words: what pressing "Not sent" says.
  String get explanation => switch (this) {
        SendFailureReason.network =>
          'Check your connection and try again.',
        SendFailureReason.rateLimited =>
          'You’ve sent too many messages. Try again shortly.',
        SendFailureReason.auth =>
          'Sign in again to send messages.',
        SendFailureReason.notMember =>
          'You’re no longer in this group.',
        SendFailureReason.unavailable =>
          'This account is no longer available.',
        SendFailureReason.verification =>
          'Verify your account to send messages.',
        SendFailureReason.notAccepting =>
          "This person can't be added to groups.",
        SendFailureReason.refused =>
          'You can’t send messages here.',
        SendFailureReason.unknown => 'Something went wrong. Try again.',
      };

  bool get retryable => switch (this) {
        SendFailureReason.network ||
        SendFailureReason.rateLimited ||
        SendFailureReason.auth ||
        SendFailureReason.unknown =>
          true,
        SendFailureReason.notMember ||
        SendFailureReason.unavailable ||
        SendFailureReason.verification ||
        SendFailureReason.notAccepting ||
        SendFailureReason.refused =>
          false,
      };
}

class ClassifiedSendFailure {
  const ClassifiedSendFailure({
    required this.rejected,
    required this.reason,
  });

  final bool rejected;
  final SendFailureReason reason;

  bool get retryable => reason.retryable;
}

/// Classifies REST [ApiFailure], socket ack error maps, or exceptions into
/// transient vs permanently rejected + user-facing label (`outbox.js` + `sendFailure.js`).
ClassifiedSendFailure classifySendFailure(Object? error) {
  if (error is ApiFailure) {
    switch (error) {
      case NetworkFailure() || TimeoutFailure() || CancelledFailure():
        return const ClassifiedSendFailure(
          rejected: false,
          reason: SendFailureReason.network,
        );
      case SessionExpiredFailure():
        return const ClassifiedSendFailure(
          rejected: true,
          reason: SendFailureReason.auth,
        );
      case DecodeFailure():
        return const ClassifiedSendFailure(
          rejected: false,
          reason: SendFailureReason.unknown,
        );
      case HttpFailure(:final status, :final code):
        final reason = _reasonFromCodeAndStatus(code: code, status: status);
        final rejected =
            status >= 400 && status < 500 && status != 408 && status != 429;
        return ClassifiedSendFailure(rejected: rejected, reason: reason);
    }
  }
  if (error is Map) {
    final code = (error['errorCode'] ?? error['code'])?.toString();
    final ackCode = error['code']?.toString().toUpperCase();
    final status = (error['status'] as num?)?.toInt();
    final reason = _reasonFromCodeAndStatus(code: code, status: status);
    final rejected = ackCode == 'REJECTED' ||
        (status != null &&
            status >= 400 &&
            status < 500 &&
            status != 408 &&
            status != 429);
    return ClassifiedSendFailure(rejected: rejected, reason: reason);
  }
  return const ClassifiedSendFailure(
    rejected: false,
    reason: SendFailureReason.network,
  );
}

SendFailureReason sendFailureReasonFromKey(String? key) => switch (key) {
      'network' => SendFailureReason.network,
      'rate-limited' || 'rateLimited' => SendFailureReason.rateLimited,
      'auth' => SendFailureReason.auth,
      'not-member' || 'notMember' => SendFailureReason.notMember,
      'unavailable' => SendFailureReason.unavailable,
      'verification' => SendFailureReason.verification,
      'not-accepting' => SendFailureReason.notAccepting,
      'refused' => SendFailureReason.refused,
      _ => SendFailureReason.unknown,
    };

String sendFailureKey(SendFailureReason reason) => switch (reason) {
      SendFailureReason.network => 'network',
      SendFailureReason.rateLimited => 'rate-limited',
      SendFailureReason.auth => 'auth',
      SendFailureReason.notMember => 'not-member',
      SendFailureReason.unavailable => 'unavailable',
      SendFailureReason.verification => 'verification',
      SendFailureReason.notAccepting => 'not-accepting',
      SendFailureReason.refused => 'refused',
      SendFailureReason.unknown => 'unknown',
    };

SendFailureReason _reasonFromCodeAndStatus({String? code, int? status}) {
  final c = (code ?? '').toUpperCase();
  if (c == 'NOT_A_MEMBER') return SendFailureReason.notMember;
  if (c == 'RECIPIENT_UNAVAILABLE') return SendFailureReason.unavailable;
  if (c == 'CONTACT_NOT_ACCEPTED') return SendFailureReason.notAccepting;
  if (c == 'VERIFICATION_REQUIRED') return SendFailureReason.verification;
  if (c == 'RATE_LIMITED') return SendFailureReason.rateLimited;
  if (status == 401) return SendFailureReason.auth;
  if (status == 429) return SendFailureReason.rateLimited;
  if (status == 403 || c == 'REJECTED') return SendFailureReason.refused;
  if (status == null) return SendFailureReason.network;
  return SendFailureReason.unknown;
}
