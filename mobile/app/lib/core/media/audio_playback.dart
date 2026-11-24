import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'video_pool.dart';

/// Playback events emitted by [AudioPlaybackBackend].
sealed class AudioPlaybackEvent {
  const AudioPlaybackEvent(this.id);
  final String id;
}

final class AudioPreparedEvent extends AudioPlaybackEvent {
  const AudioPreparedEvent(super.id, this.durationMs);
  final int durationMs;
}

final class AudioProgressEvent extends AudioPlaybackEvent {
  const AudioProgressEvent(super.id, this.positionMs, this.durationMs);
  final int positionMs;
  final int durationMs;
}

final class AudioCompleteEvent extends AudioPlaybackEvent {
  const AudioCompleteEvent(super.id);
}

final class AudioErrorEvent extends AudioPlaybackEvent {
  const AudioErrorEvent(super.id);
}

/// Platform audio player backend, overridable in tests.
abstract interface class AudioPlaybackBackend {
  Stream<AudioPlaybackEvent> get events;
  Future<void> play({
    required String id,
    required String url,
    required double speed,
    required int positionMs,
  });
  Future<void> pause();
  Future<void> seekTo(int positionMs);
  Future<void> setSpeed(double speed);
  Future<void> stop();
}

class MethodChannelAudioPlaybackBackend implements AudioPlaybackBackend {
  MethodChannelAudioPlaybackBackend([
    this._channel = const MethodChannel('app.meetifyy/voice'),
  ]) {
    _ensureHandlerAttached();
  }

  final MethodChannel _channel;
  final _controller = StreamController<AudioPlaybackEvent>.broadcast();
  final _maxDurationController = StreamController<void>.broadcast();
  bool _handlerAttached = false;

  void _ensureHandlerAttached() {
    if (_handlerAttached) return;
    try {
      _channel.setMethodCallHandler(_onCall);
      _handlerAttached = true;
    } on AssertionError {
      // No Flutter binding yet in pure Dart unit tests; retry on first use.
    }
  }

  @override
  Stream<AudioPlaybackEvent> get events => _controller.stream;

  /// Emits when native recording hits the maximum duration cap.
  Stream<void> get recordMaxDurationEvents => _maxDurationController.stream;

  Future<void> _onCall(MethodCall call) async {
    if (call.method == 'onRecordMaxDuration') {
      if (!_maxDurationController.isClosed) {
        _maxDurationController.add(null);
      }
      return;
    }
    final args = call.arguments;
    if (args is! Map) return;
    final id = args['id'] as String?;
    if (id == null || id.isEmpty) return;
    switch (call.method) {
      case 'onPrepared':
        _controller.add(
          AudioPreparedEvent(id, (args['durationMs'] as num?)?.toInt() ?? 0),
        );
      case 'onProgress':
        _controller.add(
          AudioProgressEvent(
            id,
            (args['positionMs'] as num?)?.toInt() ?? 0,
            (args['durationMs'] as num?)?.toInt() ?? 0,
          ),
        );
      case 'onComplete':
        _controller.add(AudioCompleteEvent(id));
      case 'onError':
        _controller.add(AudioErrorEvent(id));
    }
  }

  @override
  Future<void> play({
    required String id,
    required String url,
    required double speed,
    required int positionMs,
  }) async {
    _ensureHandlerAttached();
    await _channel.invokeMethod<void>('play', {
      'id': id,
      'url': url,
      'speed': speed,
      'positionMs': positionMs,
    });
  }

  @override
  Future<void> pause() async {
    _ensureHandlerAttached();
    try {
      await _channel.invokeMethod<void>('pause');
    } on MissingPluginException {
      // Ignore in widget tests.
    }
  }

