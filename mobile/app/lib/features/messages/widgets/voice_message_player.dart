import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/audio_playback.dart';
import '../../../core/media/media_providers.dart';

/// 32-bar voice note bubble & composer review player (`VoiceMessagePlayer.jsx`).
///
/// Renders `275 px` bubble width (or fills available width when [compact]),
/// circular Play/Pause button, interactive `44 px` tall scrub bar, elapsed /
/// total duration label, and `1× / 1.5× / 2×` speed toggle.
class VoiceMessagePlayer extends ConsumerStatefulWidget {
  const VoiceMessagePlayer({
    super.key,
    required this.playbackId,
    required this.sourceRef,
    this.durationSeconds = 0,
    this.isMe = false,
    this.compact = false,
    this.width = 275,
  });

  final String playbackId;
  final String? sourceRef;
  final double durationSeconds;
  final bool isMe;
  final bool compact;
  final double width;

  @override
  ConsumerState<VoiceMessagePlayer> createState() => _VoiceMessagePlayerState();
}

class _VoiceMessagePlayerState extends ConsumerState<VoiceMessagePlayer> {
  late List<double> _bars = generateVoiceWaveform(widget.playbackId);
  bool _resolving = false;

  AudioPlaybackController? _playback;
  AudioPlaybackController get _controller =>
      _playback ?? ref.read(audioPlaybackProvider);
  final ValueNotifier<int> _activeBarsNotifier = ValueNotifier<int>(0);
  bool _lastIsPlaying = false;
  double _lastSpeed = 1.0;
  String _lastTimeLabel = '0:00';
  int _lastTotalMs = 0;

