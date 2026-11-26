import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../auth_palette.dart';
import '../mascot_speech_bubble.dart';

/// Optional one-shot physical gesture played by [SignupMascotCompanion] when a
/// contextual signup cue enters.
enum SignupMascotReaction { none, wave, wink, winkAndHop, celebrate }

/// Contextual speech, gaze, expression, and body-language directive emitted by
/// each signup step to the persistent [SignupMascotCompanion].
@immutable
class SignupMascotCue {
  const SignupMascotCue({
    required this.id,
    required this.message,
    this.expression = MascotExpression.warm,
    this.gaze = const Offset(0.24, 0.24),
    this.bodyTiltDeg = 0.0,
    this.bodyYaw = 0.12,
    this.eyesClosed = false,
    this.lookAwaySide = 0.0,
    this.reaction = SignupMascotReaction.none,
  });

  /// Stable semantic identifier for deduplicating cues and triggering one-shot
  /// reactions only when the interaction state meaningfully changes.
  final String id;

  /// Friendly, concise line shown in the mascot's speech bubble.
  final String message;

  final MascotExpression expression;

  /// Normalized eye gaze where positive `x` looks right toward the speech
  /// bubble and positive `y` looks down toward the form fields.
  final Offset gaze;

  final double bodyTiltDeg;
  final double bodyYaw;
  final bool eyesClosed;
  final double lookAwaySide;
  final SignupMascotReaction reaction;

  static const initialStep1 = SignupMascotCue(
    id: 'step1_intro',
    message: 'Hey there! What should we call you?',
    expression: MascotExpression.warm,
    gaze: Offset(0.24, 0.30),
    bodyTiltDeg: 3.2,
    bodyYaw: 0.14,
    reaction: SignupMascotReaction.wave,
  );

  @override
  bool operator ==(Object other) =>
      other is SignupMascotCue &&
      other.id == id &&
      other.message == message &&
      other.expression == expression &&
      other.gaze == gaze &&
      other.bodyTiltDeg == bodyTiltDeg &&
      other.bodyYaw == bodyYaw &&
      other.eyesClosed == eyesClosed &&
      other.lookAwaySide == lookAwaySide &&
      other.reaction == reaction;

  @override
  int get hashCode => Object.hash(
        id,
        message,
        expression,
        gaze,
        bodyTiltDeg,
        bodyYaw,
        eyesClosed,
        lookAwaySide,
        reaction,
      );
}

/// Persistent interactive Meetifyy mascot & sculpted speech bubble rendered
/// above the signup step switcher.
///
/// Stays mounted across Steps 1–6 and `SignupFinishing` so the mascot never
/// resets, flickers, or jumps between steps—only its expression, gaze, body
/// language, and speech bubble transition smoothly in sync with what the user
/// is filling out.
class SignupMascotCompanion extends StatefulWidget {
  const SignupMascotCompanion({
    super.key,
    required this.cueListenable,
    this.hero = false,
  });

  final ValueListenable<SignupMascotCue> cueListenable;

  /// The finishing screen: the mascot large and alive (blinks, reactions)
  /// under its bubble, centred, instead of the small still one beside the
  /// form.
  final bool hero;

  @override
  State<SignupMascotCompanion> createState() => _SignupMascotCompanionState();
}