  @override
  Future<void> seekTo(int positionMs) async {
    _ensureHandlerAttached();
    try {
      await _channel.invokeMethod<void>('seekTo', {'positionMs': positionMs});
    } on MissingPluginException {
      // Ignore in widget tests.
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    _ensureHandlerAttached();
    try {
      await _channel.invokeMethod<void>('setSpeed', {'speed': speed});
    } on MissingPluginException {
      // Ignore in widget tests.
    }
  }

  @override
  Future<void> stop() async {
    _ensureHandlerAttached();
    try {
      await _channel.invokeMethod<void>('stopPlayback');
    } on MissingPluginException {
      // Ignore in widget tests.
    } on PlatformException {
      // Ignore best-effort stop errors.
    }
  }

  void dispose() {
    unawaited(_controller.close());
    unawaited(_maxDurationController.close());
  }
}

/// Deterministic 32-bar seeded waveform matching `VoiceMessagePlayer.jsx`
/// (`NUM_BARS = 32`, amplitudes `0.22..1.0`).
List<double> generateVoiceWaveform(String seedStr, {int bars = 32}) {
  if (seedStr.isEmpty) {
    const preset = [
      32, 48, 64, 82, 55, 72, 95, 68, 42, 58, 76, 92, 64, 88, 100, 72,
      54, 68, 84, 48, 62, 92, 78, 58, 72, 88, 62, 44, 52, 38, 28, 22,
    ];
    return List<double>.unmodifiable(
      [for (final p in preset.take(bars)) p / 100.0],
    );
  }
  var hash = 0;
  for (var i = 0; i < seedStr.length; i++) {
    hash = ((hash << 5) - hash + seedStr.codeUnitAt(i)).toSigned(32);
  }
  final seed = hash.abs();
  final out = <double>[];
  for (var i = 0; i < bars; i++) {
    final norm = bars > 1 ? i / (bars - 1) : 0.0;
    final envelope = math.sin(norm * math.pi) * 0.45 + 0.55;
    final wave1 = math.sin((i + 1) * 0.58 + (seed % 97) * 0.11);
    final wave2 = math.cos((i + 1) * 0.92 + (seed % 67) * 0.14);
    final wave3 = math.sin((i + 1) * 1.55 + (seed % 43) * 0.07);
    final raw = (0.5 * wave1 + 0.35 * wave2 + 0.15 * wave3).abs();
    final modulated = (raw * envelope).clamp(0.0, 1.0);
    final pct = (22 + 78 * modulated).round();
    out.add((pct / 100.0).clamp(0.22, 1.0));
  }
  return List<double>.unmodifiable(out);
}

/// Shared coordinator ensuring only one voice note plays at a time and
/// integrating with [FeedVideoRegistry] at [PlaybackPriority.voice].
class AudioPlaybackController extends ChangeNotifier {
  AudioPlaybackController({
    required this.backend,
    required this.videoRegistry,
  }) {
    _sub = backend.events.listen(_onEvent);
    _unregisterPool = videoRegistry.register(
      'voice_audio_player',
      PlaybackHandle(
        priority: PlaybackPriority.voice,
        isPlaying: () => _playing,
        pause: () => unawaited(pause()),
      ),
    );
  }

  static const speeds = <double>[1.0, 1.5, 2.0];

  final AudioPlaybackBackend backend;
  final FeedVideoRegistry videoRegistry;
  StreamSubscription<AudioPlaybackEvent>? _sub;
  VoidCallback? _unregisterPool;

  final Map<String, int> _pendingPositions = <String, int>{};

  String? _activeId;
  bool _playing = false;
  int _positionMs = 0;
  int _durationMs = 0;
  double _speed = 1.0;
  VoidCallback? _onErrorRetry;

  String? get activeId => _activeId;
  bool get isPlaying => _playing;
  int get positionMs => _positionMs;
  int get durationMs => _durationMs;
  double get speed => _speed;

  bool isPlayingId(String id) => _activeId == id && _playing;

  int positionMsFor(String id) =>
      _activeId == id ? _positionMs : (_pendingPositions[id] ?? 0);

  void _onEvent(AudioPlaybackEvent event) {
    if (event.id != _activeId) return;
    switch (event) {
      case AudioPreparedEvent(:final durationMs):
        if (durationMs > 0) _durationMs = durationMs;
        notifyListeners();
      case AudioProgressEvent(:final positionMs, :final durationMs):
        _positionMs = positionMs;
        if (durationMs > 0) _durationMs = durationMs;
        notifyListeners();
      case AudioCompleteEvent():
        _playing = false;
        _positionMs = 0;
        _pendingPositions.remove(event.id);
        videoRegistry.notifyPause('voice_audio_player');
        notifyListeners();
      case AudioErrorEvent():
        _playing = false;
        videoRegistry.notifyPause('voice_audio_player');
        final retry = _onErrorRetry;
        _onErrorRetry = null;
        retry?.call();
        notifyListeners();
    }
  }