  @override
  void initState() {
    super.initState();
    _syncSnapshot(notifyWidget: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ref.read(audioPlaybackProvider);
    if (!identical(_playback, next)) {
      _playback?.removeListener(_onPlaybackTick);
      _playback = next..addListener(_onPlaybackTick);
    }
    _syncSnapshot(notifyWidget: false);
  }

  @override
  void didUpdateWidget(VoiceMessagePlayer old) {
    super.didUpdateWidget(old);
    if (old.playbackId != widget.playbackId ||
        old.durationSeconds != widget.durationSeconds) {
      if (old.playbackId != widget.playbackId) {
        _bars = generateVoiceWaveform(widget.playbackId);
      }
      _syncSnapshot(notifyWidget: false);
    }
  }

  @override
  void dispose() {
    _playback?.removeListener(_onPlaybackTick);
    _activeBarsNotifier.dispose();
    super.dispose();
  }

  void _onPlaybackTick() {
    if (!mounted) return;
    _syncSnapshot(notifyWidget: true);
  }

  void _syncSnapshot({required bool notifyWidget}) {
    final playback = _controller;
    final isActive = playback.activeId == widget.playbackId;
    final isPlaying = isActive && playback.isPlaying;
    final fallbackMs = math.max(0, (widget.durationSeconds * 1000).round());
    final totalMs =
        isActive && playback.durationMs > 0 ? playback.durationMs : fallbackMs;
    final posMs = playback.positionMsFor(widget.playbackId);
    final fraction = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;
    final activeBars =
        ((fraction * _bars.length) + 0.5).floor().clamp(0, _bars.length);
    if (_activeBarsNotifier.value != activeBars) {
      _activeBarsNotifier.value = activeBars;
    }

    final timeLabel = ((isActive && (isPlaying || posMs > 0)) || posMs > 0)
        ? '${_formatMs(posMs)} / ${_formatMs(totalMs)}'
        : _formatMs(totalMs);
    final speed = playback.speed;

    final changed = isPlaying != _lastIsPlaying ||
        timeLabel != _lastTimeLabel ||
        totalMs != _lastTotalMs ||
        (speed - _lastSpeed).abs() >= 0.05;

    _lastIsPlaying = isPlaying;
    _lastSpeed = speed;
    _lastTimeLabel = timeLabel;
    _lastTotalMs = totalMs;

    if (notifyWidget && changed && mounted) {
      setState(() {});
    }
  }

  Future<String?> _resolvePlayableUrl() async {
    final raw = widget.sourceRef?.trim() ?? '';
    if (raw.isEmpty) return null;
    if (raw.startsWith('/') ||
        raw.startsWith('file://') ||
        raw.startsWith('http://') ||
        raw.startsWith('https://')) {
      return raw;
    }
    try {
      final signed = await ref.read(mediaSignerProvider).sign(raw);
      return signed?.toString();
    } on Object {
      return null;
    }
  }

  Future<void> _togglePlay() async {
    if (_resolving) return;
    final playback = _controller;
    if (playback.isPlayingId(widget.playbackId)) {
      await playback.pause();
      return;
    }
    setState(() => _resolving = true);
    try {
      final url = await _resolvePlayableUrl();
      if (!mounted) return;
      if (url == null || url.isEmpty) {
        ref.read(toastsProvider).error('Voice message unavailable');
        return;
      }
      final fallbackMs = (widget.durationSeconds * 1000).round();
      await playback.togglePlay(
        id: widget.playbackId,
        url: url,
        fallbackDurationMs: fallbackMs,
        onError: () {
          if (mounted) {
            ref.read(toastsProvider).error('Could not play voice message');
          }
        },
      );
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  static String _formatMs(int ms) {
    final totalSec = math.max(0, (ms / 1000).floor());
    final mins = totalSec ~/ 60;
    final secs = (totalSec % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  static String _speedLabel(double speed) {
    if ((speed - 1.5).abs() < 0.05) return '1.5×';
    if ((speed - 2.0).abs() < 0.05) return '2×';
    return '1×';
  }

  @override
  Widget build(BuildContext context) {
    final playback = _controller;
    final colors = context.colors;

    const indigoPrimary = Color(0xFF6366F1);
    final mutedWave = widget.isMe
        ? const Color(0x61FFFFFF)
        : (colors.isDark ? const Color(0x47FFFFFF) : const Color(0x33000000));
    final activeWave = widget.isMe ? const Color(0xFFFFFFFF) : indigoPrimary;
    final pillBg = widget.isMe
        ? const Color(0x2EFFFFFF)
        : (colors.isDark ? const Color(0x1AFFFFFF) : const Color(0x12000000));
    final speedFg = widget.isMe ? const Color(0xFFFFFFFF) : colors.textMain;
    final timeFg = widget.isMe
        ? const Color(0xD9FFFFFF)
        : (colors.isDark ? const Color(0xFFA1A1AA) : colors.textMuted);

    final playBtnBg = widget.isMe ? const Color(0xFFFFFFFF) : indigoPrimary;
    final playBtnFg = widget.isMe ? indigoPrimary : const Color(0xFFFFFFFF);
    final totalMs = _lastTotalMs;

    void scrubAt(double dx, double width) {
      if (width <= 0 || totalMs <= 0) return;
      final ratio = (dx / width).clamp(0.0, 1.0);
      unawaited(
        playback.seek(
          widget.playbackId,
          (ratio * totalMs).round(),
          durationMs: totalMs,
        ),
      );
    }

    return SizedBox(
      width: widget.compact ? null : widget.width,
      height: 36,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Pressable(
            onTap: () => unawaited(_togglePlay()),
            semanticLabel:
                _lastIsPlaying ? 'Pause voice message' : 'Play voice message',
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: playBtnBg,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: _resolving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: MeetifyySpinner(
                          size: 16,
                          color: playBtnFg,
                        ),
                      )
                    : MeetifyyIcon(
                        _lastIsPlaying ? MeetifyyIcons.pause : MeetifyyIcons.play,
                        size: 17,
                        color: playBtnFg,
                      ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 36,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) => scrubAt(
                            d.localPosition.dx,
                            constraints.maxWidth,
                          ),
                          onHorizontalDragUpdate: (d) => scrubAt(
                            d.localPosition.dx,
                            constraints.maxWidth,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: SizedBox(
                              width: constraints.maxWidth,
                              height: 31,
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _VoiceWaveformPainter(
                                    bars: _bars,
                                    activeBarsListenable: _activeBarsNotifier,
                                    activeColor: activeWave,
                                    inactiveColor: mutedWave,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    left: 1,
                    bottom: -2,
                    child: IgnorePointer(
                      child: Text(
                        _lastTimeLabel,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        style: MeetifyyFonts.interStyle(
                          size: 8.5,
                          weight: FontWeight.w600,
                          color: timeFg,
                          height: 1.0,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Pressable(
            onTap: () => unawaited(playback.cycleSpeed()),
            semanticLabel: 'Change playback speed',
            child: Container(
              width: 36,
              height: 22,
              decoration: BoxDecoration(
                color: pillBg,
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _speedLabel(_lastSpeed),
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: MeetifyyFonts.interStyle(
                    size: 10.5,
                    weight: FontWeight.w700,
                    color: speedFg,
                    height: 1.0,
                  ).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VoiceWaveformPainter extends CustomPainter {
  _VoiceWaveformPainter({
    required this.bars,
    required this.activeBarsListenable,
    required this.activeColor,
    required this.inactiveColor,
  }) : super(repaint: activeBarsListenable);

  final List<double> bars;
  final ValueListenable<int> activeBarsListenable;
  final Color activeColor;
  final Color inactiveColor;

  final Paint _paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.isEmpty) return;
    final count = bars.length;
    const gap = 2.0;
    final barW = ((size.width - gap * (count - 1)) / count).clamp(2.0, 3.5);
    final totalW = barW * count + gap * (count - 1);
    final startX = math.max(0.0, (size.width - totalW) / 2);
    final midY = size.height / 2;
    const maxBarH = 22.0;
    final activeBars = activeBarsListenable.value;

    _paint.strokeWidth = barW;

    for (var i = 0; i < count; i++) {
      final amp = bars[i].clamp(0.22, 1.0);
      final h = math.max(4.0, amp * maxBarH);
      final halfSpan = math.max(0.0, (h - barW) / 2);
      final cx = startX + i * (barW + gap) + barW / 2;
      _paint.color = i < activeBars ? activeColor : inactiveColor;
      canvas.drawLine(
        Offset(cx, midY - halfSpan),
        Offset(cx, midY + halfSpan),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(_VoiceWaveformPainter old) =>
      old.activeBarsListenable != activeBarsListenable ||
      old.bars != bars ||
      old.activeColor != activeColor ||
      old.inactiveColor != inactiveColor;
}
