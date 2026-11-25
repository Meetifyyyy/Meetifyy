import 'package:meta/meta.dart';

import '../media/media_refs.dart';
import '../transport/json_reader.dart';

/// Prisma `CampusEventStatus` (schema.prisma): DRAFT, PUBLISHED, EXPIRED.
/// The server flips a published event to EXPIRED when it ends.
enum CampusEventStatus {
  draft('DRAFT'),
  published('PUBLISHED'),
  expired('EXPIRED');

  const CampusEventStatus(this.wireValue);
  final String wireValue;

  static CampusEventStatus parse(String? raw) {
    switch (raw?.toUpperCase()) {
      case 'DRAFT':
        return CampusEventStatus.draft;
      case 'EXPIRED':
        return CampusEventStatus.expired;
      default:
        return CampusEventStatus.published;
    }
  }
}

enum CampusEventScope {
  ongoing('ongoing'),
  upcoming('upcoming'),
  past('past');

  const CampusEventScope(this.wireValue);
  final String wireValue;
}

@immutable
class CampusEvent {
  const CampusEvent({
    required this.id,
    required this.title,
    required this.startTime,
    required this.hostedBy,
    this.description,
    this.posterUrl,
    this.eventDate,
    this.endTime,
    this.venue,
    this.registrationUrl,
    this.status = CampusEventStatus.published,
    this.campusId,
    this.createdBy,
    this.createdAt,
    this.updatedAt,
  });

  factory CampusEvent.fromJson(Object? value) {
    final json = JsonReader.map(value, 'campusEvent');
    final startStr = JsonReader.stringOrNull(json, 'startTime') ??
        JsonReader.stringOrNull(json, 'eventDate') ??
        JsonReader.stringOrNull(json, 'startAt') ??
        '';
    final parsedStart = DateTime.tryParse(startStr) ?? DateTime.now();
    final endStr = JsonReader.stringOrNull(json, 'endTime') ??
        JsonReader.stringOrNull(json, 'endAt') ??
        '';
    final eventDateStr = JsonReader.stringOrNull(json, 'eventDate') ?? '';
    return CampusEvent(
      id: JsonReader.requireString(json, 'id'),
      title: JsonReader.stringOrNull(json, 'title') ?? '',
      description: _nonEmpty(JsonReader.stringOrNull(json, 'description')),
      posterUrl: _nonEmpty(JsonReader.stringOrNull(json, 'posterUrl')),
      eventDate: DateTime.tryParse(eventDateStr),
      startTime: parsedStart,
      endTime: DateTime.tryParse(endStr),
      hostedBy: _nonEmpty(JsonReader.stringOrNull(json, 'hostedBy')) ??
          _nonEmpty(JsonReader.stringOrNull(json, 'organizer')) ??
          '',
      venue: _nonEmpty(JsonReader.stringOrNull(json, 'venue')),
      registrationUrl:
          _nonEmpty(JsonReader.stringOrNull(json, 'registrationUrl')),
      status: CampusEventStatus.parse(JsonReader.stringOrNull(json, 'status')),
      campusId: _nonEmpty(JsonReader.stringOrNull(json, 'campusId')) ??
          _nonEmpty(JsonReader.stringOrNull(json, 'collegeId')),
      createdBy: _nonEmpty(JsonReader.stringOrNull(json, 'createdBy')),
      createdAt:
          DateTime.tryParse(JsonReader.stringOrNull(json, 'createdAt') ?? ''),
      updatedAt:
          DateTime.tryParse(JsonReader.stringOrNull(json, 'updatedAt') ?? ''),
    );
  }

  final String id;
  final String title;
  final String? description;
  final String? posterUrl;
  final DateTime? eventDate;
  final DateTime startTime;
  final DateTime? endTime;
  final String hostedBy;
  final String? venue;
  final String? registrationUrl;
  final CampusEventStatus status;
  final String? campusId;
  final String? createdBy;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Derived `_thumb.webp` media reference matching the web carousel optimization.
  String? get posterThumbRef =>
      posterUrl == null ? null : MediaRefs.thumbnailKey(posterUrl!);

  CampusEventScope computedState(DateTime now) {
    final effectiveEnd = endTime ?? startTime.add(const Duration(hours: 2));
    if (!effectiveEnd.isAfter(now)) return CampusEventScope.past;
    if (!startTime.isAfter(now) && effectiveEnd.isAfter(now)) {
      return CampusEventScope.ongoing;
    }
    return CampusEventScope.upcoming;
  }

  CampusEvent copyWith({
    String? title,
    String? description,
    String? posterUrl,
    DateTime? eventDate,
    DateTime? startTime,
    DateTime? endTime,
    String? hostedBy,
    String? venue,
    String? registrationUrl,
    CampusEventStatus? status,
  }) =>
      CampusEvent(
        id: id,
        title: title ?? this.title,
        description: description ?? this.description,
        posterUrl: posterUrl ?? this.posterUrl,
        eventDate: eventDate ?? this.eventDate,
        startTime: startTime ?? this.startTime,
        endTime: endTime ?? this.endTime,
        hostedBy: hostedBy ?? this.hostedBy,
        venue: venue ?? this.venue,
        registrationUrl: registrationUrl ?? this.registrationUrl,
        status: status ?? this.status,
        campusId: campusId,
        createdBy: createdBy,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}

@immutable
class CampusEventPage {
  const CampusEventPage({required this.events, this.nextCursor});

  factory CampusEventPage.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final raw = json['events'];
    return CampusEventPage(
      events: List.unmodifiable([
        if (raw is List)
          for (final item in raw)
            if (item is Map) CampusEvent.fromJson(item),
      ]),
      nextCursor: _nonEmpty(JsonReader.stringOrNull(json, 'nextCursor')),
    );
  }

  final List<CampusEvent> events;
  final String? nextCursor;
}

String? _nonEmpty(String? value) =>
    value == null || value.trim().isEmpty ? null : value.trim();
