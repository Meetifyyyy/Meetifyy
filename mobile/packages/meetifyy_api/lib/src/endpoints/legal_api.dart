import 'package:meta/meta.dart';

import '../api_client.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// Metadata for a published legal document (`GET /api/legal/documents`).
@immutable
class LegalDocumentSummary {
  const LegalDocumentSummary({
    required this.documentType,
    required this.label,
    required this.path,
    required this.versionId,
    required this.versionNumber,
    required this.title,
    this.subtitle,
    this.effectiveAt,
    this.publishedAt,
    this.lastUpdatedAt,
    this.requiresAcknowledgement = false,
  });

  factory LegalDocumentSummary.fromJson(Object? data) {
    final map = JsonReader.map(data, 'legalDocument');
    return LegalDocumentSummary(
      documentType: JsonReader.stringOrNull(map, 'documentType') ?? '',
      label: JsonReader.stringOrNull(map, 'label') ?? '',
      path: JsonReader.stringOrNull(map, 'path') ?? '',
      versionId: JsonReader.stringOrNull(map, 'versionId') ?? '',
      versionNumber: JsonReader.intOr(map, 'versionNumber', 0),
      title: JsonReader.stringOrNull(map, 'title') ?? '',
      subtitle: JsonReader.stringOrNull(map, 'subtitle'),
      effectiveAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'effectiveAt') ?? ''),
      publishedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'publishedAt') ?? ''),
      lastUpdatedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'lastUpdatedAt') ?? ''),
      requiresAcknowledgement: JsonReader.boolOr(map, 'requiresAcknowledgement', false),
    );
  }

  final String documentType;
  final String label;
  final String path;
  final String versionId;
  final int versionNumber;
  final String title;
  final String? subtitle;
  final DateTime? effectiveAt;
  final DateTime? publishedAt;
  final DateTime? lastUpdatedAt;
  final bool requiresAcknowledgement;
}

/// A full published/pending legal document with HTML/text body
/// (`GET /api/legal/documents/:type` and `GET /api/legal/consent`).
@immutable
class PendingLegalDocument {
  const PendingLegalDocument({
    required this.documentType,
    required this.label,
    required this.path,
    required this.versionId,
    required this.versionNumber,
    required this.title,
    this.subtitle,
    this.content = '',
    this.changeSummary,
    this.effectiveAt,
    this.publishedAt,
    this.lastUpdatedAt,
    this.requiresAcknowledgement = true,
  });

  factory PendingLegalDocument.fromJson(Object? data) {
    final map = JsonReader.map(data, 'pendingLegalDocument');
    return PendingLegalDocument(
      documentType: JsonReader.stringOrNull(map, 'documentType') ?? '',
      label: JsonReader.stringOrNull(map, 'label') ?? '',
      path: JsonReader.stringOrNull(map, 'path') ?? '',
      versionId: JsonReader.stringOrNull(map, 'versionId') ?? '',
      versionNumber: JsonReader.intOr(map, 'versionNumber', 0),
      title: JsonReader.stringOrNull(map, 'title') ?? '',
      subtitle: JsonReader.stringOrNull(map, 'subtitle'),
      content: JsonReader.stringOrNull(map, 'content') ?? '',
      changeSummary: JsonReader.stringOrNull(map, 'changeSummary'),
      effectiveAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'effectiveAt') ?? ''),
      publishedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'publishedAt') ?? ''),
      lastUpdatedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'lastUpdatedAt') ?? ''),
      requiresAcknowledgement: JsonReader.boolOr(map, 'requiresAcknowledgement', true),
    );
  }

  final String documentType;
  final String label;
  final String path;
  final String versionId;
  final int versionNumber;
  final String title;
  final String? subtitle;
  final String content;
  final String? changeSummary;
  final DateTime? effectiveAt;
  final DateTime? publishedAt;
  final DateTime? lastUpdatedAt;
  final bool requiresAcknowledgement;
}

/// Signed-in user's legal consent status (`GET /api/legal/consent`).
@immutable
class LegalConsentState {
  const LegalConsentState({
    required this.satisfied,
    this.pending = const <PendingLegalDocument>[],
  });

  factory LegalConsentState.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final rawPending = map['pending'];
    final pending = <PendingLegalDocument>[
      if (rawPending is List)
        for (final item in rawPending)
          if (JsonReader.mapOrNull(item) != null) PendingLegalDocument.fromJson(item),
    ];
    final satisfied = JsonReader.boolOr(map, 'satisfied', pending.isEmpty);
    return LegalConsentState(
      satisfied: satisfied,
      pending: List.unmodifiable(pending),
    );
  }

  final bool satisfied;
  final List<PendingLegalDocument> pending;
}

/// Result of acknowledging required legal versions (`POST /api/legal/consent`).
@immutable
class LegalAcknowledgeResult {
  const LegalAcknowledgeResult({
    required this.satisfied,
    this.acknowledged = const <String>[],
  });

  factory LegalAcknowledgeResult.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final rawAck = map['acknowledged'];
    return LegalAcknowledgeResult(
      satisfied: JsonReader.boolOr(map, 'satisfied', false),
      acknowledged: List.unmodifiable([
        if (rawAck is List)
          for (final item in rawAck)
            if (item is String && item.isNotEmpty) item,
      ]),
    );
  }

  final bool satisfied;
  final List<String> acknowledged;
}

/// `/api/legal/*` (`core/api/endpoints.js` `legalApi`).
class LegalApi {
  LegalApi(this._client);

  final ApiClient _client;

  /// `GET /api/legal/documents`: public list of published documents without bodies.
  Future<List<LegalDocumentSummary>> listDocuments() => _client.get(
        '/api/legal/documents',
        (data) {
          if (data is! List) return const <LegalDocumentSummary>[];
          return List.unmodifiable([
            for (final item in data)
              if (JsonReader.mapOrNull(item) != null) LegalDocumentSummary.fromJson(item),
          ]);
        },
        flags: const RequestFlags(public: true),
      );

  /// `GET /api/legal/documents/:type`: one published document in full.
  Future<PendingLegalDocument> getDocument(String type) => _client.get(
        '/api/legal/documents/${Uri.encodeComponent(type)}',
        PendingLegalDocument.fromJson,
        flags: const RequestFlags(public: true),
      );

  /// `GET /api/legal/consent`: whether the signed-in user must accept any updates.
  Future<LegalConsentState> getConsentState() => _client.get(
        '/api/legal/consent',
        LegalConsentState.fromJson,
      );

  /// `POST /api/legal/consent`: records acceptance of [versionIds].
  Future<LegalAcknowledgeResult> acknowledge(List<String> versionIds) => _client.post(
        '/api/legal/consent',
        LegalAcknowledgeResult.fromJson,
        body: {'versionIds': versionIds},
      );

  /// `GET /api/legal/consent/history`: the signed-in user's acceptance history.
  Future<List<Map<String, Object?>>> getHistory() => _client.get(
        '/api/legal/consent/history',
        (data) {
          if (data is! List) return const <Map<String, Object?>>[];
          return List.unmodifiable([
            for (final item in data)
              if (JsonReader.mapOrNull(item) != null) JsonReader.mapOrNull(item)!,
          ]);
        },
      );
}
