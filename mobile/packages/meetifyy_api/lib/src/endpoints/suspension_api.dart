import 'package:meta/meta.dart';

import '../api_client.dart';
import '../transport/json_reader.dart';

/// Summary of a user's most recent suspension appeal ticket.
@immutable
class SuspensionAppealSummary {
  const SuspensionAppealSummary({
    required this.ticketNumber,
    required this.status,
    this.submittedAt,
  });

  factory SuspensionAppealSummary.fromJson(Object? data) {
    final map = JsonReader.map(data, 'suspensionAppeal');
    return SuspensionAppealSummary(
      ticketNumber: JsonReader.stringOrNull(map, 'ticketNumber') ?? '',
      status: JsonReader.stringOrNull(map, 'status') ?? '',
      submittedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'submittedAt') ?? ''),
    );
  }

  final String ticketNumber;
  final String status;
  final DateTime? submittedAt;

  bool get isReviewed => status == 'RESOLVED' || status == 'CLOSED';
}

/// Authoritative server suspension state (`GET /api/suspension/status`).
@immutable
class SuspensionStatus {
  const SuspensionStatus({
    required this.suspended,
    this.accountStatus,
    this.email,
    this.latestAppeal,
    this.canAppealAt,
  });

  factory SuspensionStatus.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final appealRaw = JsonReader.mapOrNull(map['latestAppeal']);
    return SuspensionStatus(
      suspended: JsonReader.boolOr(map, 'suspended', false),
      accountStatus: JsonReader.stringOrNull(map, 'accountStatus'),
      email: JsonReader.stringOrNull(map, 'email'),
      latestAppeal: appealRaw != null ? SuspensionAppealSummary.fromJson(appealRaw) : null,
      canAppealAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'canAppealAt') ?? ''),
    );
  }

  final bool suspended;
  final String? accountStatus;
  final String? email;
  final SuspensionAppealSummary? latestAppeal;
  final DateTime? canAppealAt;
}

/// `/api/suspension/*` (`SuspensionGate.jsx` + `backend/src/suspension/suspension.controller.ts`).
class SuspensionApi {
  SuspensionApi(this._client);

  final ApiClient _client;

  /// `GET /api/suspension/status`.
  Future<SuspensionStatus> getStatus() => _client.get(
        '/api/suspension/status',
        SuspensionStatus.fromJson,
      );

  /// `POST /api/suspension/appeal`.
  Future<SuspensionAppealSummary> submitAppeal(String message) => _client.post(
        '/api/suspension/appeal',
        SuspensionAppealSummary.fromJson,
        body: {'message': message},
      );
}
