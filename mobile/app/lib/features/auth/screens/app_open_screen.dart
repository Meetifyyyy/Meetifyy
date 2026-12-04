import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/config/app_config.dart';
import '../../../core/lifecycle/first_frame_gate.dart';
import '../../../core/lifecycle/launch_marks.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';
import '../../../core/system_ui/system_bars.dart';
import '../application/signup_controller.dart';
import '../widgets/campus_garden.dart';
import '../widgets/mascot_speech_bubble.dart';
import '../widgets/open_screen_palette.dart';

/// The app's first screen when signed out: the mascot in a campus garden
/// ([GardenBackdrop], rendered in Blender by tool/open_scene), talking to
/// whoever opened the app. Tapping moves its talk on, calls the butterfly,
/// lights the path lamp or warms the cup; dragging looks around.
class AppOpenScreen extends ConsumerStatefulWidget {
  const AppOpenScreen({super.key});

  static bool _launchFadeDone = false;

  @override
  ConsumerState<AppOpenScreen> createState() => _AppOpenScreenState();
}

/// What a screen opened from here receives, so it can play its own entrance.
class OpenScreenOrigin {
  const OpenScreenOrigin();
}

double _clamp(double min, double preferred, double max) =>
    math.max(min, math.min(preferred, max));

double _smoothstep(double edge0, double edge1, double x) {
  final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}

const _enterEase = Cubic(0.22, 1, 0.36, 1);
const _enterTotal = Duration(milliseconds: 880);
const _pressDuration = Duration(milliseconds: 90);
const _pressEase = Cubic(0.2, 0.8, 0.2, 1);

enum _BubblePhase { initialDelay, entering, visible, exiting, gap, hidden }

@immutable
class _SpeechBubbleSnap {
  const _SpeechBubbleSnap({
    required this.text,
    required this.scale,
    required this.opacity,
  });

  static const hidden = _SpeechBubbleSnap(
    text: "Let's find your people",
    scale: 0.42,
    opacity: 0,
  );

  final String text;
  final double scale;
  final double opacity;

  // Equal values: a bubble that is standing still is not drawn again each frame.
  @override
  bool operator ==(Object other) =>
      other is _SpeechBubbleSnap &&
      other.text == text &&
      other.scale == scale &&
      other.opacity == opacity;

  @override
  int get hashCode => Object.hash(text, scale, opacity);
}

/// Drives the 12-second story loop, C1-continuous rapid-tap &
/// drag physics, mascot speech bubble bump sequence, and slow 1.65 Hz butterfly.
class _GardenDirector extends ChangeNotifier implements GardenMotion {
  static const double loopSeconds = 12.0;

  static const List<String> speechLines = <String>[
    "Let's find your people",
    'So... shall we?',
    'Just me and you for now, huh?',
  ];

  static const double _initialBubbleDelay = 1.85;
  static const double _bubbleEnterDur = 0.46;
  static const double _bubbleExitDur = 0.16;
  static const double _bubbleGapDur = 0.14;

  void Function(int lineIndex)? onSpeechLineEntered;

  @override
  double time = 0;
  bool _screenShown = false;

  // Critically damped camera parallax (combines drag parallax + gentle tap bias)
  @override
  Offset parallax = Offset.zero;
  Offset _parallaxVel = Offset.zero;
  Offset _dragParallax = Offset.zero;
  Offset _tapBiasParallax = Offset.zero;
  double _tapBiasHold = 0;
  bool dragActive = false;

  Offset? customButterflyTarget;
  double customButterflyTimer = 0;

  @override
  Offset butterflyNorm = const Offset(0.18, 0.78);
  Offset _butterflyVel = Offset.zero;
  @override
  double butterflyBankRad = 0;

  /// Slow, graceful wing opening (`0.28` folded up -> `1.0` wide open glide).
  @override
  double butterflyWingSpan = 0.92;

  // Attack-Hold-Release envelopes for the cup and the lamp so rapid clicks NEVER
  // snap back to 0 — repeated taps smoothly top up hold time!
  double _cupHold = 0;
  @override
  double cupWarmth = 0;
  double _lampHold = 0;
  @override
  double lampGlow = 0;

  @override
  double mascotLift = 0;

  @override
  double gust = 0;

  // Damped pose state so MascotChoreography is 100% C1-continuous under any input
  double _curGazeX = 0;
  double _curGazeY = 0;
  double _curHipX = 0;
  double _curTilt = 0;
  double _curBodyYaw = 0;
  double _curSquashX = 1;
  double _curSquashY = 1;
  double _curLeftArm = 0;
  double _curRightArm = 0;
  double _curLeftFoot = 0;
  double _curRightFoot = 0;
  MascotExpression _curExpression = MascotExpression.neutral;

  final ValueNotifier<MascotChoreography> choreography =
      ValueNotifier<MascotChoreography>(MascotChoreography.idle);

  // Mascot Speech Bubble State Machine & Smooth Bump-In / Bump-Out Physics
  final ValueNotifier<_SpeechBubbleSnap> speechBubble =
      ValueNotifier<_SpeechBubbleSnap>(_SpeechBubbleSnap.hidden);
  _BubblePhase _bubblePhase = _BubblePhase.initialDelay;
  int _lineIndex = 0;
  int? _queuedLine;
  double _phaseTime = 0;
  double _exitStartScale = 1.0;
  double _exitStartOpacity = 1.0;
  double _reBumpTimer = 0;
  double _speakNodEnv = 0;

  void markScreenShown() {
    if (_screenShown) return;
    _screenShown = true;
    if (_bubblePhase == _BubblePhase.initialDelay) {
      _phaseTime = 0;
    }
  }

  void configureReducedMotion({required bool reduceMotion}) {
    if (reduceMotion) {
      _screenShown = true;
      _bubblePhase = _BubblePhase.visible;
      speechBubble.value = _SpeechBubbleSnap(
        text: speechLines[_lineIndex],
        scale: 1,
        opacity: 1,
      );
    }
  }

