import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Instagram's "Add to Story" composer through the native channel
/// (InstagramStoriesChannel.kt; the Capacitor app's InstagramStoriesPlugin).
class InstagramStories {
  const InstagramStories([this._channel = const MethodChannel('app.meetifyy/instagram_stories')]);

  final MethodChannel _channel;

  /// Whether this phone can take a story: Android with Instagram installed.
  Future<bool> isAvailable() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens Instagram's composer with [png] as the sticker over a gradient
  /// from [top] to [bottom]. Throws [InstagramStoriesError] with the native
  /// code (MISSING_APP_ID, INVALID_ASSET, INSTAGRAM_NOT_INSTALLED, FILE_ERROR,
  /// LAUNCH_FAILED).
  Future<void> share({required String appId, required Uint8List png, required String top, required String bottom}) async {
    try {
      await _channel.invokeMethod<void>('share', {'appId': appId, 'png': png, 'top': top, 'bottom': bottom});
    } on PlatformException catch (e) {
      throw InstagramStoriesError(e.code);
    } on MissingPluginException {
      throw const InstagramStoriesError('BRIDGE_FAILED');
    }
  }
}

class InstagramStoriesError implements Exception {
  const InstagramStoriesError(this.code);
  final String code;
  @override
  String toString() => 'InstagramStoriesError($code)';
}

final instagramStoriesProvider = Provider<InstagramStories>((ref) => const InstagramStories());
