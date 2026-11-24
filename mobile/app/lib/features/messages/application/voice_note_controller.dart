import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/audio_playback.dart';
import '../../../core/media/voice_recorder.dart';

/// Fixed-capacity amplitude buffer notified out-of-band at 25 Hz so the live
/// waveform canvas repaints without rebuilding composer widgets every 40 ms.
class LiveWaveformBuffer extends ChangeNotifier {
  final List<double> _samples = List<double>.filled(
    VoiceRecorderLimits.waveformSamples,
    0.0,
    growable: false,
  );
  int _head = 0;

  int get length => _samples.length;

  /// Chronological sample access `[0 .. length - 1]` (oldest to newest).
  double operator [](int index) =>
      _samples[(_head + index) % _samples.length];

  List<double> snapshot() => List<double>.unmodifiable([
        for (var i = 0; i < _samples.length; i++) this[i],
      ]);

  void reset() {
    _samples.fillRange(0, _samples.length, 0.0);
    _head = 0;
    notifyListeners();
  }

  void push(double value) {
    _samples[_head] = value;
    _head = (_head + 1) % _samples.length;
    notifyListeners();
  }
}

/// Recording & review state for voice notes inside one chat composer.
@immutable
class VoiceNoteState {
  const VoiceNoteState({
    this.isRecording = false,
    this.isPaused = false,
    this.isStarting = false,
    this.isStopping = false,
    this.elapsed = Duration.zero,
    this.samples = const <double>[],
    this.keptTake,
    this.error,
  });

  final bool isRecording;
  final bool isPaused;
  final bool isStarting;
  final bool isStopping;
  final Duration elapsed;
  final List<double> samples;
  final RecordedVoiceTake? keptTake;
  final String? error;

  bool get isWarning =>
      isRecording &&
      elapsed >= VoiceRecorderLimits.maxDuration - VoiceRecorderLimits.warnBefore;

  Duration get remaining {
    final diff = VoiceRecorderLimits.maxDuration - elapsed;
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get hasKeptTake => keptTake != null;

  VoiceNoteState copyWith({
    bool? isRecording,
    bool? isPaused,
    bool? isStarting,
    bool? isStopping,
    Duration? elapsed,
    List<double>? samples,
    RecordedVoiceTake? keptTake,
    bool clearKeptTake = false,
    String? error,
    bool clearError = false,
  }) =>
      VoiceNoteState(
        isRecording: isRecording ?? this.isRecording,
        isPaused: isPaused ?? this.isPaused,
        isStarting: isStarting ?? this.isStarting,
        isStopping: isStopping ?? this.isStopping,
        elapsed: elapsed ?? this.elapsed,
        samples: samples ?? this.samples,
        keptTake: clearKeptTake ? null : (keptTake ?? this.keptTake),
        error: clearError ? null : (error ?? this.error),
      );
}

final voiceClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final voiceNoteControllerProvider = NotifierProvider.autoDispose
    .family<VoiceNoteController, VoiceNoteState, String>(
  VoiceNoteController.new,
);

/// Controls native voice recording, pause/continue capture segments, 40 ms
/// live 72-bar amplitude sampling, 5-minute auto-cap with 30 s warning pill,
/// and per-chat kept takes.
class VoiceNoteController extends Notifier<VoiceNoteState> {
  VoiceNoteController(this.conversationKey);

  final String conversationKey;

  Timer? _tickTimer;
  DateTime? _startedAt;
  Duration _accumulatedElapsed = Duration.zero;
  double _smoothed = 0.0;
  bool _disposed = false;
  bool _isRecording = false;
  bool _sampling = false;
  int _lastStateSecond = -1;
  bool _lastStateWarning = false;
  RecordedVoiceTake? _keptTake;
  final LiveWaveformBuffer _waveform = LiveWaveformBuffer();

  /// Repaints at 25 Hz directly on the waveform canvas without triggering
  /// widget rebuilds across `ChatInputBar`.
  LiveWaveformBuffer get waveformListenable => _waveform;

  VoiceRecorderBackend get _recorder => ref.read(voiceRecorderBackendProvider);
  AudioPlaybackController get _playback => ref.read(audioPlaybackProvider);
  DateTime Function() get _now => ref.read(voiceClockProvider);

