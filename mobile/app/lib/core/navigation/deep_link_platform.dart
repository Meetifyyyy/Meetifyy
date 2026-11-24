import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Native Android App Links channel (`app.meetifyy/deep_links`).
abstract interface class DeepLinkPlatform {
  /// Returns and clears any App Link captured during cold start, or `null`.
  Future<String?> takeInitialLink();

  /// Stream of App Links delivered while the app is warm or resumed.
  Stream<String> get links;

  void dispose() {}
}

class MethodChannelDeepLinkPlatform implements DeepLinkPlatform {
  MethodChannelDeepLinkPlatform() {
    _channel.setMethodCallHandler(_onMethodCall);
  }

  static const MethodChannel _channel = MethodChannel('app.meetifyy/deep_links');
  final StreamController<String> _controller = StreamController<String>.broadcast();
  bool _disposed = false;

  Future<void> _onMethodCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'onLink') {
      final url = call.arguments;
      if (url is String && url.isNotEmpty) {
        _controller.add(url);
      }
    }
  }

  @override
  Future<String?> takeInitialLink() async {
    try {
      final url = await _channel.invokeMethod<String>('takeInitialLink');
      return (url != null && url.isNotEmpty) ? url : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Stream<String> get links => _controller.stream;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_controller.close());
  }
}

final deepLinkPlatformProvider = Provider<DeepLinkPlatform>((ref) {
  final platform = MethodChannelDeepLinkPlatform();
  ref.onDispose(platform.dispose);
  return platform;
});
