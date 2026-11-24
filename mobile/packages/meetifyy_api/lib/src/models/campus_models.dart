import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// Active college affiliation attached to `user.campusAffiliation` and returned
/// by `GET /api/campus/affiliation` and `POST /api/campus/affiliation/verify`.
@immutable
class CampusAffiliationView {
  const CampusAffiliationView({
    required this.collegeId,
    required this.collegeName,
    this.shortName,
    this.logoUrl,
    this.collegeEmail,
    this.method,
    this.verifiedAt,
    this.status,
    this.active = true,
  });

  factory CampusAffiliationView.fromJson(Object? value) {
    final json = JsonReader.map(value, 'campusAffiliation');
    final rawStatus = _nonEmpty(JsonReader.stringOrNull(json, 'status'));
    final explicitActive = json['active'] is bool ? json['active']! as bool : null;
    final active = explicitActive ??
        (rawStatus == null || rawStatus.toUpperCase() == 'ACTIVE');
    return CampusAffiliationView(
      collegeId: JsonReader.requireString(json, 'collegeId'),
      collegeName: JsonReader.stringOrNull(json, 'collegeName') ?? '',
      shortName: _nonEmpty(JsonReader.stringOrNull(json, 'shortName')),
      logoUrl: _nonEmpty(JsonReader.stringOrNull(json, 'logoUrl')),
      collegeEmail: _nonEmpty(JsonReader.stringOrNull(json, 'email')) ??
          _nonEmpty(JsonReader.stringOrNull(json, 'collegeEmail')),
      method: _nonEmpty(JsonReader.stringOrNull(json, 'method')),
      verifiedAt: DateTime.tryParse(
        JsonReader.stringOrNull(json, 'verifiedAt') ?? '',
      ),
      status: rawStatus,
      active: active,
    );
  }

  final String collegeId;
  final String collegeName;
  final String? shortName;
  final String? logoUrl;
  final String? collegeEmail;
  final String? method;
  final DateTime? verifiedAt;
  final String? status;
  final bool active;

  bool get isActive => active && collegeId.isNotEmpty;

  Map<String, Object?> toJson() => {
        'collegeId': collegeId,
        'collegeName': collegeName,
        if (shortName != null) 'shortName': shortName,
        if (logoUrl != null) 'logoUrl': logoUrl,
        if (collegeEmail != null) 'email': collegeEmail,
        if (method != null) 'method': method,
        if (verifiedAt != null) 'verifiedAt': verifiedAt!.toIso8601String(),
        if (status != null) 'status': status,
        'active': active,
      };
}

/// Pending college email OTP verification returned by `GET /api/campus/affiliation`.
@immutable
class PendingCampusAffiliation {
  const PendingCampusAffiliation({
    required this.collegeId,
    required this.collegeName,
    required this.emailMasked,
    this.collegeEmail,
    this.expiresAt,
    this.resendAvailableAt,
  });

  factory PendingCampusAffiliation.fromJson(Object? value) {
    final json = JsonReader.map(value, 'pendingAffiliation');
    return PendingCampusAffiliation(
      collegeId: JsonReader.requireString(json, 'collegeId'),
      collegeName: JsonReader.stringOrNull(json, 'collegeName') ?? '',
      emailMasked: JsonReader.stringOrNull(json, 'emailMasked') ??
          JsonReader.stringOrNull(json, 'maskedEmail') ??
          '',
      collegeEmail: _nonEmpty(JsonReader.stringOrNull(json, 'email')) ??
          _nonEmpty(JsonReader.stringOrNull(json, 'collegeEmail')),
      expiresAt: DateTime.tryParse(
        JsonReader.stringOrNull(json, 'expiresAt') ?? '',
      ),
      resendAvailableAt: DateTime.tryParse(
        JsonReader.stringOrNull(json, 'resendAvailableAt') ?? '',
      ),
    );
  }

  final String collegeId;
  final String collegeName;
  final String emailMasked;
  final String? collegeEmail;
  final DateTime? expiresAt;
  final DateTime? resendAvailableAt;
}

@immutable
class CampusOwnedCommunity {
  const CampusOwnedCommunity({required this.id, required this.name});

  factory CampusOwnedCommunity.fromJson(Object? value) {
    final json = JsonReader.map(value, 'ownedCommunity');
    return CampusOwnedCommunity(
      id: JsonReader.requireString(json, 'id'),
      name: JsonReader.stringOrNull(json, 'name') ?? '',
    );
  }

  final String id;
  final String name;
}

