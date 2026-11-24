import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// OS notification permission status (`platform/capacitor/push.js`).
enum PushPermissionStatus {
  granted,
  denied,
  prompt,
  unsupported;

  static PushPermissionStatus fromWire(String? raw) => switch (raw) {
        'granted' => PushPermissionStatus.granted,
        'denied' => PushPermissionStatus.denied,
        'prompt' => PushPermissionStatus.prompt,
        _ => PushPermissionStatus.unsupported,
      };
}

/// Platform abstraction for native Android FCM push registration, permission
/// management, notification channels, and notification tap payloads
/// (`app.meetifyy/push`).
abstract interface class PushPlatform {
  Future<bool> isConfigured();
  Future<PushPermissionStatus> getPermissionStatus();
  Future<PushPermissionStatus> requestPermission();
  Future<void> ensureChannels();
  Future<String?> getToken();
  Future<void> deleteToken();
  Future<void> clearDelivered();
  Future<void> openSettings();
  Future<Map<String, Object?>?> takeInitialTap();
  Stream<Map<String, Object?>> get notificationTaps;
  Stream<String> get tokenRefreshes;
  void dispose() {}
}

class MethodChannelPushPlatform implements PushPlatform {
  MethodChannelPushPlatform() {
    _channel.setMethodCallHandler(_onMethodCall);
  }

  static const MethodChannel _channel = MethodChannel('app.meetifyy/push');

  final StreamController<Map<String, Object?>> _tapController =
      StreamController<Map<String, Object?>>.broadcast();
  final StreamController<String> _tokenController =
      StreamController<String>.broadcast();
  bool _disposed = false;

  Future<void> _onMethodCall(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'onNotificationTap':
        final map = _coerceStringKeyMap(call.arguments);
        if (map != null) _tapController.add(map);
      case 'onTokenRefresh':
        final token = call.arguments;
        if (token is String && token.trim().isNotEmpty) {
          _tokenController.add(token.trim());
        }
    }
  }

  static Map<String, Object?>? _coerceStringKeyMap(Object? raw) {
    if (raw is! Map) return null;
    final out = <String, Object?>{};
    for (final entry in raw.entries) {
      if (entry.key is String) {
        out[entry.key as String] = entry.value;
      }
    }
    return out;
  }

  @override
  Future<bool> isConfigured() async {
    try {
      return await _channel.invokeMethod<bool>('isConfigured') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<PushPermissionStatus> getPermissionStatus() async {
    try {
      final raw = await _channel.invokeMethod<String>('getPermissionStatus');
      return PushPermissionStatus.fromWire(raw);
    } on PlatformException {
      return PushPermissionStatus.unsupported;
    } on MissingPluginException {
      return PushPermissionStatus.unsupported;
    }
  }

  @override
  Future<PushPermissionStatus> requestPermission() async {
    try {
      final raw = await _channel.invokeMethod<String>('requestPermission');
      return PushPermissionStatus.fromWire(raw);
    } on PlatformException {
      return PushPermissionStatus.denied;
    } on MissingPluginException {
      return PushPermissionStatus.unsupported;
    }
  }

  @override
  Future<void> ensureChannels() async {
    try {
      await _channel.invokeMethod<void>('ensureChannels');
    } on PlatformException {
      // Ignored.
    } on MissingPluginException {
      // Ignored in tests.
    }
  }

  @override
  Future<String?> getToken() async {
    try {
      final token = await _channel
          .invokeMethod<String>('getToken')
          .timeout(const Duration(seconds: 15), onTimeout: () => null);
      final trimmed = token?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> deleteToken() async {
    try {
      await _channel.invokeMethod<void>('deleteToken');
    } on PlatformException {
      // Ignored.
    } on MissingPluginException {
      // Ignored.
    }
  }

  @override
  Future<void> clearDelivered() async {
    try {
      await _channel.invokeMethod<void>('clearDelivered');
    } on PlatformException {
      // Ignored.
    } on MissingPluginException {
      // Ignored.
    }
  }

  @override
  Future<void> openSettings() async {
    try {
      await _channel.invokeMethod<void>('openSettings');
    } on PlatformException {
      // Ignored.
    } on MissingPluginException {
      // Ignored.
    }
  }

  @override
  Future<Map<String, Object?>?> takeInitialTap() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('takeInitialTap');
      return _coerceStringKeyMap(raw);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Stream<Map<String, Object?>> get notificationTaps => _tapController.stream;

  @override
  Stream<String> get tokenRefreshes => _tokenController.stream;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_tapController.close());
    unawaited(_tokenController.close());
  }
}

final pushPlatformProvider = Provider<PushPlatform>((ref) {
  final platform = MethodChannelPushPlatform();
  ref.onDispose(platform.dispose);
  return platform;
});