  @override
  VoiceNoteState build() {
    _disposed = false;
    _isRecording = false;
    _sampling = false;
    _lastStateSecond = -1;
    _lastStateWarning = false;
    _keptTake = null;
    _startedAt = null;
    _accumulatedElapsed = Duration.zero;
    _waveform.reset();
    final recorder = _recorder;
    final playback = _playback;
    final maxSub = ref.read(recordMaxDurationEventsProvider).listen((_) {
      if (!_disposed && _isRecording) {
        unawaited(stopAndKeepTake());
      }
    });
    ref.onDispose(() {
      _disposed = true;
      _sampling = false;
      _tickTimer?.cancel();
      _tickTimer = null;
      unawaited(maxSub.cancel());
      if (_isRecording) {
        _isRecording = false;
        unawaited(recorder.cancel());
      }
      final kept = _keptTake;
      if (kept != null) {
        _keptTake = null;
        if (playback.activeId == 'draft_${kept.filePath}') {
          unawaited(playback.stopAll());
        }
        unawaited(recorder.deleteFile(kept.filePath));
      }
    });
    return const VoiceNoteState();
  }

  Duration _currentElapsed() {
    if (_startedAt == null || state.isPaused) {
      return _accumulatedElapsed;
    }
    return _accumulatedElapsed + _now().difference(_startedAt!);
  }

  void _startTicker() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(VoiceRecorderLimits.pushInterval, (_) {
      unawaited(_onSampleTick());
    });
  }

  /// Starts tap-to-record voice capture (`useVoiceRecorder.js`).
  Future<bool> startRecording() async {
    if (state.isRecording || state.isStarting) return false;
    state = state.copyWith(isStarting: true, clearError: true);

    final oldTake = state.keptTake;
    if (oldTake != null) {
      unawaited(_recorder.deleteFile(oldTake.filePath));
      _keptTake = null;
      state = state.copyWith(clearKeptTake: true);
    }

    await _playback.pause();
    if (_disposed) return false;

    final granted = await _recorder.requestPermission();
    if (_disposed) return false;
    if (!granted) {
      state = state.copyWith(
        isStarting: false,
        error: 'Microphone permission denied',
      );
      ref.read(toastsProvider).error('Microphone permission denied');
      return false;
    }

    try {
      await _recorder.start();
    } on Object {
      if (_disposed) return false;
      state = state.copyWith(
        isStarting: false,
        error: 'Could not start recording',
      );
      ref.read(toastsProvider).error('Could not start recording');
      return false;
    }

    if (_disposed) {
      unawaited(_recorder.cancel());
      return false;
    }

    _accumulatedElapsed = Duration.zero;
    _startedAt = _now();
    _smoothed = 0.0;
    _isRecording = true;
    _lastStateSecond = 0;
    _lastStateWarning = false;
    _waveform.reset();
    state = VoiceNoteState(
      isRecording: true,
      isPaused: false,
      elapsed: Duration.zero,
      samples: _waveform.snapshot(),
    );
    _startTicker();
    return true;
  }

  /// Pauses active recording while retaining the live take for continuation.
  Future<void> pauseRecording() async {
    if (!state.isRecording || state.isPaused || state.isStopping) return;
    _tickTimer?.cancel();
    _tickTimer = null;
    if (_startedAt != null) {
      _accumulatedElapsed += _now().difference(_startedAt!);
      _startedAt = null;
    }
    try {
      await _recorder.pause();
    } on Object {
      if (_disposed) return;
      _startedAt = _now();
      _startTicker();
      ref.read(toastsProvider).error('Could not pause recording');
      return;
    }
    if (_disposed) return;
    state = state.copyWith(
      isPaused: true,
      elapsed: _accumulatedElapsed,
    );
  }

  /// Resumes a paused recording on the same audio stream/file.
  Future<void> resumeRecording() async {
    if (!state.isRecording || !state.isPaused || state.isStopping) return;
    await _playback.pause();
    if (_disposed) return;
    try {
      await _recorder.resume();
    } on Object {
      if (_disposed) return;
      ref.read(toastsProvider).error('Could not resume recording');
      return;
    }
    if (_disposed) return;
    _startedAt = _now();
    state = state.copyWith(isPaused: false);
    _startTicker();
  }