/// Full response from `GET /api/campus/affiliation`.
@immutable
class CampusAffiliationStatus {
  const CampusAffiliationStatus({
    this.affiliation,
    this.pending,
    this.joinedCommunitiesCount = 0,
    this.ownedCommunities = const <CampusOwnedCommunity>[],
  });

  factory CampusAffiliationStatus.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final rawAff = JsonReader.mapOrNull(json['affiliation']);
    final rawPending = JsonReader.mapOrNull(json['pending']);
    final standing = JsonReader.mapOrNull(json['campusCommunities']) ??
        const <String, Object?>{};
    final rawOwned = standing['owned'];
    final owned = <CampusOwnedCommunity>[
      if (rawOwned is List)
        for (final item in rawOwned)
          if (item is Map) CampusOwnedCommunity.fromJson(item),
    ];
    return CampusAffiliationStatus(
      affiliation:
          rawAff == null ? null : CampusAffiliationView.fromJson(rawAff),
      pending:
          rawPending == null ? null : PendingCampusAffiliation.fromJson(rawPending),
      joinedCommunitiesCount: JsonReader.intOr(standing, 'joinedCount', 0),
      ownedCommunities: List.unmodifiable(owned),
    );
  }

  final CampusAffiliationView? affiliation;
  final PendingCampusAffiliation? pending;
  final int joinedCommunitiesCount;
  final List<CampusOwnedCommunity> ownedCommunities;
}

/// Approved college item from `GET /api/academics/colleges`.
@immutable
class CollegeOption {
  const CollegeOption({
    required this.id,
    required this.name,
    this.shortName,
    this.domains = const <String>[],
    this.logoUrl,
  });

  factory CollegeOption.fromJson(Object? value) {
    final json = JsonReader.map(value, 'college');
    final rawDomains = json['domains'];
    return CollegeOption(
      id: JsonReader.requireString(json, 'id'),
      name: JsonReader.stringOrNull(json, 'name') ?? '',
      shortName: _nonEmpty(JsonReader.stringOrNull(json, 'shortName')),
      domains: List.unmodifiable([
        if (rawDomains is List)
          for (final item in rawDomains)
            if (item is String && item.trim().isNotEmpty) item.trim(),
      ]),
      logoUrl: _nonEmpty(JsonReader.stringOrNull(json, 'logoUrl')),
    );
  }

  final String id;
  final String name;
  final String? shortName;
  final List<String> domains;
  final String? logoUrl;

  String? get primaryDomain => domains.isEmpty ? null : domains.first;
}

/// Campus classmate suggestion item returned by `GET /api/users/campus`.
@immutable
class CampusUserItem {
  const CampusUserItem({
    required this.id,
    required this.username,
    this.displayName,
    this.avatar,
    this.course,
    this.branch,
    this.passingYear,
    this.isCampusRep = false,
    this.collegeName,
    this.isFollowing = false,
  });

  factory CampusUserItem.fromJson(Object? value) {
    final json = JsonReader.map(value, 'campusUser');
    final college = JsonReader.mapOrNull(json['college']);
    return CampusUserItem(
      id: JsonReader.requireString(json, 'id'),
      username: JsonReader.stringOrNull(json, 'username') ?? '',
      displayName: _nonEmpty(JsonReader.stringOrNull(json, 'displayName')),
      avatar: _nonEmpty(JsonReader.stringOrNull(json, 'avatar')),
      course: _nonEmpty(JsonReader.stringOrNull(json, 'course')),
      branch: _nonEmpty(JsonReader.stringOrNull(json, 'branch')),
      passingYear: JsonReader.intOrNull(json, 'passingYear'),
      isCampusRep: JsonReader.boolOr(json, 'isCampusRep', false) ||
          JsonReader.boolOr(json, 'isCollegeRepresentative', false),
      collegeName: _nonEmpty(JsonReader.stringOrNull(json, 'collegeName')) ??
          _nonEmpty(JsonReader.stringOrNull(college ?? const {}, 'name')),
      isFollowing: JsonReader.boolOr(json, 'isFollowing', false),
    );
  }

  final String id;
  final String username;
  final String? displayName;
  final String? avatar;
  final String? course;
  final String? branch;
  final int? passingYear;
  final bool isCampusRep;
  final String? collegeName;
  final bool isFollowing;

  String get shownName => displayName ?? username;
}

/// Directory row returned by `GET /api/users/directory`.
///
/// Note: blocked users remain in the listing with `blocked: true`,
/// `username: null`, and `avatar: null`. They must be rendered non-tappable.
@immutable
class DirectoryUser {
  const DirectoryUser({
    required this.id,
    this.username,
    this.displayName,
    this.avatar,
    this.course,
    this.branch,
    this.passingYear,
    this.isCampusRep = false,
    this.collegeName,
    this.blocked = false,
    this.isSelf = false,
  });

