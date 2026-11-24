import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Recorded voice note ready for preview or upload.
@immutable
class RecordedVoiceTake {
  const RecordedVoiceTake({
    required this.filePath,
    required this.durationSec,
    required this.sizeBytes,
    this.mimeType = 'audio/mp4',
  });

  final String filePath;
  final double durationSec;
  final int sizeBytes;
  final String mimeType;
}

/// Native recorder interface (`useVoiceRecorder.js`), overridable in tests.
abstract interface class VoiceRecorderBackend {
  Future<bool> requestPermission();
  Future<void> start();
  Future<void> pause();
  Future<void> resume();
  Future<double> sampleAmplitude();
  Future<RecordedVoiceTake?> stop();
  Future<void> cancel();
  Future<Uint8List> readBytes(String filePath);
  Future<void> deleteFile(String filePath);
}

class MethodChannelVoiceRecorderBackend implements VoiceRecorderBackend {
  MethodChannelVoiceRecorderBackend([
    this._channel = const MethodChannel('app.meetifyy/voice'),
  ]);

  final MethodChannel _channel;

  @override
  Future<bool> requestPermission() async {
    try {
      final has = await _channel.invokeMethod<bool>('hasPermission') ?? false;
      if (has) return true;
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> start() async {
    await _channel.invokeMethod<String>('startRecording');
  }

  @override
  Future<void> pause() async {
    try {
      await _channel.invokeMethod<void>('pauseRecording');
    } on MissingPluginException {
      // Ignore in widget tests without a plugin binding.
    }
  }

  @override
  Future<void> resume() async {
    try {
      await _channel.invokeMethod<void>('resumeRecording');
    } on MissingPluginException {
      // Ignore in widget tests without a plugin binding.
    }
  }

  @override
  Future<double> sampleAmplitude() async {
    try {
      final raw = await _channel.invokeMethod<double>('getAmplitude') ?? 0.0;
      return raw.clamp(0.0, 1.0);
    } on PlatformException {
      return 0.0;
    } on MissingPluginException {
      return 0.0;
    }
  }

  @override
  Future<RecordedVoiceTake?> stop() async {
    final map = await _channel.invokeMapMethod<String, Object?>('stopRecording');
    if (map == null) return null;
    final path = map['path'] as String?;
    final durationMs = (map['durationMs'] as num?)?.toInt() ?? 0;
    final sizeBytes = (map['sizeBytes'] as num?)?.toInt() ?? 0;
    final mimeType = (map['mimeType'] as String?) ?? 'audio/mp4';
    if (path == null || path.isEmpty || sizeBytes <= 0) return null;
    return RecordedVoiceTake(
      filePath: path,
      durationSec: math.max(0.1, durationMs / 1000.0),
      sizeBytes: sizeBytes,
      mimeType: mimeType,
    );
  }

  @override
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancelRecording');
    } on PlatformException {
      // Best-effort cleanup.
    } on MissingPluginException {
      // Ignore in widget tests.
    }
  }

  @override
  Future<Uint8List> readBytes(String filePath) => File(filePath).readAsBytes();

  @override
  Future<void> deleteFile(String filePath) async {
    try {
      final file = File(filePath);
      if (file.existsSync()) await file.delete();
    } on IOException {
      // Ignore best-effort cleanup.
    }
  }
}

/// Constants mirrored from `useVoiceRecorder.js` & `LiveWaveform.jsx`.
abstract final class VoiceRecorderLimits {
  static const Duration maxDuration = Duration(minutes: 5);
  static const Duration warnBefore = Duration(seconds: 30);
  static const Duration minDuration = Duration(milliseconds: 500);
  static const int maxBytes = 15 * 1024 * 1024;
  static const int waveformSamples = 72;
  static const Duration pushInterval = Duration(milliseconds: 40);

  /// Smooths instantaneous amplitude into a live waveform bar using the web's
  /// attack (`0.55`) / release (`0.22`) envelope.
  static double smoothAmplitude(double current, double target) {
    final factor = target > current ? 0.55 : 0.22;
    return (current + (target - current) * factor).clamp(0.0, 1.0);
  }
}

final voiceRecorderBackendProvider = Provider<VoiceRecorderBackend>(
  (ref) => MethodChannelVoiceRecorderBackend(),
);

/// Extracted video dimensions, duration, and first-frame JPEG poster path.
@immutable
class VideoMetadataResult {
  const VideoMetadataResult({
    required this.width,
    required this.height,
    required this.durationSeconds,
    this.thumbnailPath,
  });

  final int width;
  final int height;
  final double durationSeconds;
  final String? thumbnailPath;
}

/// Extracts video dimensions, duration, and a JPEG frame via Android's
/// `MediaMetadataRetriever` over `app.meetifyy/voice`. Results are cached in
/// an LRU-bounded map per [cacheKey] / [source] so scrolling never re-extracts.
class VideoMetadataExtractor {
  VideoMetadataExtractor([
    this._channel = const MethodChannel('app.meetifyy/voice'),
  ]);

  static const int maxCacheEntries = 120;

  final MethodChannel _channel;
  final Map<String, Future<VideoMetadataResult?>> _cache =
      <String, Future<VideoMetadataResult?>>{};

  Future<VideoMetadataResult?> extract(
    String source, {
    String? cacheKey,
    Map<String, String>? headers,
  }) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return Future<VideoMetadataResult?>.value();
    final key = (cacheKey != null && cacheKey.trim().isNotEmpty)
        ? cacheKey.trim()
        : trimmed;
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing;
      return existing;
    }

    final future = _runExtract(trimmed, cacheKey: key, headers: headers);
    _cache[key] = future;
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first)?.ignore();
    }
    unawaited(
      future.then(
        (res) {
          if (res == null) {
            _cache.remove(key)?.ignore();
          }
        },
        onError: (Object _) {
          _cache.remove(key)?.ignore();
        },
      ),
    );
    return future;
  }

  Future<void> clearCache() async {
    _cache.clear();
    try {
      await _channel.invokeMethod<void>('clearVideoThumbCache');
    } on PlatformException {
      // Best-effort cleanup.
    } on MissingPluginException {
      // Ignore in headless tests.
    }
  }

  Future<VideoMetadataResult?> _runExtract(
    String source, {
    required String cacheKey,
    Map<String, String>? headers,
  }) async {
    try {
      final clean = source.startsWith('file://')
          ? source.substring('file://'.length)
          : source;
      final map = await _channel.invokeMapMethod<String, Object?>(
        'extractVideoMetadata',
        <String, Object?>{
          'source': clean,
          'cacheKey': cacheKey,
          'headers': ?headers,
        },
      );
      if (map == null) return null;
      final width = (map['width'] as num?)?.toInt() ?? 0;
      final height = (map['height'] as num?)?.toInt() ?? 0;
      final durationMs = (map['durationMs'] as num?)?.toInt() ?? 0;
      final thumbPath = (map['thumbnailPath'] as String?)?.trim();
      return VideoMetadataResult(
        width: width,
        height: height,
        durationSeconds: math.max(0.0, durationMs / 1000.0),
        thumbnailPath:
            (thumbPath != null && thumbPath.isNotEmpty) ? thumbPath : null,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

final videoMetadataProvider = Provider<VideoMetadataExtractor>(
  (ref) => VideoMetadataExtractor(),
);