  Future<void> _onSampleTick() async {
    if (_sampling ||
        _disposed ||
        !state.isRecording ||
        state.isPaused ||
        state.isStopping) {
      return;
    }
    _sampling = true;
    try {
      final elapsed = _currentElapsed();
      if (elapsed >= VoiceRecorderLimits.maxDuration) {
        await stopAndKeepTake();
        return;
      }
      final rawAmp = await _recorder.sampleAmplitude();
      if (_disposed || !state.isRecording || state.isPaused) return;
      _smoothed = VoiceRecorderLimits.smoothAmplitude(_smoothed, rawAmp);
      _waveform.push(_smoothed);

      // Update Riverpod widget state only when the 1-second timer label or
      // 30-second warning pill transitions (~1 Hz instead of 25 Hz).
      final sec = elapsed.inSeconds;
      final warning = elapsed >=
          VoiceRecorderLimits.maxDuration - VoiceRecorderLimits.warnBefore;
      if (sec != _lastStateSecond || warning != _lastStateWarning) {
        _lastStateSecond = sec;
        _lastStateWarning = warning;
        state = state.copyWith(
          elapsed: elapsed,
          samples: _waveform.snapshot(),
        );
      }
    } finally {
      _sampling = false;
    }
  }

  /// Stops recording and keeps the `.m4a` take for review if `>= 500 ms`.
  Future<RecordedVoiceTake?> stopAndKeepTake() async {
    if (!state.isRecording || state.isStopping) return state.keptTake;
    _tickTimer?.cancel();
    _tickTimer = null;
    final elapsed = _currentElapsed();
    _startedAt = null;
    _accumulatedElapsed = Duration.zero;
    state = state.copyWith(isStopping: true, isPaused: false);
    RecordedVoiceTake? take;
    try {
      take = await _recorder.stop();
    } on Object {
      take = null;
    }
    if (_disposed) {
      if (take != null) unawaited(_recorder.deleteFile(take.filePath));
      return null;
    }
    if (take == null ||
        elapsed < VoiceRecorderLimits.minDuration ||
        take.sizeBytes <= 0 ||
        take.sizeBytes > VoiceRecorderLimits.maxBytes) {
      if (take != null) unawaited(_recorder.deleteFile(take.filePath));
      if (take != null && take.sizeBytes > VoiceRecorderLimits.maxBytes) {
        ref.read(toastsProvider).error('Voice note must be 15 MB or less');
      } else {
        ref.read(toastsProvider).notice('Recording was too short.');
      }
      _isRecording = false;
      _keptTake = null;
      state = const VoiceNoteState();
      return null;
    }
    _isRecording = false;
    _keptTake = take;
    state = VoiceNoteState(
      isRecording: false,
      elapsed: Duration(milliseconds: (take.durationSec * 1000).round()),
      keptTake: take,
    );
    return take;
  }

  /// Finalizes an active or paused recording (if running) and hands the take to send.
  Future<RecordedVoiceTake?> finishForSend() async {
    if (state.isRecording) {
      await stopAndKeepTake();
    }
    return takeForSend();
  }

  /// Cancels an active recording cleanly without keeping a take.
  Future<void> cancelRecording() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    _startedAt = null;
    _accumulatedElapsed = Duration.zero;
    _isRecording = false;
    _keptTake = null;
    state = const VoiceNoteState();
    await _recorder.cancel();
  }

  /// Discards a reviewed voice take (or hands ownership to upload pipeline).
  Future<void> discardKeptTake({bool deleteFile = true}) async {
    final kept = state.keptTake;
    if (kept == null) return;
    _keptTake = null;
    if (_playback.activeId == 'draft_${kept.filePath}') {
      await _playback.stopAll();
    }
    if (_disposed) return;
    state = state.copyWith(clearKeptTake: true, elapsed: Duration.zero);
    if (deleteFile) {
      await _recorder.deleteFile(kept.filePath);
    }
  }

  /// Removes kept take reference after transferring file ownership to send.
  RecordedVoiceTake? takeForSend() {
    final kept = state.keptTake;
    if (kept == null) return null;
    _keptTake = null;
    state = state.copyWith(clearKeptTake: true, elapsed: Duration.zero);
    return kept;
  }
}
