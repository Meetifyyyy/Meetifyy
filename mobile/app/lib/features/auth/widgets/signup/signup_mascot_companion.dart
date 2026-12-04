import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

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
    message: "Hey! What's your name?",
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

  // Subtle tactile micro-bump when the user taps the mascot directly.
  late final AnimationController _tapBump = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  late SignupMascotCue _activeCue;
  String _lastReactionId = '';
  bool _reduceMotion = false;
  bool _playedInitialReaction = false;

  @override
  void initState() {
    super.initState();
    _activeCue = widget.cueListenable.value;
    _choreography = ValueNotifier<MascotChoreography>(_choreoFor(_activeCue));
    widget.cueListenable.addListener(_onCueChanged);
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

    if (prev.eyesClosed != next.eyesClosed ||
        prev.lookAwaySide != next.lookAwaySide ||
        prev.expression != next.expression ||
        prev.message != next.message) {
      if (mounted) setState(() {});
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

  /// The bubble, which answers a tap on the mascot with a small bump.
  Widget _bubble(MascotBubbleTail tail, {bool compact = false}) => AnimatedBuilder(
        animation: _tapBump,
        builder: (context, child) => Transform.scale(
          scale: 1 + math.sin(_tapBump.value * math.pi) * 0.045,
          alignment: tail == MascotBubbleTail.beside ? Alignment.bottomLeft : Alignment.bottomCenter,
          child: child,
        ),
        child: MascotSpeechBubble(text: _activeCue.message, tail: tail, compact: compact),
      );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final kb = KeyboardInset.of(context);
    final kbT = (kb / 200.0).clamp(0.0, 1.0);
    final isCompactScreen = size.height < 660 || size.width < 360;

    final restMascotSize = isCompactScreen ? 60.0 : 68.0;
    final mascotSize = ui.lerpDouble(restMascotSize, 52.0, kbT)!;
    final restBottomGap = isCompactScreen ? 12.0 : 16.0;
    final bottomGap = ui.lerpDouble(restBottomGap, 8.0, kbT)!;
    final compactBubble = isCompactScreen || kbT > 0.35;

    if (widget.hero) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _bubble(MascotBubbleTail.below),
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
            // Drawn once at its full size and scaled with the keyboard.
            child: FittedBox(
              child: MeetifyyMascot(
                size: restMascotSize,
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
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                // The tail comes out at the mascot's mouth.
                padding: const EdgeInsets.only(bottom: 14),
                child: _bubble(MascotBubbleTail.beside, compact: compactBubble),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
