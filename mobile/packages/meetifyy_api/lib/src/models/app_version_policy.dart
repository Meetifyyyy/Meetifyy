import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// `GET /api/app/version`: what each platform's installed app must and should
/// be (mobile/UpdateGate.jsx). The gate fails open: no answer, no gate.
@immutable
class AppVersionPolicy {
  const AppVersionPolicy({required this.android, required this.ios});

  factory AppVersionPolicy.fromJson(Object? value) {
    final json = JsonReader.map(value, 'version policy');
    return AppVersionPolicy(
      android: PlatformVersionPolicy.fromJson(json['android']),
      ios: PlatformVersionPolicy.fromJson(json['ios']),
    );
  }

  final PlatformVersionPolicy android;
  final PlatformVersionPolicy ios;
}

@immutable
class PlatformVersionPolicy {
  const PlatformVersionPolicy({this.minimumVersion, this.latestVersion, this.updateUrl});

  factory PlatformVersionPolicy.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const {};
    return PlatformVersionPolicy(
      minimumVersion: _version(json['minimumVersion']),
      latestVersion: _version(json['latestVersion']),
      updateUrl: JsonReader.stringOrNull(json, 'updateUrl'),
    );
  }

  static String? _version(Object? value) => value is String && value.isNotEmpty ? value : null;

  /// Below this the app is blocked until updated (null: no minimum).
  final String? minimumVersion;

  /// Below this the app is nudged to update.
  final String? latestVersion;

  /// The store page; null when unset on the server.
  final String? updateUrl;
}