  /// Advances the 3-step mascot dialogue (`"Let's find your people"` ->
  /// `"So... shall we?"` -> `"Just me and you for now, huh?"`) or replays the
  /// final line with a smooth elastic bump whenever the user clicks the screen!
  void advanceSpeechOnTap({required bool reduceMotion}) {
    if (reduceMotion) {
      _lineIndex = math.min(speechLines.length - 1, _lineIndex + 1);
      speechBubble.value = _SpeechBubbleSnap(
        text: speechLines[_lineIndex],
        scale: 1,
        opacity: 1,
      );
      return;
    }

    if (_bubblePhase == _BubblePhase.initialDelay) {
      _startEnteringLine(0);
      return;
    }

    if (_lineIndex == 0) {
      if (_bubblePhase == _BubblePhase.entering ||
          _bubblePhase == _BubblePhase.visible) {
        _queuedLine = 1;
        _startExitingCurrent();
      } else if (_queuedLine == 1) {
        _queuedLine = 2;
      }
      return;
    }

    if (_lineIndex == 1) {
      _queuedLine = 2;
      if (_bubblePhase == _BubblePhase.entering ||
          _bubblePhase == _BubblePhase.visible) {
        _startExitingCurrent();
      }
      return;
    }

    // _lineIndex == 2 ("Just me and you for now, huh?"):
    // Always says this same message when clicked!
    if (_bubblePhase == _BubblePhase.hidden) {
      _startEnteringLine(2);
    } else if (_bubblePhase == _BubblePhase.exiting ||
        _bubblePhase == _BubblePhase.gap) {
      _queuedLine = 2;
    } else if (_bubblePhase == _BubblePhase.visible && _phaseTime >= 0.45) {
      _queuedLine = 2;
      _startExitingCurrent();
    } else {
      // Rapid tap while line 2 just appeared: soft elastic micro-bump without strobing!
      _reBumpTimer = 0.24;
      if (_bubblePhase == _BubblePhase.visible) {
        _phaseTime = 0.15;
      }
    }
  }

  void _startEnteringLine(int index) {
    _lineIndex = index;
    _queuedLine = null;
    _bubblePhase = _BubblePhase.entering;
    _phaseTime = 0;
    _speakNodEnv = 1.0;
    onSpeechLineEntered?.call(index);
  }

  void _startExitingCurrent() {
    final cur = speechBubble.value;
    _exitStartScale = cur.scale.clamp(0.55, 1.08);
    _exitStartOpacity = cur.opacity.clamp(0.25, 1.0);
    _bubblePhase = _BubblePhase.exiting;
    _phaseTime = 0;
  }

  static double _holdDurationForLine(int index) => switch (index) {
        0 => 3.6,
        1 => 3.8,
        _ => 4.2,
      };

