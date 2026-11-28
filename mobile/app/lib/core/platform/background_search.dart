import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The Android foreground service that keeps an Instant Match search
/// connected while the app is in the background
/// (`app.meetifyy/background_search`, `BackgroundSearchService.kt`).
///
/// Injectable through [backgroundSearchPlatformProvider] so tests run without
/// a platform channel.
abstract interface class BackgroundSearchPlatform {
  /// Starts (or retitles) the service. False when Android refused it.
  Future<bool> start(String text);

  Future<void> stop();

  /// The notification's "Stop searching".
  Stream<void> get stopRequests;
}

class MethodChannelBackgroundSearch implements BackgroundSearchPlatform {
  MethodChannelBackgroundSearch() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onStopRequested') _stops.add(null);
    });
  }

  static const MethodChannel _channel = MethodChannel('app.meetifyy/background_search');
  final _stops = StreamController<void>.broadcast();

  @override
  Future<bool> start(String text) async {
    try {
      return await _channel.invokeMethod<bool>('start', {'text': text}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } on PlatformException {
      // Already stopped.
    } on MissingPluginException {
      // No platform (tests, desktop).
    }
  }

  @override
  Stream<void> get stopRequests => _stops.stream;
}

final backgroundSearchPlatformProvider = Provider<BackgroundSearchPlatform>(
  (ref) => MethodChannelBackgroundSearch(),
);
