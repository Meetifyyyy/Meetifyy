import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:meetifyy_api/meetifyy_api.dart' show DeviceProver;

/// What the first frame needs, read natively while the engine started
/// (SessionVault.kt preloads it from `MainActivity.onCreate`).
@immutable
class LaunchSnapshot {
  const LaunchSnapshot({
    this.theme,
    this.session,
    this.profile,
    this.version,
    this.cacheDir,
    this.filesDir,
  });

  /// The saved theme choice (`light`, `dark`, `system`).
  final String? theme;

  /// The stored token pair (JSON), if signed in.
  final String? session;

  /// The saved profile (JSON), if signed in.
  final String? profile;

  /// The installed version name.
  final String? version;

  /// App-private cache directory path from `Context.cacheDir`.
  final String? cacheDir;

  /// App-private support/files directory path from `Context.filesDir`.
  final String? filesDir;

  static const empty = LaunchSnapshot();
}

/// The app's Keystore-backed session storage (SessionVault.kt), over a
/// channel served on a background thread, so neither the launch read nor a
/// token write waits for the busy main thread. Slots: [session], [profile].
class SessionVault {
  const SessionVault([this._channel = const MethodChannel('app.meetifyy/session')]);

  static const session = 'meetifyy.session.v1';
  static const profile = 'meetifyy.profile.v1';

  final MethodChannel _channel;

  /// The launch snapshot; [LaunchSnapshot.empty] when the platform cannot
  /// answer (another host, a broken store), which reads as signed out.
  Future<LaunchSnapshot> launch() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('launch');
      if (map == null) return LaunchSnapshot.empty;
      String? text(String key) => map[key] is String ? map[key]! as String : null;
      return LaunchSnapshot(
        theme: text('theme'),
        session: text('session'),
        profile: text('profile'),
        version: text('version'),
        cacheDir: text('cacheDir'),
        filesDir: text('filesDir'),
      );
    } on PlatformException {
      return LaunchSnapshot.empty;
    } on MissingPluginException {
      return LaunchSnapshot.empty;
    }
  }

  Future<String?> read(String slot) => _channel.invokeMethod<String>('read', {'slot': slot});

  /// Completes once the value is committed to disk.
  Future<void> write(String slot, String value) => _channel.invokeMethod<void>('write', {'slot': slot, 'value': value});

  Future<void> delete(String slot) => _channel.invokeMethod<void>('delete', {'slot': slot});

  /// [subject] signed by this phone's Keystore key ([DeviceProver]); null when
  /// the phone cannot sign right now.
  Future<String?> prove(String subject) async {
    try {
      return await _channel.invokeMethod<String>('prove', {'subject': subject});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
