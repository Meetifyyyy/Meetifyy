import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

enum InstantMatchChatStatus {
  active('ACTIVE'),
  endedByUser('ENDED_BY_USER'),
  expired('EXPIRED');

  const InstantMatchChatStatus(this.wireName);

  final String wireName;

  static InstantMatchChatStatus parse(Object? raw) {
    final s = raw is String ? raw.trim().toUpperCase() : '';
    for (final v in values) {
      if (v.wireName == s) return v;
    }
    return InstantMatchChatStatus.expired;
  }
}

enum InstantMatchEndReason {
  youLeft('you_left'),
  theyLeft('they_left'),
  expired('expired');

  const InstantMatchEndReason(this.wireName);

  final String wireName;

  static InstantMatchEndReason? parse(Object? raw) {
    if (raw is! String) return null;
    final s = raw.trim().toLowerCase();
    for (final v in values) {
      if (v.wireName == s) return v;
    }
    return null;
  }
}

@immutable
class MatchCandidate {
  const MatchCandidate({
    this.id,
    required this.username,
    required this.displayName,
    this.avatar,
    this.course,
    this.branch,
    this.passingYear,
    this.interests = const <String>[],
    this.bio,
  });

  factory MatchCandidate.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final username = JsonReader.stringOrNull(json, 'username') ?? '';
    final displayName = JsonReader.stringOrNull(json, 'displayName') ??
        JsonReader.stringOrNull(json, 'name') ??
        (username.isNotEmpty ? username : 'Student');
    return MatchCandidate(
      id: JsonReader.stringOrNull(json, 'id'),
      username: username,
      displayName: displayName,
      avatar: JsonReader.stringOrNull(json, 'avatar'),
      course: JsonReader.stringOrNull(json, 'course'),
      branch: JsonReader.stringOrNull(json, 'branch'),
      passingYear: JsonReader.intOrNull(json, 'passingYear'),
      interests: [
        for (final item in JsonReader.listOrEmpty(json['interests']))
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ],
      bio: JsonReader.stringOrNull(json, 'bio'),
    );
  }

  final String? id;
  final String username;
  final String displayName;
  final String? avatar;
  final String? course;
  final String? branch;
  final int? passingYear;
  final List<String> interests;
  final String? bio;

  String get firstName {
    final clean = displayName.trim();
    if (clean.isEmpty) return username.isNotEmpty ? username : 'Student';
    final parts = clean.split(RegExp(r'\s+'));
    return parts.first;
  }
}

@immutable
class MatchQueueSnapshot {
  const MatchQueueSnapshot({
    required this.activity,
    required this.timePreference,
    this.optionalDetail,
    this.area,
    required this.joinedAtMs,
  });