  factory DirectoryUser.fromJson(Object? value) {
    final json = JsonReader.map(value, 'directoryUser');
    final college = JsonReader.mapOrNull(json['college']);
    final blocked = JsonReader.boolOr(json, 'blocked', false);
    return DirectoryUser(
      id: JsonReader.requireString(json, 'id'),
      username: blocked ? null : _nonEmpty(JsonReader.stringOrNull(json, 'username')),
      displayName: _nonEmpty(JsonReader.stringOrNull(json, 'displayName')),
      avatar: blocked ? null : _nonEmpty(JsonReader.stringOrNull(json, 'avatar')),
      course: blocked ? null : _nonEmpty(JsonReader.stringOrNull(json, 'course')),
      branch: blocked ? null : _nonEmpty(JsonReader.stringOrNull(json, 'branch')),
      passingYear: blocked ? null : JsonReader.intOrNull(json, 'passingYear'),
      isCampusRep: !blocked &&
          (JsonReader.boolOr(json, 'isCampusRep', false) ||
              JsonReader.boolOr(json, 'isCollegeRepresentative', false)),
      collegeName: _nonEmpty(JsonReader.stringOrNull(json, 'collegeName')) ??
          _nonEmpty(JsonReader.stringOrNull(college ?? const {}, 'name')),
      blocked: blocked,
    );
  }

  final String id;
  final String? username;
  final String? displayName;
  final String? avatar;
  final String? course;
  final String? branch;
  final int? passingYear;
  final bool isCampusRep;
  final String? collegeName;
  final bool blocked;
  final bool isSelf;

  String get shownName {
    final base = displayName ?? username ?? 'Student';
    return isSelf ? '$base (You)' : base;
  }

  String get academicSubtitle {
    if (blocked) return 'Unavailable';
    final parts = <String>[
      if (course != null && course!.isNotEmpty) course!,
      if (passingYear != null) '$passingYear',
    ];
    return parts.isEmpty ? 'Campus Member' : parts.join(' • ');
  }
}

@immutable
class DirectoryPage {
  const DirectoryPage({required this.users, this.nextCursor});

  factory DirectoryPage.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final raw = json['users'];
    return DirectoryPage(
      users: List.unmodifiable([
        if (raw is List)
          for (final item in raw)
            if (item is Map) DirectoryUser.fromJson(item),
      ]),
      nextCursor: _nonEmpty(JsonReader.stringOrNull(json, 'nextCursor')),
    );
  }

  final List<DirectoryUser> users;
  final String? nextCursor;
}

/// Lightweight campus activity preview shown in Campus Hub (`🎉 campus activities`).
@immutable
class CampusActivityPreview {
  const CampusActivityPreview({
    required this.id,
    required this.title,
    this.type,
    this.startTime,
    this.location,
    this.coverImage,
    this.participantsCount = 0,
    this.maxParticipants,
    this.hostName,
  });

  factory CampusActivityPreview.fromJson(Object? value) {
    final json = JsonReader.map(value, 'campusActivity');
    final host = JsonReader.mapOrNull(json['host']) ??
        JsonReader.mapOrNull(json['creator']);
    final count = JsonReader.intOrNull(json, 'participantsCount') ??
        JsonReader.intOrNull(json, 'participantCount') ??
        (json['participants'] is List ? (json['participants']! as List).length : 0);
    return CampusActivityPreview(
      id: JsonReader.requireString(json, 'id'),
      title: JsonReader.stringOrNull(json, 'title') ?? 'Activity',
      type: _nonEmpty(JsonReader.stringOrNull(json, 'type')),
      startTime: DateTime.tryParse(
        JsonReader.stringOrNull(json, 'startTime') ??
            JsonReader.stringOrNull(json, 'date') ??
            '',
      ),
      location: _nonEmpty(JsonReader.stringOrNull(json, 'location')),
      coverImage: _nonEmpty(JsonReader.stringOrNull(json, 'coverImage')),
      participantsCount: count,
      maxParticipants: JsonReader.intOrNull(json, 'maxParticipants'),
      hostName: _nonEmpty(JsonReader.stringOrNull(host ?? const {}, 'displayName')) ??
          _nonEmpty(JsonReader.stringOrNull(host ?? const {}, 'username')),
    );
  }

  final String id;
  final String title;
  final String? type;
  final DateTime? startTime;
  final String? location;
  final String? coverImage;
  final int participantsCount;
  final int? maxParticipants;
  final String? hostName;
}

String? _nonEmpty(String? value) =>
    value == null || value.trim().isEmpty ? null : value.trim();