  void _stepSpeechBubble(double dt) {
    if (_bubblePhase != _BubblePhase.initialDelay || _screenShown) {
      _phaseTime += dt;
    }
    if (_speakNodEnv > 0) {
      _speakNodEnv = math.max(0, _speakNodEnv - dt * 2.2);
    }
    double reBump = 0;
    if (_reBumpTimer > 0) {
      _reBumpTimer = math.max(0, _reBumpTimer - dt);
      final p = 1.0 - (_reBumpTimer / 0.24);
      reBump = math.sin(p * math.pi) * 0.055;
    }

    switch (_bubblePhase) {
      case _BubblePhase.initialDelay:
        if (_screenShown && _phaseTime >= _initialBubbleDelay) {
          _startEnteringLine(0);
        }
      case _BubblePhase.entering:
        final p = (_phaseTime / _bubbleEnterDur).clamp(0.0, 1.0);
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: 1 + reBump,
          opacity: 1,
        );
        if (p >= 1.0) {
          _bubblePhase = _BubblePhase.visible;
          _phaseTime = 0;
        }
      case _BubblePhase.visible:
        final scale = 1.0 + reBump;
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: scale,
          opacity: 1.0,
        );
        if (_phaseTime >= _holdDurationForLine(_lineIndex)) {
          _queuedLine = _lineIndex < 2 ? _lineIndex + 1 : null;
          _startExitingCurrent();
        }
      case _BubblePhase.exiting:
        final p = (_phaseTime / _bubbleExitDur).clamp(0.0, 1.0);
        // A read message goes back into its tail.
        final scale = _exitStartScale * (1 - 0.22 * Curves.easeIn.transform(p));
        final opacity = _exitStartOpacity * (1 - p);
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: scale,
          opacity: opacity.clamp(0.0, 1.0),
        );
        if (p >= 1.0) {
          if (_queuedLine != null) {
            _bubblePhase = _BubblePhase.gap;
            _phaseTime = 0;
          } else {
            _bubblePhase = _BubblePhase.hidden;
            _phaseTime = 0;
            speechBubble.value = _SpeechBubbleSnap(
              text: speechLines[_lineIndex],
              scale: 0.44,
              opacity: 0,
            );
          }
        }
      case _BubblePhase.gap:
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: 0.44,
          opacity: 0,
        );
        if (_phaseTime >= _bubbleGapDur) {
          final next = _queuedLine;
          if (next != null) {
            _startEnteringLine(next);
          } else {
            _bubblePhase = _BubblePhase.hidden;
            _phaseTime = 0;
          }
        }
      case _BubblePhase.hidden:
        break;
    }
  }

  void updateDrag(Offset pos, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final nx = ((pos.dx / size.width) * 2 - 1).clamp(-1.0, 1.0);
    final ny = ((pos.dy / size.height) * 2 - 1).clamp(-1.0, 1.0);
    dragActive = true;
    _dragParallax = Offset(nx * 0.75, ny * 0.55);
  }

  void releaseDrag() {
    dragActive = false;
    _dragParallax = Offset.zero;
  }

  void summonButterflyAndNudge(Offset pos, Size size, double groundY) {
    if (size.width <= 0 || size.height <= 0 || groundY <= 0) return;
    final normX = (pos.dx / size.width).clamp(0.10, 0.90);
    final normY = (pos.dy / groundY).clamp(0.18, 0.86);
    customButterflyTarget = Offset(normX, normY);
    customButterflyTimer = 3.8;

    // Gentle, calm camera bias toward tapped side (never snaps or oscillates!)
    final nx = ((pos.dx / size.width) * 2 - 1).clamp(-1.0, 1.0);
    final ny = ((pos.dy / size.height) * 2 - 1).clamp(-1.0, 1.0);
    _tapBiasParallax = Offset(nx * 0.24, ny * 0.14);
    _tapBiasHold = 1.15;

  }

  void warmCup() {
    // Tops up hold timer without resetting cupWarmth!
    _cupHold = 2.0;
    _tapBiasParallax = const Offset(0.24, 0.05);
    _tapBiasHold = 1.6;
  }

  void lightLamp() {
    // Tops up hold timer without resetting lampGlow!
    _lampHold = 1.9;
    _tapBiasParallax = const Offset(-0.24, 0.05);
    _tapBiasHold = 1.6;
  }

  void step(double dt) {
    time += dt;

    // 1. Critically damped spring camera parallax (zero jitter on rapid taps!)
    if (_tapBiasHold > 0) {
      _tapBiasHold = math.max(0, _tapBiasHold - dt);
    } else {
      final decay = 1 - math.pow(0.08, dt).toDouble();
      _tapBiasParallax = Offset(
        _tapBiasParallax.dx * (1 - decay),
        _tapBiasParallax.dy * (1 - decay),
      );
    }

    gust += ((dragActive || _tapBiasHold > 0 ? 1 : 0) - gust) * (1 - math.pow(0.12, dt).toDouble());

    final desiredCam = dragActive ? _dragParallax : _tapBiasParallax;
    const camStiff = 28.0;
    const camDamp = 10.6; // critically damped: 2 * sqrt(28) ≈ 10.58
    final camAx = (desiredCam.dx - parallax.dx) * camStiff - _parallaxVel.dx * camDamp;
    final camAy = (desiredCam.dy - parallax.dy) * camStiff - _parallaxVel.dy * camDamp;
    _parallaxVel = Offset(_parallaxVel.dx + camAx * dt, _parallaxVel.dy + camAy * dt);
    parallax = Offset(
      (parallax.dx + _parallaxVel.dx * dt).clamp(-1.0, 1.0),
      (parallax.dy + _parallaxVel.dy * dt).clamp(-1.0, 1.0),
    );

    // 3. Smooth Attack-Hold-Release envelopes for the cup and the lamp
    if (_cupHold > 0) {
      _cupHold = math.max(0, _cupHold - dt);
      cupWarmth += (1.0 - cupWarmth) * (1 - math.pow(0.0015, dt).toDouble());
    } else if (cupWarmth > 0) {
      cupWarmth *= math.pow(0.08, dt).toDouble();
      if (cupWarmth < 0.003) cupWarmth = 0;
    }

    if (_lampHold > 0) {
      _lampHold = math.max(0, _lampHold - dt);
      lampGlow += (1.0 - lampGlow) * (1 - math.pow(0.0015, dt).toDouble());
    } else if (lampGlow > 0) {
      lampGlow *= math.pow(0.08, dt).toDouble();
      if (lampGlow < 0.003) lampGlow = 0;
    }

    if (customButterflyTimer > 0) {
      customButterflyTimer = math.max(0, customButterflyTimer - dt);
      if (customButterflyTimer == 0) customButterflyTarget = null;
    }

    _stepSpeechBubble(dt);
    _stepButterfly(dt);
    _stepMascotStory(dt);
    notifyListeners();
  }

  void _stepButterfly(double dt) {
    final loopT = time % loopSeconds;
    Offset desired;
    final custom = customButterflyTarget;
    final bubbleActive = speechBubble.value.opacity > 0.05;
    if (custom != null) {
      desired = Offset(
        custom.dx + math.sin(time * 1.8) * 0.020,
        custom.dy + math.cos(time * 1.5) * 0.018,
      );
    } else if (loopT < 4.6) {
      final p = loopT / 4.6;
      desired = Offset(
        0.18 + 0.62 * Curves.easeInOutSine.transform(p),
        0.78 - math.sin(p * math.pi) * 0.14 + math.sin(time * 2.1) * 0.013,
      );
    } else if (loopT < 8.4) {
      final p = (loopT - 4.6) / 3.8;
      final hover = math.sin(p * math.pi);
      // Keep clear of the centered speech bubble whenever the mascot is speaking!
      final hoverCenterX = bubbleActive ? 0.77 : 0.50;
      final hoverCenterY = bubbleActive ? 0.59 : 0.53;
      desired = Offset(
        hoverCenterX + math.cos(time * 1.5) * (0.062 * (1 - hover * 0.35)),
        hoverCenterY - hover * 0.030 + math.sin(time * 2.2) * 0.011,
      );
    } else {
      final p = (loopT - 8.4) / 3.6;
      final startX = bubbleActive ? 0.77 : 0.50;
      final startY = bubbleActive ? 0.59 : 0.53;
      desired = Offset(
        startX + (0.18 - startX) * Curves.easeInOutSine.transform(p),
        startY + (0.78 - startY) * Curves.easeInOut.transform(p) + math.sin(time * 2.0) * 0.013,
      );
    }

    // Critically damped pursuit with gentle max airspeed cap so rapid clicks
    // never slingshot or overshoot the butterfly!
    const stiffness = 11.0;
    const damping = 6.7; // >= 2 * sqrt(11) ≈ 6.63 -> zero overshoot!
    final ax = (desired.dx - butterflyNorm.dx) * stiffness - _butterflyVel.dx * damping;
    final ay = (desired.dy - butterflyNorm.dy) * stiffness - _butterflyVel.dy * damping;
    var vx = _butterflyVel.dx + ax * dt;
    var vy = _butterflyVel.dy + ay * dt;
    final speed = math.sqrt(vx * vx + vy * vy);
    const maxSpeed = 0.58;
    if (speed > maxSpeed) {
      final scale = maxSpeed / speed;
      vx *= scale;
      vy *= scale;
    }
    _butterflyVel = Offset(vx, vy);
    butterflyNorm = Offset(
      (butterflyNorm.dx + vx * dt).clamp(0.06, 0.94),
      (butterflyNorm.dy + vy * dt).clamp(0.14, 0.90),
    );
    butterflyBankRad = (vx * 1.05).clamp(-0.30, 0.30);

    // Slow, graceful monarch flap-and-glide cycle (~1.65 Hz)
    final cycle = (time % 1.8) / 1.8;
    if (cycle < 0.64) {
      final stroke = math.sin((cycle / 0.64) * math.pi * 2.0);
      butterflyWingSpan = 0.64 + 0.36 * stroke;
    } else {
      final glideP = (cycle - 0.64) / 0.36;
      butterflyWingSpan = 0.92 + 0.08 * math.sin(glideP * math.pi);
    }
  }

  void _stepMascotStory(double dt) {
    final loopT = time % loopSeconds;

    final bDx = ((butterflyNorm.dx - 0.50) * 2.1).clamp(-1.0, 1.0);
    final bDy = ((butterflyNorm.dy - 0.58) * 2.0).clamp(-1.0, 1.0);

    // Base ambient story pose
    double baseGazeX = 0;
    double baseGazeY = 0;
    double baseHipX = 0;
    double baseTilt = 0;
    double baseBodyYaw = 0;
    double baseSquashX = 1;
    double baseSquashY = 1;
    double baseLeftArm = 0;
    double baseRightArm = 0;
    double baseLeftFoot = 0;
    double baseRightFoot = 0;
    var activeExpr = MascotExpression.neutral;

    if (customButterflyTimer > 0.01) {
      final bfFade = (customButterflyTimer / 0.6).clamp(0.0, 1.0);
      baseGazeX = bDx * bfFade;
      baseGazeY = bDy * bfFade;
      baseHipX = bDx * 6.5 * bfFade;
      baseTilt = bDx * 3.8 * bfFade;
      baseBodyYaw = bDx * 0.16 * bfFade;
      baseLeftArm = -7.0 * (1 - bDx).clamp(0.0, 1.4) * 0.5 * bfFade;
      baseRightArm = -7.0 * (1 + bDx).clamp(0.0, 1.4) * 0.5 * bfFade;
    } else if (loopT < 4.6) {
      final w = _smoothWindow(loopT, 0.0, 4.6, 0.55);
      baseGazeX = bDx * w;
      baseGazeY = bDy * w;
      baseHipX = bDx * 6.5 * w;
      baseTilt = bDx * 3.6 * w;
      baseBodyYaw = bDx * 0.14 * w;
      final sway = math.sin(time * 1.9);
      baseLeftArm = (-5.0 + sway * 3.2) * w;
      baseRightArm = (-5.0 - sway * 3.2) * w;
    } else if (loopT < 8.4) {
      final w = _smoothWindow(loopT, 4.6, 8.4, 0.55);
      final stepCycle = math.sin((loopT - 4.6) * math.pi * 1.05);
      final waveOsc = math.sin((loopT - 4.6) * 5.6);
      baseGazeX = bDx * 0.65 * w;
      baseGazeY = -0.58 * w;
      baseHipX = stepCycle * 7.2 * w;
      baseTilt = stepCycle * 3.0 * w;
      baseBodyYaw = stepCycle * 0.12 * w;
      baseLeftFoot = math.max(0.0, stepCycle) * -4.6 * w;
      baseRightFoot = math.max(0.0, -stepCycle) * -4.6 * w;
      baseRightArm = (-26.0 + waveOsc * 9.0) * w;
      baseLeftArm = (-7.0 - stepCycle * 4.5) * w;
    } else {
      final w = _smoothWindow(loopT, 8.4, 12.0, 0.6);
      final relax = math.sin((loopT - 8.4) * math.pi * 0.55);
      baseGazeX = relax * 0.12 * w;
      baseGazeY = 0.0;
      baseHipX = relax * 3.8 * w;
      baseTilt = relax * 1.5 * w;
      baseBodyYaw = relax * 0.08 * w;
      baseLeftArm = relax * 3.0 * w;
      baseRightArm = -relax * 3.0 * w;
    }

    // Speech-synchronized mascot acting: movements, body turn, and eye
    // animations respond organically to whichever message bubble is speaking!
    final speakingActive = _bubblePhase == _BubblePhase.entering ||
        _bubblePhase == _BubblePhase.visible;
    final preSpeakAnticipate = _bubblePhase == _BubblePhase.initialDelay &&
        _screenShown &&
        _phaseTime > _initialBubbleDelay - 0.30;

    if (preSpeakAnticipate) {
      final a = ((_phaseTime - (_initialBubbleDelay - 0.30)) / 0.30).clamp(0.0, 1.0);
      final eased = Curves.easeOutCubic.transform(a);
      baseGazeX *= 1.0 - eased;
      baseGazeY = baseGazeY * (1.0 - eased) - 0.06 * eased;
      baseSquashX *= 1.0 - 0.012 * eased;
      baseSquashY *= 1.0 + 0.018 * eased;
      activeExpr = MascotExpression.warm;
    } else if (speakingActive) {
      final elapsedLine = _bubblePhase == _BubblePhase.entering
          ? _phaseTime
          : _bubbleEnterDur + _phaseTime;
      final speechWeight = _bubblePhase == _BubblePhase.entering
          ? Curves.easeOutCubic.transform((_phaseTime / _bubbleEnterDur).clamp(0.0, 1.0))
          : 1.0;
      // Keep the speech expression 100% alive even if the user tapped the sky
      // to advance the bubble (softly sharing gaze with the summoned butterfly).
      final bfShare = customButterflyTimer > 0.01 ? 0.55 : 1.0;

      if (_lineIndex == 0) {
        // "Let's find your people" -> warm welcoming smile, open greeting wave,
        // friendly gaze connecting directly with the user and scanning warmly.
        activeExpr = MascotExpression.warm;
        final greetWave = elapsedLine < 1.35
            ? math.sin((elapsedLine / 1.35) * math.pi)
            : 0.0;
        final friendlyScan = math.sin(elapsedLine * 1.45) * 0.24;
        final wS = 0.85 * speechWeight * bfShare;
        baseGazeX = baseGazeX * (1 - wS) + friendlyScan * wS;
        baseGazeY = baseGazeY * (1 - wS) + (-0.06) * wS;
        baseTilt = baseTilt * (1 - wS) + (-2.4 + math.sin(elapsedLine * 1.6) * 2.2) * wS;
        baseBodyYaw = baseBodyYaw * (1 - wS) + (friendlyScan * 0.55) * wS;
        baseHipX = baseHipX * (1 - wS) + (friendlyScan * 12.0) * wS;
        baseRightArm = baseRightArm * (1 - wS) +
            (-16.0 - greetWave * 18.0 + math.sin(elapsedLine * 7.2) * 8.0 * greetWave) * wS;
        baseLeftArm = baseLeftArm * (1 - wS) + (10.0 * greetWave + 4.0) * wS;
      } else if (_lineIndex == 1) {
        // "So... shall we?" -> curious inviting tilt, glancing down at the
        // "Get started" CTA button and flickering playfully back up to the user!
        activeExpr = MascotExpression.inviting;
        final glanceDown = _smoothWindow(elapsedLine, 0.45, 1.75, 0.32);
        final wS = 0.90 * speechWeight * bfShare;
        final targetGazeY = -0.08 + glanceDown * 0.72;
        final targetGazeX = 0.14 + glanceDown * 0.18;
        final expectantBounce = math.sin(elapsedLine * 2.4) * 1.8;
        baseGazeX = baseGazeX * (1 - wS) + targetGazeX * wS;
        baseGazeY = baseGazeY * (1 - wS) + targetGazeY * wS;
        baseTilt = baseTilt * (1 - wS) + (5.2 + expectantBounce * 0.45) * wS;
        baseBodyYaw = baseBodyYaw * (1 - wS) + (0.20 + glanceDown * 0.08) * wS;
        baseHipX = baseHipX * (1 - wS) + 6.5 * wS;
        baseRightArm = baseRightArm * (1 - wS) + (-20.0 - glanceDown * 12.0) * wS;
        baseLeftArm = baseLeftArm * (1 - wS) + (-4.0 + expectantBounce * 2.0) * wS;
        baseRightFoot = baseRightFoot * (1 - wS) + (-2.6 * glanceDown) * wS;
      } else {
        // "Just me and you for now, huh?" -> playful half-lidded amused eyes,
        // cozy bashful side-to-side sway, shy sideways glance then fond look back!
        activeExpr = MascotExpression.playful;
        final wS = 0.90 * speechWeight * bfShare;
        final shySway = math.sin(elapsedLine * 1.55);
        final peekBack = _smoothstep(1.35, 2.15, elapsedLine);
        final targetGazeX = (-0.44 * (1.0 - peekBack) + 0.08 * peekBack) + shySway * 0.08;
        final targetGazeY = 0.08 - peekBack * 0.12;
        baseGazeX = baseGazeX * (1 - wS) + targetGazeX * wS;
        baseGazeY = baseGazeY * (1 - wS) + targetGazeY * wS;
        baseTilt = baseTilt * (1 - wS) + (-3.8 + shySway * 3.0) * wS;
        baseBodyYaw = baseBodyYaw * (1 - wS) + (-0.22 * (1.0 - peekBack * 0.55) + shySway * 0.08) * wS;
        baseHipX = baseHipX * (1 - wS) + (-4.5 + shySway * 5.0) * wS;
        // Relaxed playful shrug
        baseLeftArm = baseLeftArm * (1 - wS) + (14.0 + shySway * 5.0) * wS;
        baseRightArm = baseRightArm * (1 - wS) + (-14.0 + shySway * 5.0) * wS;
      }
    }

    // Smoothly blend cup and lamp envelopes over base story pose (never if/else!)
    final lW = cupWarmth.clamp(0.0, 1.0);
    if (lW > 0.001) {
      final sway = math.sin(time * 4.4);
      baseGazeX = baseGazeX * (1 - lW) + 0.72 * lW;
      baseGazeY = baseGazeY * (1 - lW) + 0.18 * lW;
      baseHipX = baseHipX * (1 - lW) + 7.2 * lW;
      baseTilt = baseTilt * (1 - lW) + (4.0 + sway * 1.5) * lW;
      baseSquashX = baseSquashX * (1 - lW) + 0.986 * lW;
      baseSquashY = baseSquashY * (1 - lW) + 1.018 * lW;
      baseRightArm = baseRightArm * (1 - lW) + (-24.0 + sway * 7.5) * lW;
      baseLeftArm = baseLeftArm * (1 - lW) + (-5.0) * lW;
      baseLeftFoot *= 1 - lW;
      baseRightFoot *= 1 - lW;
    }

    final cW = (lampGlow * (1.0 - lW * 0.5)).clamp(0.0, 1.0);
    if (cW > 0.001) {
      final wave = math.sin(time * 5.0);
      baseGazeX = baseGazeX * (1 - cW) + (-0.74) * cW;
      baseGazeY = baseGazeY * (1 - cW) + 0.22 * cW;
      baseHipX = baseHipX * (1 - cW) + (-7.0) * cW;
      baseTilt = baseTilt * (1 - cW) + (-4.3) * cW;
      baseSquashX = baseSquashX * (1 - cW) + 0.985 * cW;
      baseSquashY = baseSquashY * (1 - cW) + 1.020 * cW;
      baseLeftArm = baseLeftArm * (1 - cW) + (-27.0 + wave * 8.0) * cW;
      baseRightArm = baseRightArm * (1 - cW) + 4.5 * cW;
      baseLeftFoot *= 1 - cW;
      baseRightFoot *= 1 - cW;
    }

    if (dragActive) {
      baseGazeX = (_dragParallax.dx * 1.3).clamp(-1.0, 1.0);
      baseGazeY = (_dragParallax.dy * 1.3).clamp(-1.0, 1.0);
      baseHipX += _dragParallax.dx * 4.5;
    }

    // Friendly speaking perk when a speech bubble pops in!
    if (_speakNodEnv > 0.001) {
      final pulse = math.sin(_speakNodEnv * math.pi);
      baseSquashX *= 1.0 - 0.016 * pulse;
      baseSquashY *= 1.0 + 0.022 * pulse;
      baseLeftArm -= 7.0 * pulse;
      baseRightArm -= 7.0 * pulse;
    }

    // Filter EVERY choreography channel smoothly so velocity is always continuous
    final poseSmooth = 1 - math.pow(0.0005, dt).toDouble();
    _curGazeX += (baseGazeX - _curGazeX) * poseSmooth;
    _curGazeY += (baseGazeY - _curGazeY) * poseSmooth;
    _curHipX += (baseHipX - _curHipX) * poseSmooth;
    _curTilt += (baseTilt - _curTilt) * poseSmooth;
    _curBodyYaw += (baseBodyYaw - _curBodyYaw) * poseSmooth;
    _curSquashX += (baseSquashX - _curSquashX) * poseSmooth;
    _curSquashY += (baseSquashY - _curSquashY) * poseSmooth;
    _curLeftArm += (baseLeftArm - _curLeftArm) * poseSmooth;
    _curRightArm += (baseRightArm - _curRightArm) * poseSmooth;
    _curLeftFoot += (baseLeftFoot - _curLeftFoot) * poseSmooth;
    _curRightFoot += (baseRightFoot - _curRightFoot) * poseSmooth;
    _curExpression = activeExpr;

    choreography.value = MascotChoreography(
      gazeX: _curGazeX,
      gazeY: _curGazeY,
      hipShiftX: _curHipX,
      bodyTiltDeg: _curTilt,
      bodyYaw: _curBodyYaw,
      squashX: _curSquashX,
      squashY: _curSquashY,
      leftArmDeg: _curLeftArm,
      rightArmDeg: _curRightArm,
      leftFootLift: _curLeftFoot,
      rightFootLift: _curRightFoot,
      expression: _curExpression,
    );
  }

  static double _smoothWindow(double t, double start, double end, double fade) {
    if (t <= start || t >= end) return 0;
    if (t < start + fade) return Curves.easeInOut.transform((t - start) / fade);
    if (t > end - fade) return Curves.easeInOut.transform((end - t) / fade);
    return 1.0;
  }

  @override
  void dispose() {
    choreography.dispose();
    speechBubble.dispose();
    super.dispose();
  }
}