  factory MatchQueueSnapshot.fromJson(Object? value) {
    final json = JsonReader.map(value, 'queued');
    return MatchQueueSnapshot(
      activity: JsonReader.stringOrNull(json, 'activity') ?? 'chat',
      timePreference: JsonReader.stringOrNull(json, 'timePreference') ?? 'now',
      optionalDetail: JsonReader.stringOrNull(json, 'optionalDetail'),
      area: JsonReader.stringOrNull(json, 'area'),
      joinedAtMs: JsonReader.intOr(
        json,
        'joinedAt',
        DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  final String activity;
  final String timePreference;
  final String? optionalDetail;
  final String? area;
  final int joinedAtMs;
}

@immutable
class MatchFoundPayload {
  const MatchFoundPayload({
    required this.matchId,
    required this.candidate,
    required this.activity,
    this.area,
    required this.timerSecs,
    this.compatibility,
    required this.expiresAtMs,
    this.awaitingOther = false,
    this.requestSent,
    this.partnerAccepted = false,
    this.requested = false,
  });

  factory MatchFoundPayload.fromJson(Object? value) {
    final json = JsonReader.map(value, 'matchFound');
    final rawCompat = json['compatibility'];
    return MatchFoundPayload(
      matchId: JsonReader.stringOrNull(json, 'matchId') ?? '',
      candidate: MatchCandidate.fromJson(json['candidate']),
      activity: JsonReader.stringOrNull(json, 'activity') ?? 'chat',
      area: JsonReader.stringOrNull(json, 'area'),
      timerSecs: JsonReader.intOr(json, 'timer', 30),
      compatibility: rawCompat is num ? rawCompat.toDouble() : null,
      expiresAtMs: JsonReader.intOr(
        json,
        'expiresAt',
        DateTime.now().millisecondsSinceEpoch + 30000,
      ),
      awaitingOther: JsonReader.boolOr(json, 'awaitingOther', false),
      requestSent: json['requestSent'] is bool ? json['requestSent'] as bool : null,
      partnerAccepted: JsonReader.boolOr(json, 'partnerAccepted', false),
      requested: JsonReader.boolOr(json, 'requested', false),
    );
  }

  final String matchId;
  final MatchCandidate candidate;
  final String activity;
  final String? area;
  final int timerSecs;
  final double? compatibility;
  final int expiresAtMs;
  final bool awaitingOther;
  final bool? requestSent;
  final bool partnerAccepted;
  final bool requested;

  MatchFoundPayload copyWith({
    bool? awaitingOther,
    Object? requestSent = _sentinel,
    bool? partnerAccepted,
    bool? requested,
  }) =>
      MatchFoundPayload(
        matchId: matchId,
        candidate: candidate,
        activity: activity,
        area: area,
        timerSecs: timerSecs,
        compatibility: compatibility,
        expiresAtMs: expiresAtMs,
        awaitingOther: awaitingOther ?? this.awaitingOther,
        requestSent: identical(requestSent, _sentinel)
            ? this.requestSent
            : requestSent as bool?,
        partnerAccepted: partnerAccepted ?? this.partnerAccepted,
        requested: requested ?? this.requested,
      );
}

@immutable
class MatchAcceptedPayload {
  const MatchAcceptedPayload({
    required this.matchId,
    required this.chatId,
    required this.internalId,
    required this.expiresAtMs,
    required this.activity,
    required this.candidate,
  });

  factory MatchAcceptedPayload.fromJson(Object? value) {
    final json = JsonReader.map(value, 'matchAccepted');
    final chatId = JsonReader.stringOrNull(json, 'chatId') ?? '';
    return MatchAcceptedPayload(
      matchId: JsonReader.stringOrNull(json, 'matchId') ?? '',
      chatId: chatId,
      internalId: JsonReader.stringOrNull(json, 'internalId') ?? chatId,
      expiresAtMs: JsonReader.intOr(
        json,
        'expiresAt',
        DateTime.now().millisecondsSinceEpoch + 86400000,
      ),
      activity: JsonReader.stringOrNull(json, 'activity') ?? 'chat',
      candidate: MatchCandidate.fromJson(json['candidate']),
    );
  }

  final String matchId;
  final String chatId;
  final String internalId;
  final int expiresAtMs;
  final String activity;
  final MatchCandidate candidate;
}

@immutable
class RecentMatchPayload {
  const RecentMatchPayload({
    required this.matchId,
    required this.candidate,
    required this.activity,
    this.chatId,
    this.expiresAtMs,
    required this.matchedAtMs,
  });

  factory RecentMatchPayload.fromJson(Object? value) {
    final json = JsonReader.map(value, 'recentMatch');
    return RecentMatchPayload(
      matchId: JsonReader.stringOrNull(json, 'matchId') ?? '',
      candidate: MatchCandidate.fromJson(json['candidate']),
      activity: JsonReader.stringOrNull(json, 'activity') ?? 'chat',
      chatId: JsonReader.stringOrNull(json, 'chatId'),
      expiresAtMs: JsonReader.intOrNull(json, 'expiresAt'),
      matchedAtMs: JsonReader.intOr(
        json,
        'matchedAt',
        DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  final String matchId;
  final MatchCandidate candidate;
  final String activity;
  final String? chatId;
  final int? expiresAtMs;
  final int matchedAtMs;
}

@immutable
class MatchQueueStats {
  const MatchQueueStats({
    this.count = 0,
    this.sameActivity = 0,
    this.avgWaitSecs = 60,
  });

  factory MatchQueueStats.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return MatchQueueStats(
      count: JsonReader.intOr(json, 'count', 0),
      sameActivity: JsonReader.intOr(json, 'sameActivity', 0),
      avgWaitSecs: JsonReader.intOr(json, 'avgWaitSecs', 60),
    );
  }

  final int count;
  final int sameActivity;
  final int avgWaitSecs;
}

@immutable
class MatchStateSnapshot {
  const MatchStateSnapshot({
    this.queued,
    this.pendingMatch,
    this.recentMatch,
    this.stats,
  });

  factory MatchStateSnapshot.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return MatchStateSnapshot(
      queued: json['queued'] is Map ? MatchQueueSnapshot.fromJson(json['queued']) : null,
      pendingMatch: json['pendingMatch'] is Map
          ? MatchFoundPayload.fromJson(json['pendingMatch'])
          : null,
      recentMatch: json['recentMatch'] is Map
          ? RecentMatchPayload.fromJson(json['recentMatch'])
          : null,
      stats: json['stats'] is Map ? MatchQueueStats.fromJson(json['stats']) : null,
    );
  }

  final MatchQueueSnapshot? queued;
  final MatchFoundPayload? pendingMatch;
  final RecentMatchPayload? recentMatch;
  final MatchQueueStats? stats;
}

@immutable
class InstantMatchChatState {
  const InstantMatchChatState({
    required this.matchId,
    required this.otherUserId,
    required this.activity,
    this.matchReason = '',
    required this.status,
    required this.isActive,
    this.endReason,
    this.endedById,
    this.endedAtMs,
    this.expiresAtMs,
    required this.createdAtMs,
    this.conversationId,
    this.unreadCount = 0,
  });

  factory InstantMatchChatState.fromJson(Object? value) {
    final json = JsonReader.map(value, 'instantMatchChatState');
    final status = InstantMatchChatStatus.parse(json['status']);
    return InstantMatchChatState(
      matchId: JsonReader.stringOrNull(json, 'matchId') ?? '',
      otherUserId: JsonReader.stringOrNull(json, 'otherUserId') ?? '',
      activity: JsonReader.stringOrNull(json, 'activity') ?? 'chat',
      matchReason: JsonReader.stringOrNull(json, 'matchReason') ?? '',
      status: status,
      isActive: JsonReader.boolOr(
        json,
        'isActive',
        status == InstantMatchChatStatus.active,
      ),
      endReason: InstantMatchEndReason.parse(json['endReason']),
      endedById: JsonReader.stringOrNull(json, 'endedById'),
      endedAtMs: JsonReader.intOrNull(json, 'endedAt'),
      expiresAtMs: JsonReader.intOrNull(json, 'expiresAt'),
      createdAtMs: JsonReader.intOr(
        json,
        'createdAt',
        DateTime.now().millisecondsSinceEpoch,
      ),
      conversationId: JsonReader.stringOrNull(json, 'conversationId'),
      unreadCount: JsonReader.intOr(json, 'unreadCount', 0),
    );
  }

  final String matchId;
  final String otherUserId;
  final String activity;
  final String matchReason;
  final InstantMatchChatStatus status;
  final bool isActive;
  final InstantMatchEndReason? endReason;
  final String? endedById;
  final int? endedAtMs;
  final int? expiresAtMs;
  final int createdAtMs;
  final String? conversationId;
  final int unreadCount;
}

@immutable
class InstantMatchStateResponse {
  const InstantMatchStateResponse({
    required this.state,
    this.chat,
  });

  factory InstantMatchStateResponse.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return InstantMatchStateResponse(
      state: MatchStateSnapshot.fromJson(json['state']),
      chat: json['chat'] is Map ? InstantMatchChatState.fromJson(json['chat']) : null,
    );
  }

  final MatchStateSnapshot state;
  final InstantMatchChatState? chat;
}

@immutable
class SearchingNowEntry {
  const SearchingNowEntry({
    required this.user,
    required this.activity,
    required this.timePreference,
    this.optionalDetail,
    this.area,
    required this.joinedAtMs,
  });

  factory SearchingNowEntry.fromJson(Object? value) {
    final json = JsonReader.map(value, 'searchingNowEntry');
    return SearchingNowEntry(
      user: MatchCandidate.fromJson(json['user']),
      activity: JsonReader.stringOrNull(json, 'activity') ?? 'chat',
      timePreference: JsonReader.stringOrNull(json, 'timePreference') ?? 'now',
      optionalDetail: JsonReader.stringOrNull(json, 'optionalDetail'),
      area: JsonReader.stringOrNull(json, 'area'),
      joinedAtMs: JsonReader.intOr(
        json,
        'joinedAt',
        DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  final MatchCandidate user;
  final String activity;
  final String timePreference;
  final String? optionalDetail;
  final String? area;
  final int joinedAtMs;
}

const Object _sentinel = Object();
