import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// A single submitted verification attempt (`GET /api/verification/status`).
@immutable
class VerificationAttempt {
  const VerificationAttempt({
    required this.id,
    required this.attemptNumber,
    required this.status,
    this.method,
    this.rejectionReason,
    this.createdAt,
    this.reviewedAt,
  });

  factory VerificationAttempt.fromJson(Object? data) {
    final map = JsonReader.map(data, 'verificationAttempt');
    return VerificationAttempt(
      id: JsonReader.requireString(map, 'id'),
      attemptNumber: JsonReader.intOrNull(map, 'attemptNumber') ?? 1,
      status: JsonReader.stringOrNull(map, 'status') ?? 'PENDING',
      method: JsonReader.stringOrNull(map, 'method'),
      rejectionReason: JsonReader.stringOrNull(map, 'rejectionReason'),
      createdAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'createdAt') ?? ''),
      reviewedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'reviewedAt') ?? ''),
    );
  }

  final String id;
  final int attemptNumber;
  final String status;
  final String? method;
  final String? rejectionReason;
  final DateTime? createdAt;
  final DateTime? reviewedAt;
}

/// Account verification state and attempt history (`GET /api/verification/status`).
@immutable
class VerificationStatusView {
  const VerificationStatusView({
    required this.status,
    required this.hasPendingRequest,
    this.request,
    this.history = const <VerificationAttempt>[],
  });

  factory VerificationStatusView.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final reqMap = JsonReader.mapOrNull(map['request']);
    final rawHistory = map['history'] as List<Object?>? ?? const <Object?>[];
    final status = JsonReader.stringOrNull(map, 'status') ?? 'UNVERIFIED';
    return VerificationStatusView(
      status: status,
      hasPendingRequest: map.containsKey('hasPendingRequest')
          ? JsonReader.boolOr(map, 'hasPendingRequest', false)
          : status == 'PENDING',
      request: reqMap != null ? VerificationAttempt.fromJson(reqMap) : null,
      history: List.unmodifiable([
        for (final item in rawHistory)
          if (JsonReader.mapOrNull(item) != null) VerificationAttempt.fromJson(item),
      ]),
    );
  }

  final String status;
  final bool hasPendingRequest;
  final VerificationAttempt? request;
  final List<VerificationAttempt> history;
}

/// Result of submitting a live verification request (`POST /api/verification/live-request`).
@immutable
class VerificationSubmitResult {
  const VerificationSubmitResult({
    required this.id,
    required this.attemptNumber,
  });

  factory VerificationSubmitResult.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return VerificationSubmitResult(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      attemptNumber: JsonReader.intOrNull(map, 'attemptNumber') ?? 1,
    );
  }

  final String id;
  final int attemptNumber;
}