class _SignupMascotCompanionState extends State<SignupMascotCompanion>
    with TickerProviderStateMixin {
  final MeetifyyMascotController _mascotController = MeetifyyMascotController();
  late final ValueNotifier<MascotChoreography> _choreography;

  // Drives the smooth bump-out -> swap -> bump-in of speech text.
  late final AnimationController _bubbleSwap = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1.0,
  );

  // Subtle tactile micro-bump when the user taps the mascot directly.
  late final AnimationController _tapBump = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  late SignupMascotCue _activeCue;
  late String _displayedMessage;
  String? _pendingMessage;
  String _lastReactionId = '';
  bool _reduceMotion = false;
  bool _playedInitialReaction = false;

  @override
  void initState() {
    super.initState();
    _activeCue = widget.cueListenable.value;
    _displayedMessage = _activeCue.message;
    _choreography = ValueNotifier<MascotChoreography>(_choreoFor(_activeCue));
    widget.cueListenable.addListener(_onCueChanged);
    _bubbleSwap.addStatusListener(_onBubbleSwapStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!_playedInitialReaction) {
      _playedInitialReaction = true;
      _lastReactionId = _activeCue.id;
      if (!_reduceMotion && _activeCue.reaction != SignupMascotReaction.none) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_reduceMotion) {
            _playReaction(_activeCue.reaction);
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(SignupMascotCompanion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cueListenable != widget.cueListenable) {
      oldWidget.cueListenable.removeListener(_onCueChanged);
      widget.cueListenable.addListener(_onCueChanged);
      _onCueChanged();
    }
  }

  @override
  void dispose() {
    widget.cueListenable.removeListener(_onCueChanged);
    _bubbleSwap
      ..removeStatusListener(_onBubbleSwapStatus)
      ..dispose();
    _tapBump.dispose();
    _choreography.dispose();
    super.dispose();
  }

  static MascotChoreography _choreoFor(SignupMascotCue cue) => MascotChoreography(
        gazeX: cue.gaze.dx,
        gazeY: cue.gaze.dy,
        bodyTiltDeg: cue.bodyTiltDeg,
        bodyYaw: cue.bodyYaw,
        expression: cue.expression,
      );

  void _onCueChanged() {
    final next = widget.cueListenable.value;
    if (next == _activeCue) return;
    final prev = _activeCue;
    _activeCue = next;

    _choreography.value = _choreoFor(next);

    if (next.id != _lastReactionId) {
      _lastReactionId = next.id;
      if (!_reduceMotion && next.reaction != SignupMascotReaction.none) {
        _playReaction(next.reaction);
      }
    }

    if (next.message != _displayedMessage) {
      if (_reduceMotion) {
        _pendingMessage = null;
        _displayedMessage = next.message;
        _bubbleSwap.value = 1.0;
      } else {
        _pendingMessage = next.message;
        if (_bubbleSwap.status != AnimationStatus.reverse) {
          _bubbleSwap.duration = const Duration(milliseconds: 130);
          unawaited(_bubbleSwap.reverse());
        }
      }
    }

    if (prev.eyesClosed != next.eyesClosed ||
        prev.lookAwaySide != next.lookAwaySide ||
        prev.expression != next.expression ||
        prev.message != next.message) {
      if (mounted) setState(() {});
    }
  }

  void _onBubbleSwapStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _pendingMessage != null && mounted) {
      setState(() {
        _displayedMessage = _pendingMessage!;
        _pendingMessage = null;
      });
      _bubbleSwap.duration = const Duration(milliseconds: 280);
      unawaited(_bubbleSwap.forward(from: 0));
    }
  }

  void _playReaction(SignupMascotReaction reaction) {
    switch (reaction) {
      case SignupMascotReaction.none:
        break;
      case SignupMascotReaction.wave:
        _mascotController.wave();
      case SignupMascotReaction.wink:
        _mascotController.wink();
      case SignupMascotReaction.winkAndHop:
        _mascotController.winkAndHop();
      case SignupMascotReaction.celebrate:
        _mascotController.celebrate();
    }
  }

  void _handleMascotTap() {
    if (_reduceMotion) return;
    unawaited(_tapBump.forward(from: 0));
  }

  double _bubbleScale() {
    final v = _bubbleSwap.value;
    final bool entering = _bubbleSwap.status != AnimationStatus.reverse;
    final double swapScale;
    if (entering) {
      // Smooth elastic bump-in: 0.78 -> 1.035 -> 1.0 (matches AppOpen & Login)
      if (v < 0.72) {
        final k = Curves.easeOutCubic.transform((v / 0.72).clamp(0.0, 1.0));
        swapScale = 0.78 + (1.035 - 0.78) * k;
      } else {
        final k = Curves.easeInOut.transform(((v - 0.72) / 0.28).clamp(0.0, 1.0));
        swapScale = 1.035 + (1.0 - 1.035) * k;
      }
    } else {
      final k = Curves.easeInCubic.transform((1.0 - v).clamp(0.0, 1.0));
      swapScale = 1.0 - 0.14 * k;
    }

    final tapPulse = _tapBump.isAnimating
        ? math.sin(_tapBump.value * math.pi) * 0.045
        : 0.0;
    return swapScale + tapPulse;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = AuthPalette.of(colors);
    final isDark = colors.isDark;
    final size = MediaQuery.sizeOf(context);
    final kb = KeyboardInset.of(context);
    final kbT = (kb / 200.0).clamp(0.0, 1.0);
    final isCompactScreen = size.height < 660 || size.width < 360;

    final restMascotSize = isCompactScreen ? 60.0 : 68.0;
    final mascotSize = ui.lerpDouble(restMascotSize, 52.0, kbT)!;
    final restBottomGap = isCompactScreen ? 12.0 : 16.0;
    final bottomGap = ui.lerpDouble(restBottomGap, 8.0, kbT)!;
    final compactBubble = isCompactScreen || kbT > 0.35;

    final bubbleFill = isDark ? const Color(0xFF2B2936) : const Color(0xFFF3F4FA);
    final bubbleBorder = isDark ? const Color(0xFF403D52) : const Color(0xFFE1E3EE);
    final bubbleShadow = isDark ? const Color(0x52000000) : const Color(0x160F172A);

    if (widget.hero) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: Listenable.merge([_bubbleSwap, _tapBump]),
              builder: (context, child) {
                final v = _bubbleSwap.value;
                return Opacity(
                  opacity: _reduceMotion ? 1.0 : Curves.easeOut.transform(v.clamp(0.0, 1.0)),
                  child: Transform.scale(
                    scale: _reduceMotion ? 1.0 : _bubbleScale(),
                    alignment: Alignment.bottomCenter,
                    child: child,
                  ),
                );
              },
              child: MascotSpeechBubble(
                text: _displayedMessage,
                fillColor: bubbleFill,
                borderColor: bubbleBorder,
                shadowColor: bubbleShadow,
                textColor: palette.text,
                tailSide: MascotBubbleTailSide.bottom,
                fontSize: 14.4,
                maxLines: 2,
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 132,
              height: 132,
              child: MeetifyyMascot(
                size: 132,
                animate: !_reduceMotion,
                interactive: true,
                expressive: true,
                grounded: true,
                expression: _activeCue.expression,
                choreography: _choreography,
                controller: _mascotController,
                onTap: _handleMascotTap,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: mascotSize,
            height: mascotSize,
            child: MeetifyyMascot(
              size: mascotSize,
              animate: false,
              interactive: true,
              expressive: true,
              grounded: true,
              eyesClosed: _activeCue.eyesClosed,
              lookAwaySide: _activeCue.lookAwaySide,
              expression: _activeCue.expression,
              choreography: _choreography,
              controller: _mascotController,
              onTap: _handleMascotTap,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: AnimatedBuilder(
                animation: Listenable.merge([_bubbleSwap, _tapBump]),
                builder: (context, child) {
                  final v = _bubbleSwap.value;
                  final opacity = _reduceMotion
                      ? 1.0
                      : Curves.easeOut.transform(v.clamp(0.0, 1.0));
                  final scale = _reduceMotion ? 1.0 : _bubbleScale();
                  final dx = _reduceMotion ? 0.0 : -5.0 * (1.0 - v);
                  return Opacity(
                    opacity: opacity,
                    child: Transform.translate(
                      offset: Offset(dx, 0),
                      child: Transform.scale(
                        scale: scale,
                        alignment: Alignment.centerLeft,
                        child: child,
                      ),
                    ),
                  );
                },
                child: MascotSpeechBubble(
                  text: _displayedMessage,
                  fillColor: bubbleFill,
                  borderColor: bubbleBorder,
                  shadowColor: bubbleShadow,
                  textColor: palette.text,
                  tailSide: MascotBubbleTailSide.left,
                  compact: compactBubble,
                  fontSize: compactBubble ? 13.0 : 13.8,
                  maxLines: 2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
