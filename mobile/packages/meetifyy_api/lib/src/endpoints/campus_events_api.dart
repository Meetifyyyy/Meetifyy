import '../api_client.dart';
import '../models/campus_event_models.dart';
import '../transport/json_reader.dart';

/// `/api/campus-events*` (`core/api/endpoints.js` `campusEventApi`).
class CampusEventsApi {
  CampusEventsApi(this._client);

  final ApiClient _client;

  /// `GET /api/campus-events?scope=...`.
  Future<CampusEventPage> list({
    required CampusEventScope scope,
    int limit = 20,
    String? cursor,
  }) =>
      _client.get(
        '/api/campus-events',
        CampusEventPage.fromJson,
        query: <String, Object?>{
          'scope': scope.wireValue,
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `GET /api/campus-events/mine`.
  Future<List<CampusEvent>> mine({int limit = 20, String? cursor}) =>
      _client.get(
        '/api/campus-events/mine',
        (data) {
          final list = data is List
              ? data
              : (JsonReader.mapOrNull(data)?['events'] as List?);
          if (list == null) return const <CampusEvent>[];
          return List.unmodifiable([
            for (final item in list)
              if (item is Map) CampusEvent.fromJson(item),
          ]);
        },
        query: <String, Object?>{
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `GET /api/campus-events/:id`.
  Future<CampusEvent> getById(String id) => _client.get(
        '/api/campus-events/${Uri.encodeComponent(id)}',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return CampusEvent.fromJson(map?['event'] ?? data);
        },
      );

  /// `POST /api/campus-events`.
  ///
  /// IMPORTANT: [posterKey] must be the bare object key (`events/<uuid>.png`)
  /// returned by `MediaApi.uploadWithFallback` — never a full URL, because
  /// backend `resolvePosterKey` validates against `Media.objectKey`.
  Future<CampusEvent> create({
    required String title,
    required DateTime startTime,
    required DateTime endTime,
    required String hostedBy,
    required String venue,
    String? description,
    String? posterKey,
    String? registrationUrl,
    bool publish = true,
    required String idempotencyKey,
  }) =>
      _client.post(
        '/api/campus-events',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return CampusEvent.fromJson(map?['event'] ?? data);
        },
        body: <String, Object?>{
          'title': title,
          'hostedBy': hostedBy,
          'venue': venue,
          'eventDate': startTime.toUtc().toIso8601String(),
          'startTime': startTime.toUtc().toIso8601String(),
          'endTime': endTime.toUtc().toIso8601String(),
          'publish': publish,
          'idempotencyKey': idempotencyKey,
          if (description != null && description.isNotEmpty)
            'description': description,
          if (posterKey != null && posterKey.isNotEmpty)
            'posterUrl': posterKey,
          if (registrationUrl != null && registrationUrl.isNotEmpty)
            'registrationUrl': registrationUrl,
        },
      );

  /// `PATCH /api/campus-events/:id`.
  Future<CampusEvent> update(
    String id, {
    String? title,
    DateTime? startTime,
    DateTime? endTime,
    String? hostedBy,
    String? venue,
    String? description,
    String? posterKey,
    bool clearPoster = false,
    String? registrationUrl,
    bool clearRegistrationUrl = false,
  }) =>
      _client.patch(
        '/api/campus-events/${Uri.encodeComponent(id)}',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return CampusEvent.fromJson(map?['event'] ?? data);
        },
        body: <String, Object?>{
          'title': ?title,
          'hostedBy': ?hostedBy,
          'venue': ?venue,
          if (startTime != null) ...{
            'eventDate': startTime.toUtc().toIso8601String(),
            'startTime': startTime.toUtc().toIso8601String(),
          },
          if (endTime != null) 'endTime': endTime.toUtc().toIso8601String(),
          'description': ?description,
          if (clearPoster)
            'posterUrl': ''
          else if (posterKey != null && posterKey.isNotEmpty)
            'posterUrl': posterKey,
          if (clearRegistrationUrl)
            'registrationUrl': ''
          else
            'registrationUrl': ?registrationUrl,
        },
      );

  /// `POST /api/campus-events/:id/publish`.
  Future<CampusEvent> publish(String id) => _client.post(
        '/api/campus-events/${Uri.encodeComponent(id)}/publish',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return CampusEvent.fromJson(map?['event'] ?? data);
        },
      );

  /// `DELETE /api/campus-events/:id`.
  Future<void> delete(String id) => _client.delete(
        '/api/campus-events/${Uri.encodeComponent(id)}',
        ApiClient.ignoreBody,
      );
}