class _AppOpenScreenState extends ConsumerState<AppOpenScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final MeetifyyMascotController _mascotController = MeetifyyMascotController();
  final _GardenDirector _director = _GardenDirector();
  final ValueNotifier<double> _mascotLift = ValueNotifier<double>(0);

  late final Ticker _ticker;
  late final AnimationController _screenFade;

  /// True for the launch's first frame only: the world is drawn whole under
  /// the opaque launch cover, so the GPU builds its pipelines in the frame the
  /// splash already waits for (they cost 70-200 ms a frame on the I2208's
  /// OpenGLES when first met mid-fade). Then the entrance runs as designed.
  bool _warmFrame = false;
  late final CurvedAnimation _screenFadeCurve;
  late final AnimationController _enter;
  late final CurvedAnimation _worldEnter;
  late final CurvedAnimation _dockEnter;

  double _lastTickSeconds = 0;
  bool _leaving = false;
  bool _appResumed = true;
  bool _reduceMotion = false;
  bool _warmed = false;

  Offset? _pointerDownPos;
  bool _isDragging = false;
  int _lastHapticEpochMs = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mascotLift.addListener(_onMascotLiftChanged);
    _director.onSpeechLineEntered = _onSpeechLineEntered;
    _ticker = createTicker(_onTick);

    _screenFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _screenFadeCurve = CurvedAnimation(parent: _screenFade, curve: Curves.easeOut);
    _enter = AnimationController(vsync: this, duration: _enterTotal);
    _worldEnter = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.0, 0.72, curve: _enterEase),
    );
    _dockEnter = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.20, 1.0, curve: _enterEase),
    );
  }

  Completer<void>? _sized;

  void _onSpeechLineEntered(int lineIndex) {
    if (_reduceMotion) return;
    if (lineIndex == 2) {
      // Cheeky wink only when delivering "Just me and you for now, huh?"!
      _mascotController.wink();
    }
  }

  void _onMascotLiftChanged() {
    _director.mascotLift = _mascotLift.value;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _director.configureReducedMotion(reduceMotion: _reduceMotion);
    final size = MediaQuery.sizeOf(context);
    if (size.isEmpty) {
      // A cold start can build once before Android has sized the window. The
      // splash stays until there is a size to draw the garden at.
      if (_sized == null) FirstFrameGate.waitFor((_sized = Completer<void>()).future);
      return;
    }
    if (_enter.isDismissed && !_enter.isAnimating) {
      _playEntrance(reduce: _reduceMotion);
    }
    _syncTicker();
    final dark = context.colors.isDark;
    precacheGarden(context, GardenFrame(size, size.height * (size.height < 640 ? 0.58 : 0.665)), dark: dark);
    final sized = _sized;
    if (sized != null && !sized.isCompleted) sized.complete();
    if (!_warmed) {
      _warmed = true;
      FirstFrameGate.afterFirstFrameShown(() {
        LaunchMarks.fullyDrawn('opening');
        if (!mounted) return;
        _director.markScreenShown();
      });
      unawaited(_checkSignupResume());
    }
  }

  void _syncTicker() {
    final active = !_reduceMotion && !_leaving && _appResumed;
    if (active) {
      if (!_ticker.isActive) {
        _lastTickSeconds = 0;
        unawaited(_ticker.start());
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final seconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final dt = _lastTickSeconds == 0
        ? (1 / 60)
        : (seconds - _lastTickSeconds).clamp(0.0, 0.05);
    _lastTickSeconds = seconds;
    _director.step(dt);
  }

  void _playEntrance({required bool reduce}) {
    if (reduce) {
      _screenFade.value = 1;
      _enter.value = 1;
      return;
    }
    if (AppOpenScreen._launchFadeDone) {
      _screenFade.value = 1;
    } else {
      AppOpenScreen._launchFadeDone = true;
      _warmFrame = true;
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        if (mounted) setState(() => _warmFrame = false);
      });
      unawaited(_screenFade.forward());
    }
    unawaited(_enter.forward(from: 0));
  }

  Future<void> _checkSignupResume() async {
    try {
      if (!mounted) return;
      if (ref.read(sessionStatusProvider) != SessionStatus.signedOut) return;
      final resume = await ref.read(signupResumeStoreProvider).take();
      if (!mounted || resume == null) return;
      if (ref.read(sessionStatusProvider) != SessionStatus.signedOut) return;
      ref.read(pendingSignupResumeProvider.notifier).setResume(resume);
      context.go(Routes.signup);
    } catch (_) {
      // MissingPluginException in isolated widget tests or storage issues: open normally.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed;
    if (next == _appResumed) return;
    setState(() => _appResumed = next);
    _syncTicker();
  }

  void _fireThrottledHaptic(Future<void> Function() feedback) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastHapticEpochMs < 135) return;
    _lastHapticEpochMs = now;
    unawaited(feedback());
  }

  Future<void> _leaveTo(String location) async {
    if (_leaving) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _leaving = true);
    _syncTicker();
    FocusManager.instance.primaryFocus?.unfocus();
    if (_enter.isAnimating) _enter.stop();
    try {
      await context.openPage<void>(
        location,
        effect: PageEffect.slide,
        data: const OpenScreenOrigin(),
      );
    } finally {
      if (mounted) {
        setState(() => _leaving = false);
        _syncTicker();
      } else {
        _leaving = false;
      }
    }
  }

  void _onPointerDown(Offset pos) {
    _pointerDownPos = pos;
    _isDragging = false;
  }

  void _onPointerMove(Offset pos, Size size) {
    if (_reduceMotion || size.width <= 0 || size.height <= 0) return;
    final down = _pointerDownPos;
    if (!_isDragging) {
      if (down == null || (pos - down).distance < 7.0) return;
      _isDragging = true;
    }
    _director.updateDrag(pos, size);
  }

  void _onPointerRelease() {
    _pointerDownPos = null;
    if (_isDragging) {
      _isDragging = false;
      _director.releaseDrag();
    }
  }

  void _onGardenTap(TapUpDetails details, Size size, double groundY) {
    _director.advanceSpeechOnTap(reduceMotion: _reduceMotion);
    if (_reduceMotion || size.width <= 0 || groundY <= 0) return;
    final pos = details.localPosition;
    if (pos.dy > groundY + 48) return;
    _fireThrottledHaptic(HapticFeedback.selectionClick);
    _director.summonButterflyAndNudge(pos, size, groundY);
  }

  void _onTapLamp() {
    _fireThrottledHaptic(HapticFeedback.lightImpact);
    _director
      ..lightLamp()
      ..advanceSpeechOnTap(reduceMotion: _reduceMotion);
    _mascotController.wink();
  }

  void _onTapCup() {
    _fireThrottledHaptic(HapticFeedback.mediumImpact);
    _director
      ..warmCup()
      ..advanceSpeechOnTap(reduceMotion: _reduceMotion);
    _mascotController.wink();
  }

  void _onTapMascot() {
    _fireThrottledHaptic(HapticFeedback.lightImpact);
    _director.advanceSpeechOnTap(reduceMotion: _reduceMotion);
  }

  void _onMascotLand() {
    _fireThrottledHaptic(HapticFeedback.mediumImpact);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mascotLift.removeListener(_onMascotLiftChanged);
    _mascotLift.dispose();
    _ticker.dispose();
    _director.dispose();
    _screenFadeCurve.dispose();
    _screenFade.dispose();
    _worldEnter.dispose();
    _dockEnter.dispose();
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = OpenScreenPalette.of(colors);
    final size = MediaQuery.sizeOf(context);
    if (size.isEmpty) return const SizedBox.shrink();
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final w = size.width;
    final h = size.height;
    final compact = h < 640;
    final animateLive = !_leaving && _appResumed && !_reduceMotion;

    final frame = GardenFrame(size, h * (compact ? 0.58 : 0.665));
    final groundY = frame.groundY;
    final mascotSize = _clamp(
      compact ? 160 : 196,
      math.min(w * 0.54, h * (compact ? 0.28 : 0.30)),
      256,
    );
    final mascotRestLeft = (w - mascotSize) / 2;
    final mascotRestTop = groundY - mascotSize * 0.934 + 3.0;

    return SystemBarsRegion(
      dark: palette.isDark,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => _onPointerDown(e.localPosition),
        onPointerMove: (e) => _onPointerMove(e.localPosition, size),
        onPointerUp: (_) => _onPointerRelease(),
        onPointerCancel: (_) => _onPointerRelease(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: (d) => _onGardenTap(d, size, groundY),
          child: RepaintBoundary(
            child: _LaunchCover(
              fade: _screenFadeCurve,
              // The window behind Flutter: the native splash's own colour.
              color: MediaQuery.platformBrightnessOf(context) == Brightness.dark
                  ? const Color(0xFF000000)
                  : const Color(0xFFFFFFFF),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GardenBackdrop(
                    frame: frame,
                    motion: _director,
                    dark: palette.isDark,
                    mascotSize: mascotSize,
                  ),

                  // The mascot, what it stands among, and its speech.
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _worldEnter,
                      builder: (context, child) {
                        // Always the same wrapping: taking it away at the end would
                        // build the mascot anew, and it would jump.
                        final v = _warmFrame ? 1.0 : _worldEnter.value;
                        return Opacity(
                          opacity: v.clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: 0.96 + 0.04 * v,
                            alignment: Alignment(0, (groundY / h) * 2 - 1),
                            child: child,
                          ),
                        );
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned.fromRect(
                            rect: Rect.fromCenter(center: frame.lamp, width: 72, height: 96),
                            child: Semantics(
                              button: true,
                              label: 'Path lamp',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _onTapLamp,
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                          Positioned.fromRect(
                            rect: Rect.fromCenter(center: frame.cup + const Offset(6, 18), width: 72, height: 96),
                            child: Semantics(
                              button: true,
                              label: 'Cup of chai',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _onTapCup,
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),

                          Positioned(
                            left: mascotRestLeft,
                            top: mascotRestTop,
                            child: AnimatedBuilder(
                              animation: _director,
                              builder: (context, child) => Transform.translate(
                                offset: Offset(_director.parallax.dx * 9, _director.parallax.dy * 4.5),
                                child: child,
                              ),
                              child: MeetifyyMascot(
                                size: mascotSize,
                                animate: animateLive,
                                interactive: true,
                                expressive: true,
                                grounded: true,
                                choreography: _director.choreography,
                                controller: _mascotController,
                                onLiftChanged: _mascotLift,
                                onTap: _onTapMascot,
                                onLand: _onMascotLand,
                              ),
                            ),
                          ),

                          GardenForeground(frame: frame, motion: _director, dark: palette.isDark),
                          // 2e. Mascot Speaking Message Bubble (smooth elastic bump-in & bump-out!)
                          Positioned(
                            left: 20,
                            right: 20,
                            bottom: (h - mascotRestTop - (compact ? 6 : 4)).clamp(120.0, h - viewPadding.top - 72),
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: _director,
                                builder: (context, child) => Transform.translate(
                                  offset: Offset(
                                    _director.parallax.dx * 7.5,
                                    _director.parallax.dy * 3.5,
                                  ),
                                  child: child,
                                ),
                                child: ValueListenableBuilder<_SpeechBubbleSnap>(
                                  valueListenable: _director.speechBubble,
                                  builder: (context, snap, _) {
                                    if (snap.opacity <= 0.005) {
                                      return const SizedBox.shrink();
                                    }
                                    return Opacity(
                                      opacity: snap.opacity.clamp(0.0, 1.0),
                                      child: Align(
                                        alignment: Alignment.bottomCenter,
                                        heightFactor: 1,
                                        child: Transform.scale(
                                          scale: snap.scale,
                                          alignment: Alignment.bottomCenter,
                                          child: MascotSpeechBubble(text: snap.text, compact: compact),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Mock and debug builds only: open any sign-up screen directly.
                  if (AppConfig.localhostAllowed)
                    Positioned(
                      top: viewPadding.top + 10,
                      left: 12,
                      child: const _SignupPreviewMenu(),
                    ),

                  // 3. Clean Standalone "Get started" Pill Button with Right-Arrow Puck
                  Positioned(
                    left: _clamp(20, w * 0.055, 32),
                    right: _clamp(20, w * 0.055, 32),
                    bottom: viewPadding.bottom + _clamp(16, h * 0.024, 28),
                    child: AnimatedBuilder(
                      animation: _dockEnter,
                      builder: (context, child) {
                        final v = _warmFrame ? 1.0 : _dockEnter.value;
                        return Opacity(
                          opacity: v.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, 20 * (1 - v)),
                            child: child,
                          ),
                        );
                      },
                      child: _GetStartedButton(
                        palette: palette,
                        compact: compact,
                        onGetStarted: () => unawaited(_leaveTo(Routes.login)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The launch fade as a solid cover of the splash colour fading off the
/// screen, not the screen fading in: the scene is drawn opaque from its first
/// frame (so its GPU pipelines are built behind the splash), and the fade is
/// one rectangle instead of a full-screen opacity layer each frame.
class _LaunchCover extends StatelessWidget {
  const _LaunchCover({required this.fade, required this.color, required this.child});

  final Animation<double> fade;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        IgnorePointer(
          child: AnimatedBuilder(
            animation: fade,
            builder: (context, _) {
              final cover = 1 - fade.value.clamp(0.0, 1.0);
              if (cover <= 0.001) return const SizedBox.shrink();
              return ColoredBox(color: color.withValues(alpha: cover));
            },
          ),
        ),
      ],
    );
  }
}

/// Standalone floating `"Get started"` pill button with right-arrow puck.
class _GetStartedButton extends StatelessWidget {
  const _GetStartedButton({
    required this.palette,
    required this.compact,
    required this.onGetStarted,
  });

  final OpenScreenPalette palette;
  final bool compact;
  final VoidCallback onGetStarted;

  @override
  Widget build(BuildContext context) {
    final primaryHeight = compact ? 54.0 : 60.0;
    final puckSize = primaryHeight - 10.0;
    final buttonStyle = MeetifyyFonts.interStyle(
      size: 17.0,
      weight: FontWeight.w700,
      height: 1.2,
      letterSpacingEm: -0.012,
      color: palette.primaryLabel,
    );

    return Pressable(
      onTap: onGetStarted,
      builder: (context, pressed) => AnimatedScale(
        scale: pressed ? 0.982 : 1.0,
        duration: _pressDuration,
        curve: _pressEase,
        child: AnimatedContainer(
          duration: _pressDuration,
          curve: _pressEase,
          height: primaryHeight,
          padding: EdgeInsets.only(left: puckSize + 13, right: 5),
          decoration: BoxDecoration(
            color: pressed ? palette.primaryPillPressed : palette.primaryPill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: palette.buttonBorder, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: palette.dockShadow,
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Get started',
                  textAlign: TextAlign.center,
                  style: buttonStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Transform.translate(
                offset: Offset(pressed ? 2.5 : 0, 0),
                child: Container(
                  width: puckSize,
                  height: puckSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.accentPuck,
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.heroArrowRightSolid,
                    size: 19,
                    color: palette.accentPuckIcon,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mock and debug builds only ([AppConfig.localhostAllowed], a compile-time
/// constant, so release builds of every flavour drop this widget): a pill
/// that lists the sign-up screens and opens any one of them directly, with a
/// sample draft, for checking a screen without walking the whole flow.
class _SignupPreviewMenu extends ConsumerStatefulWidget {
  const _SignupPreviewMenu();

  @override
  ConsumerState<_SignupPreviewMenu> createState() => _SignupPreviewMenuState();
}

class _SignupPreviewMenuState extends ConsumerState<_SignupPreviewMenu> {
  bool _open = false;

  static const _entries = <(String, int, bool)>[
    ('1 Name & email', 1, false),
    ('2 Profile', 2, false),
    ('3 College', 3, false),
    ('4 Password', 4, false),
    ('5 Verify code', 5, false),
    ('6 Photo', 6, false),
    ('Finishing', 6, true),
  ];

  void _openStep(int step, bool finishing) {
    ref.read(signupPreviewProvider.notifier).set((step: step, finishing: finishing));
    setState(() => _open = false);
    unawaited(context.openPage<void>(Routes.signup, effect: PageEffect.slide));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget chip(String label, VoidCallback onTap) => Pressable(
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.bgWhite.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(Radii.full),
              border: Border.all(color: colors.border),
            ),
            child: Text(label, style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w600, color: colors.textMain)),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        chip(_open ? 'Close' : 'Sign-up screens', () => setState(() => _open = !_open)),
        if (_open)
          for (final (label, step, finishing) in _entries) chip(label, () => _openStep(step, finishing)),
      ],
    );
  }
}
