import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// Public push configuration (`GET /api/push/config`).
@immutable
class PushConfig {
  const PushConfig({
    this.enabled = false,
    this.webPushPublicKey,
    this.web = false,
    this.android = false,
  });

  factory PushConfig.fromJson(Object? value) {
    final map = JsonReader.map(value, 'pushConfig');
    return PushConfig(
      enabled: JsonReader.boolOr(map, 'enabled', false),
      webPushPublicKey: JsonReader.stringOrNull(map, 'webPushPublicKey'),
      web: JsonReader.boolOr(map, 'web', false),
      android: JsonReader.boolOr(map, 'android', false),
    );
  }

  final bool enabled;
  final String? webPushPublicKey;
  final bool web;
  final bool android;
}

/// Per-category push notification preferences (`GET/PATCH /api/push/preferences`).
@immutable
class PushCategories {
  const PushCategories({
    this.messages = true,
    this.likes = true,
    this.comments = true,
    this.mentions = true,
    this.follows = true,
    this.activities = true,
    this.communities = true,
    this.instantMatchFollowing = true,
    this.instantMatchCollege = true,
  });

  factory PushCategories.fromJson(Object? value) {
    final map = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return PushCategories(
      messages: JsonReader.boolOr(map, 'messages', true),
      likes: JsonReader.boolOr(map, 'likes', true),
      comments: JsonReader.boolOr(map, 'comments', true),
      mentions: JsonReader.boolOr(map, 'mentions', true),
      follows: JsonReader.boolOr(map, 'follows', true),
      activities: JsonReader.boolOr(map, 'activities', true),
      communities: JsonReader.boolOr(map, 'communities', true),
      instantMatchFollowing: JsonReader.boolOr(map, 'instantMatchFollowing', true),
      instantMatchCollege: JsonReader.boolOr(map, 'instantMatchCollege', true),
    );
  }

  final bool messages;
  final bool likes;
  final bool comments;
  final bool mentions;
  final bool follows;
  final bool activities;
  final bool communities;

  /// "Someone you follow is looking for an Instant Match". Unlike the others
  /// this also gates the in-app alert: the server never stores these.
  final bool instantMatchFollowing;

  /// "Someone from your college is looking for an Instant Match" (same).
  final bool instantMatchCollege;

  bool byKey(String key) => switch (key) {
        'messages' => messages,
        'likes' => likes,
        'comments' => comments,
        'mentions' => mentions,
        'follows' => follows,
        'activities' => activities,
        'communities' => communities,
        'instantMatchFollowing' => instantMatchFollowing,
        'instantMatchCollege' => instantMatchCollege,
        _ => true,
      };

  PushCategories withKey(String key, bool value) => switch (key) {
        'messages' => copyWith(messages: value),
        'likes' => copyWith(likes: value),
        'comments' => copyWith(comments: value),
        'mentions' => copyWith(mentions: value),
        'follows' => copyWith(follows: value),
        'activities' => copyWith(activities: value),
        'communities' => copyWith(communities: value),
        'instantMatchFollowing' => copyWith(instantMatchFollowing: value),
        'instantMatchCollege' => copyWith(instantMatchCollege: value),
        _ => this,
      };

  PushCategories copyWith({
    bool? messages,
    bool? likes,
    bool? comments,
    bool? mentions,
    bool? follows,
    bool? activities,
    bool? communities,
    bool? instantMatchFollowing,
    bool? instantMatchCollege,
  }) =>
      PushCategories(
        messages: messages ?? this.messages,
        likes: likes ?? this.likes,
        comments: comments ?? this.comments,
        mentions: mentions ?? this.mentions,
        follows: follows ?? this.follows,
        activities: activities ?? this.activities,
        communities: communities ?? this.communities,
        instantMatchFollowing: instantMatchFollowing ?? this.instantMatchFollowing,
        instantMatchCollege: instantMatchCollege ?? this.instantMatchCollege,
      );

  @override
  bool operator ==(Object other) =>
      other is PushCategories &&
      other.messages == messages &&
      other.likes == likes &&
      other.comments == comments &&
      other.mentions == mentions &&
      other.follows == follows &&
      other.activities == activities &&
      other.communities == communities &&
      other.instantMatchFollowing == instantMatchFollowing &&
      other.instantMatchCollege == instantMatchCollege;

  @override
  int get hashCode => Object.hash(
        messages,
        likes,
        comments,
        mentions,
        follows,
        activities,
        communities,
        instantMatchFollowing,
        instantMatchCollege,
      );
}

/// Account-level push notification preferences (`GET/PATCH /api/push/preferences`).
@immutable
class PushPreferences {
  const PushPreferences({
    this.enabled = false,
    this.categories = const PushCategories(),
  });

  factory PushPreferences.fromJson(Object? value) {
    final map = JsonReader.map(value, 'pushPreferences');
    return PushPreferences(
      enabled: JsonReader.boolOr(map, 'enabled', false),
      categories: PushCategories.fromJson(map['categories']),
    );
  }

  final bool enabled;
  final PushCategories categories;

  PushPreferences copyWith({
    bool? enabled,
    PushCategories? categories,
  }) =>
      PushPreferences(
        enabled: enabled ?? this.enabled,
        categories: categories ?? this.categories,
      );
}