  Future<void> togglePlay({
    required String id,
    required String url,
    int fallbackDurationMs = 0,
    VoidCallback? onError,
  }) async {
    if (_activeId == id && _playing) {
      await pause();
      return;
    }
    if (!videoRegistry.requestPlay('voice_audio_player')) return;
    if (_activeId != id) {
      _positionMs = _pendingPositions.remove(id) ?? 0;
      _durationMs = fallbackDurationMs;
    } else if (_durationMs <= 0 && fallbackDurationMs > 0) {
      _durationMs = fallbackDurationMs;
    }
    _activeId = id;
    _playing = true;
    _onErrorRetry = onError;
    notifyListeners();
    try {
      await backend.play(
        id: id,
        url: url,
        speed: _speed,
        positionMs: _positionMs,
      );
    } on Object {
      _playing = false;
      videoRegistry.notifyPause('voice_audio_player');
      notifyListeners();
      onError?.call();
    }
  }

  Future<void> pause() async {
    if (!_playing) return;
    _playing = false;
    videoRegistry.notifyPause('voice_audio_player');
    notifyListeners();
    await backend.pause();
  }

  Future<void> seek(String id, int positionMs, {int? durationMs}) async {
    if (_activeId == id) {
      final maxMs = _durationMs > 0 ? _durationMs : (durationMs ?? 0);
      _positionMs =
          maxMs > 0 ? positionMs.clamp(0, maxMs) : math.max(0, positionMs);
      _pendingPositions[id] = _positionMs;
      notifyListeners();
      await backend.seekTo(_positionMs);
      return;
    }

    // Seeking a different voice note: pause/stop any active playback first so
    // the active track never jumps or keeps playing while UI reflects pause.
    final hadActive = _activeId != null;
    if (_playing || hadActive) {
      _playing = false;
      videoRegistry.notifyPause('voice_audio_player');
      await backend.stop();
    }
    final maxMs = durationMs ?? 0;
    final clamped =
        maxMs > 0 ? positionMs.clamp(0, maxMs) : math.max(0, positionMs);
    _activeId = id;
    _durationMs = maxMs;
    _positionMs = clamped;
    _pendingPositions[id] = clamped;
    notifyListeners();
  }

  Future<void> cycleSpeed() async {
    final idx = speeds.indexWhere((s) => (s - _speed).abs() < 0.05);
    _speed = speeds[(idx + 1) % speeds.length];
    notifyListeners();
    await backend.setSpeed(_speed);
  }

  Future<void> stopAll() async {
    _playing = false;
    _activeId = null;
    _positionMs = 0;
    _pendingPositions.clear();
    _onErrorRetry = null;
    videoRegistry.notifyPause('voice_audio_player');
    notifyListeners();
    await backend.stop();
  }

  @override
  void dispose() {
    _unregisterPool?.call();
    unawaited(_sub?.cancel());
    unawaited(backend.stop());
    super.dispose();
  }
}

final audioPlaybackBackendProvider = Provider<AudioPlaybackBackend>((ref) {
  final backend = MethodChannelAudioPlaybackBackend();
  ref.onDispose(backend.dispose);
  return backend;
});

final recordMaxDurationEventsProvider = Provider<Stream<void>>((ref) {
  final backend = ref.watch(audioPlaybackBackendProvider);
  if (backend is MethodChannelAudioPlaybackBackend) {
    return backend.recordMaxDurationEvents;
  }
  return const Stream<void>.empty();
});

final audioPlaybackProvider = Provider<AudioPlaybackController>((ref) {
  final controller = AudioPlaybackController(
    backend: ref.watch(audioPlaybackBackendProvider),
    videoRegistry: ref.watch(feedVideoRegistryProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});
