import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/voice_note_controller.dart';

/// Live 72-bar red waveform & recording transport controls matching the
/// transparent 3-piece floating composer (`LiveWaveform.jsx`).
class LiveWaveform extends StatelessWidget {
  const LiveWaveform({
    super.key,
    required this.state,
    this.samplesListenable,
    required this.onCancel,
    required this.onPause,
    required this.onResume,
    required this.onSendNow,
  });

  final VoiceNoteState state;
  final LiveWaveformBuffer? samplesListenable;
  final VoidCallback onCancel;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onSendNow;

  static String formatDuration(Duration d) {
    final total = math.max(0, d.inSeconds);
    final mins = total ~/ 60;
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const red = Color(0xFFEF4444);
    final pillFill = colors.isDark
        ? const Color(0xFF1D1D20)
        : const Color(0xFFF2F2F4);
    final pillBorder = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.09)
        : const Color.fromRGBO(0, 0, 0, 0.08);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Pressable(
              onTap: onCancel,
              semanticLabel: 'Cancel voice recording',
              pressedScale: 0.94,
              child: SizedBox.square(
                dimension: 46,
                child: GlassSurface(
                  tone: GlassTone.translucent,
                  shape: GlassShape.circle,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: red.withValues(alpha: colors.isDark ? 0.16 : 0.10),
                    ),
                    alignment: Alignment.center,
                    child: MeetifyyIcon(
                      MeetifyyIcons.trash2,
                      size: 20,
                      color: colors.danger,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 46,
                padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
                decoration: BoxDecoration(
                  color: pillFill,
                  borderRadius: BorderRadius.circular(23),
                  border: Border.all(
                    color: state.isPaused
                        ? pillBorder
                        : red.withValues(alpha: colors.isDark ? 0.34 : 0.24),
                  ),
                ),
                child: Row(
                  children: [
                    _RecordingPulseDot(paused: state.isPaused, color: red),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 42,
                      child: Text(
                        formatDuration(state.elapsed),
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        height: 26,
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _LiveWaveformPainter(
                              samples: state.samples,
                              samplesBuffer: samplesListenable,
                              color: state.isPaused
                                  ? red.withValues(alpha: 0.45)
                                  : red,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (state.isPaused)
                      Pressable(
                        onTap: onResume,
                        semanticLabel: 'Continue voice recording',
                        pressedScale: 0.92,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: red.withValues(
                              alpha: colors.isDark ? 0.24 : 0.14,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: const Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.mic,
                              size: 16,
                              color: red,
                            ),
                          ),
                        ),
                      )
                    else
                      Pressable(
                        onTap: onPause,
                        semanticLabel: 'Pause voice recording',
                        pressedScale: 0.92,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: colors.actionSecondaryBgActive,
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.pause,
                              size: 15,
                              color: colors.textMain,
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
              onTap: onSendNow,
              semanticLabel: 'Send voice message',
              pressedScale: 0.94,
              child: const SizedBox.square(
                dimension: 46,
                child: GlassSurface(
                  tone: GlassTone.primary,
                  shape: GlassShape.circle,
                  child: Center(
                    child: MeetifyyIcon(
                      MeetifyyIcons.send,
                      size: 20,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (state.isWarning || state.isPaused)
          Positioned(
            top: -34,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: GlassSurface(
                  tone: GlassTone.translucent,
                  shape: GlassShape.pill,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  child: Text(
                    state.isWarning
                        ? 'Stops at 5:00 · ${state.remaining.inSeconds}s left'
                        : 'Recording paused',
                    style: MeetifyyFonts.interStyle(
                      size: 12,
                      weight: FontWeight.w600,
                      color: state.isWarning ? red : colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RecordingPulseDot extends StatefulWidget {
  const _RecordingPulseDot({
    required this.paused,
    required this.color,
  });

  final bool paused;
  final Color color;

  @override
  State<_RecordingPulseDot> createState() => _RecordingPulseDotState();
}

class _RecordingPulseDotState extends State<_RecordingPulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    lowerBound: 0.35,
    upperBound: 1.0,
    value: 1.0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(_RecordingPulseDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paused != widget.paused) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.paused || reduce) {
      _pulse
        ..stop()
        ..value = widget.paused ? 0.45 : 1.0;
    } else if (!_pulse.isAnimating) {
      unawaited(_pulse.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _pulse,
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: widget.color,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

void unawaited(Future<void>? future) {}

class _LiveWaveformPainter extends CustomPainter {
  _LiveWaveformPainter({
    required this.samples,
    required this.samplesBuffer,
    required this.color,
  }) : super(repaint: samplesBuffer);

  final List<double> samples;
  final LiveWaveformBuffer? samplesBuffer;
  final Color color;

  final Paint _paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  @override
  void paint(Canvas canvas, Size size) {
    final count = samplesBuffer?.length ?? samples.length;
    if (count == 0 || size.isEmpty) return;
    final barWidth = math.max(1.8, (size.width / count) * 0.55);
    final step = size.width / count;
    final midY = size.height / 2;
    _paint
      ..color = color
      ..strokeWidth = barWidth;

    for (var i = 0; i < count; i++) {
      final amp =
          (samplesBuffer != null ? samplesBuffer![i] : samples[i]).clamp(0.06, 1.0);
      final h = math.max(barWidth, amp * size.height);
      final halfSpan = math.max(0.0, (h - barWidth) / 2);
      final cx = i * step + step / 2;
      canvas.drawLine(
        Offset(cx, midY - halfSpan),
        Offset(cx, midY + halfSpan),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveWaveformPainter old) =>
      old.samplesBuffer != samplesBuffer ||
      old.color != color ||
      (samplesBuffer == null && old.samples != samples);
}
