import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
import '../widgets/mascot_speech_bubble.dart';
import '../widgets/open_screen_palette.dart';

/// The app's first screen when signed out — a bespoke, GPU-cached 3D volumetric
/// **Campus Meadow Diorama** with scene-unified day/night lighting, organically
/// rooted trees & campus props, interactive grass with clean tabletop clearance,
/// and C1-continuous rapid-tap physics:
///
/// - **Organic terrain & prop grounding:** hillside trees rise out of smooth
///   turf root mounds with mossy flared buttresses and soft clover collars;
///   the cedar tree-stump table (with 3/4-perspective hardcover books & smooth
///   glazed porcelain chai cup) and sculpted wrought-iron campus lantern stand
///   sit nestled in short root-hugging turf with zero grass overlapping the
///   tabletop or slicing through the river cobbles.
/// - **Ultra-smooth rapid-click physics:** drag vs tap separation, attack-hold-
///   release envelopes on prop reactions (never snapping back to 0 on repeated
///   clicks), critically damped butterfly pursuit, and damped choreography on
///   every limb & gaze channel.
/// - **Zero-lag / zero-flicker GPU rendering:** zero widget rebuilds per frame,
///   pre-cached shaders/paints keyed by `(Size, OpenScreenPalette)`, reusable
///   `Path` buffers (`reset()`), and RadialGradient glow sprites instead of
///   per-frame `MaskFilter.blur` loops.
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

/// Exact analytical terrain curves so every building, tree mound, prop, and
/// grass blade attaches mathematically into the ground with zero hovering.
double _farHillY(double x, double w, double groundY) {
  final u = x / math.max(1.0, w);
  return groundY * 0.72 -
      math.sin(u * math.pi * 1.15 + 0.2) * (groundY * 0.095) +
      math.cos(u * math.pi * 2.1) * (groundY * 0.025);
}

double _midHillY(double x, double w, double groundY) {
  final u = x / math.max(1.0, w);
  return groundY * 0.80 -
      math.sin(u * math.pi * 0.95 - 0.15) * (groundY * 0.045) -
      math.cos((u - 0.82) * math.pi * 1.6) * (groundY * 0.042);
}

double _meadowSurfaceY(double x, double w, double baseGroundY) {
  final norm = ((x / math.max(1.0, w)) * 2.0 - 1.0).clamp(-1.25, 1.25);
  return baseGroundY - 14.0 * math.cos(norm * math.pi * 0.48);
}

/// Smooth travelling wind breeze across horizontal coordinate [x].
double _windAt(double x, double time, {double phase = 0}) {
  final primary = math.sin(x * 0.016 - time * 1.85 + phase) * 6.4;
  final gust = math.sin(x * 0.038 - time * 2.90 + phase * 1.7) * 2.7;
  final swell = 0.75 + 0.25 * math.sin(time * 0.55);
  return (primary + gust) * swell;
}

const _enterEase = Cubic(0.22, 1, 0.36, 1);
const _enterTotal = Duration(milliseconds: 880);
const _pressDuration = Duration(milliseconds: 90);
const _pressEase = Cubic(0.2, 0.8, 0.2, 1);

class _BladeSpec {
  const _BladeSpec({
    required this.xFrac,
    required this.yOffset,
    required this.height,
    required this.halfBase,
    required this.naturalLean,
    required this.phase,
  });

  final double xFrac;
  final double yOffset;
  final double height;
  final double halfBase;
  final double naturalLean;
  final double phase;
}

List<_BladeSpec> _generateBlades(
  int count,
  int seed, {
  required double minH,
  required double maxH,
  required double ySpread,
}) {
  final rng = math.Random(seed);
  return List<_BladeSpec>.generate(count, (i) {
    final baseFrac = (i + 0.15 + rng.nextDouble() * 0.7) / count;
    return _BladeSpec(
      xFrac: baseFrac.clamp(0.01, 0.99),
      yOffset: (rng.nextDouble() - 0.35) * ySpread,
      height: minH + rng.nextDouble() * (maxH - minH),
      halfBase: 2.1 + rng.nextDouble() * 1.7,
      naturalLean: (rng.nextDouble() - 0.5) * 8.0,
      phase: rng.nextDouble() * math.pi * 2,
    );
  }, growable: false);
}

final List<_BladeSpec> _backGrassSpecs =
    _generateBlades(68, 101, minH: 17, maxH: 30, ySpread: 6);
final List<_BladeSpec> _contactGrassSpecs =
    _generateBlades(74, 202, minH: 15, maxH: 29, ySpread: 7);
final List<_BladeSpec> _frontMeadowSpecs =
    _generateBlades(56, 303, minH: 22, maxH: 40, ySpread: 26);

enum _BubblePhase { initialDelay, entering, visible, exiting, gap, hidden }

@immutable
class _SpeechBubbleSnap {
  const _SpeechBubbleSnap({
    required this.text,
    required this.scale,
    required this.opacity,
    required this.offsetY,
  });

  static const hidden = _SpeechBubbleSnap(
    text: "Let's find your people",
    scale: 0.42,
    opacity: 0,
    offsetY: 8,
  );

  final String text;
  final double scale;
  final double opacity;
  final double offsetY;
}

/// Drives the 12-second natural meadow story loop, C1-continuous rapid-tap &
/// drag physics, mascot speech bubble bump sequence, and slow 1.65 Hz butterfly.
class _MeadowDirector extends ChangeNotifier {
  static const double loopSeconds = 12.0;

  static const List<String> speechLines = <String>[
    "Let's find your people",
    'So... shall we?',
    'Just me and you for now, huh?',
  ];

  static const double _initialBubbleDelay = 1.85;
  static const double _bubbleEnterDur = 0.38;
  static const double _bubbleExitDur = 0.25;
  static const double _bubbleGapDur = 0.14;

  void Function(int lineIndex)? onSpeechLineEntered;

  double time = 0;
  bool _screenShown = false;

  // Critically damped camera parallax (combines drag parallax + gentle tap bias)
  Offset parallax = Offset.zero;
  Offset _parallaxVel = Offset.zero;
  Offset _dragParallax = Offset.zero;
  Offset _tapBiasParallax = Offset.zero;
  double _tapBiasHold = 0;
  bool dragActive = false;

  // Smoothly followed grass-brush position (never teleports across screen!)
  Offset _targetBrushPos = Offset.zero;
  Offset smoothBrushPos = Offset.zero;
  double brushStrength = 0;
  bool _brushInitialized = false;

  // Soft localized grass wave when tapping on one side (smoothly saturates!)
  Offset tapWavePos = Offset.zero;
  double _tapWaveHold = 0;
  double tapWaveEnv = 0;

  Offset? customButterflyTarget;
  double customButterflyTimer = 0;

  Offset butterflyNorm = const Offset(0.18, 0.78);
  Offset _butterflyVel = Offset.zero;
  double butterflyBankRad = 0;

  /// Slow, graceful wing opening (`0.28` folded up -> `1.0` wide open glide).
  double butterflyWingSpan = 0.92;

  double leftFootGrassPress = 0.3;
  double rightFootGrassPress = 0.3;
  double landGrassShock = 0;

  // Attack-Hold-Release envelopes for Lantern & Chai so rapid clicks NEVER
  // snap back to 0 — repeated taps smoothly top up hold time!
  double _lanternHold = 0;
  double lanternEnv = 0;
  double _chaiHold = 0;
  double chaiEnv = 0;

  double mascotLift = 0;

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
        offsetY: 0,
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
        offsetY: 0,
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
        // Smooth elastic bump-in: 0.44 -> 1.072 overshoot -> settles to 1.000!
        final double baseScale;
        if (p <= 0.66) {
          final k = Curves.easeOutCubic.transform(p / 0.66);
          baseScale = 0.44 + (1.072 - 0.44) * k;
        } else {
          final k = Curves.easeInOutSine.transform((p - 0.66) / 0.34);
          baseScale = 1.072 + (1.000 - 1.072) * k;
        }
        final scale = baseScale + reBump;
        final opacity = Curves.easeOut.transform((p / 0.46).clamp(0.0, 1.0));
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: scale,
          opacity: opacity,
          offsetY: (1.0 - scale) * 14.0,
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
          offsetY: -reBump * 12.0,
        );
        if (_phaseTime >= _holdDurationForLine(_lineIndex)) {
          _queuedLine = _lineIndex < 2 ? _lineIndex + 1 : null;
          _startExitingCurrent();
        }
      case _BubblePhase.exiting:
        final p = (_phaseTime / _bubbleExitDur).clamp(0.0, 1.0);
        // Smooth bump-type disappearance: anticipation swell -> elastic tuck!
        final double scale;
        if (p <= 0.28) {
          final k = Curves.easeOutSine.transform(p / 0.28);
          scale = _exitStartScale + (1.055 - _exitStartScale) * k;
        } else {
          final k = Curves.easeInCubic.transform((p - 0.28) / 0.72);
          scale = 1.055 + (0.46 - 1.055) * k;
        }
        final opacity = p <= 0.22
            ? _exitStartOpacity
            : _exitStartOpacity * (1.0 - Curves.easeIn.transform((p - 0.22) / 0.78));
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: scale,
          opacity: opacity.clamp(0.0, 1.0),
          offsetY: (1.0 - scale) * 13.0,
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
              offsetY: 8,
            );
          }
        }
      case _BubblePhase.gap:
        speechBubble.value = _SpeechBubbleSnap(
          text: speechLines[_lineIndex],
          scale: 0.44,
          opacity: 0,
          offsetY: 8,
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
    _targetBrushPos = pos;
    if (!_brushInitialized) {
      smoothBrushPos = pos;
      _brushInitialized = true;
    }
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

    // If tapped near the grass band, create a smooth saturating breeze ripple
    if (pos.dy > groundY - 65) {
      if (_tapWaveHold <= 0.01 && tapWaveEnv < 0.05) {
        tapWavePos = pos;
      } else {
        // Smoothly glide wave center if user taps nearby spots rapidly
        tapWavePos = Offset.lerp(tapWavePos, pos, 0.35)!;
      }
      _tapWaveHold = 0.26;
    }
  }

  void pulseLantern() {
    // Tops up hold timer without resetting lanternEnv!
    _lanternHold = 2.0;
    _tapBiasParallax = const Offset(0.24, 0.05);
    _tapBiasHold = 1.6;
  }

  void warmChai() {
    // Tops up hold timer without resetting chaiEnv!
    _chaiHold = 1.9;
    _tapBiasParallax = const Offset(-0.24, 0.05);
    _tapBiasHold = 1.6;
  }

  void onMascotLanded() {
    landGrassShock = 1.0;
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

    // 2. Smooth drag grass brushing & soft saturating tap wave
    final posFollow = 1 - math.pow(0.0002, dt).toDouble();
    smoothBrushPos = Offset(
      smoothBrushPos.dx + (_targetBrushPos.dx - smoothBrushPos.dx) * posFollow,
      smoothBrushPos.dy + (_targetBrushPos.dy - smoothBrushPos.dy) * posFollow,
    );
    final targetBrush = dragActive ? 1.0 : 0.0;
    final brushRate = dragActive ? 0.004 : 0.03;
    brushStrength += (targetBrush - brushStrength) * (1 - math.pow(brushRate, dt).toDouble());
    if (!dragActive && brushStrength < 0.004) brushStrength = 0;

    if (_tapWaveHold > 0) {
      _tapWaveHold = math.max(0, _tapWaveHold - dt);
      tapWaveEnv += (1.0 - tapWaveEnv) * (1 - math.pow(0.002, dt).toDouble());
    } else if (tapWaveEnv > 0) {
      tapWaveEnv *= math.pow(0.04, dt).toDouble();
      if (tapWaveEnv < 0.004) tapWaveEnv = 0;
    }

    // 3. Smooth Attack-Hold-Release envelopes for Lantern & Chai
    if (_lanternHold > 0) {
      _lanternHold = math.max(0, _lanternHold - dt);
      lanternEnv += (1.0 - lanternEnv) * (1 - math.pow(0.0015, dt).toDouble());
    } else if (lanternEnv > 0) {
      lanternEnv *= math.pow(0.08, dt).toDouble();
      if (lanternEnv < 0.003) lanternEnv = 0;
    }

    if (_chaiHold > 0) {
      _chaiHold = math.max(0, _chaiHold - dt);
      chaiEnv += (1.0 - chaiEnv) * (1 - math.pow(0.0015, dt).toDouble());
    } else if (chaiEnv > 0) {
      chaiEnv *= math.pow(0.08, dt).toDouble();
      if (chaiEnv < 0.003) chaiEnv = 0;
    }

    if (landGrassShock > 0) {
      landGrassShock = math.max(0, landGrassShock - dt * 2.2);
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

    // Smoothly blend Lantern & Chai envelopes over base story pose (never if/else!)
    final lW = lanternEnv.clamp(0.0, 1.0);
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

    final cW = (chaiEnv * (1.0 - lW * 0.5)).clamp(0.0, 1.0);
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

    final targetLeftPress = ((1.0 + _curLeftFoot / 5.2) * (0.35 - _curHipX * 0.02)).clamp(0.0, 1.0);
    final targetRightPress = ((1.0 + _curRightFoot / 5.2) * (0.35 + _curHipX * 0.02)).clamp(0.0, 1.0);
    final grassSmooth = 1 - math.pow(0.001, dt).toDouble();
    leftFootGrassPress += (targetLeftPress - leftFootGrassPress) * grassSmooth;
    rightFootGrassPress += (targetRightPress - rightFootGrassPress) * grassSmooth;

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
  final _MeadowDirector _director = _MeadowDirector();
  final ValueNotifier<double> _mascotLift = ValueNotifier<double>(0);

  late final Ticker _meadowTicker;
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
    _meadowTicker = createTicker(_onTick);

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
    if (_enter.isDismissed && !_enter.isAnimating) {
      _playEntrance(reduce: _reduceMotion);
    }
    _syncTicker();
    if (!_warmed) {
      _warmed = true;
      FirstFrameGate.afterFirstFrameShown(() {
        LaunchMarks.fullyDrawn('opening');
        if (mounted) _director.markScreenShown();
      });
      unawaited(_checkSignupResume());
    }
  }

  void _syncTicker() {
    final active = !_reduceMotion && !_leaving && _appResumed;
    if (active) {
      if (!_meadowTicker.isActive) {
        _lastTickSeconds = 0;
        unawaited(_meadowTicker.start());
      }
    } else if (_meadowTicker.isActive) {
      _meadowTicker.stop();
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
    // Turn mascot eagerly rightward along the meadow path as we accompany
    // the user into LoginScreen!
    _director.choreography.value = const MascotChoreography(
      gazeX: 0.72,
      gazeY: -0.18,
      bodyTiltDeg: 5.5,
      bodyYaw: 0.36,
      rightArmDeg: -16.0,
      leftArmDeg: 10.0,
      expression: MascotExpression.inviting,
    );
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

  void _onSkyOrMeadowTap(TapUpDetails details, Size size, double groundY) {
    _director.advanceSpeechOnTap(reduceMotion: _reduceMotion);
    if (_reduceMotion || size.width <= 0 || groundY <= 0) return;
    final pos = details.localPosition;
    if (pos.dy > groundY + 48) return;
    _fireThrottledHaptic(HapticFeedback.selectionClick);
    _director.summonButterflyAndNudge(pos, size, groundY);
  }

  void _onTapChai() {
    _fireThrottledHaptic(HapticFeedback.lightImpact);
    _director
      ..warmChai()
      ..advanceSpeechOnTap(reduceMotion: _reduceMotion);
    _mascotController.wink();
  }

  void _onTapLantern() {
    _fireThrottledHaptic(HapticFeedback.mediumImpact);
    _director
      ..pulseLantern()
      ..advanceSpeechOnTap(reduceMotion: _reduceMotion);
    _mascotController.wink();
  }

  void _onTapMascot() {
    _fireThrottledHaptic(HapticFeedback.lightImpact);
    _director.advanceSpeechOnTap(reduceMotion: _reduceMotion);
  }

  void _onMascotLand() {
    _fireThrottledHaptic(HapticFeedback.mediumImpact);
    _director.onMascotLanded();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mascotLift.removeListener(_onMascotLiftChanged);
    _mascotLift.dispose();
    _meadowTicker.dispose();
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
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final w = size.width;
    final h = size.height;
    final compact = h < 640;
    final animateLive = !_leaving && _appResumed && !_reduceMotion;

    final groundY = h * (compact ? 0.58 : 0.665);
    final mascotSize = _clamp(
      compact ? 168 : 220,
      math.min(w * 0.60, h * (compact ? 0.29 : 0.325)),
      276,
    );
    final mascotRestLeft = (w - mascotSize) / 2;
    final mascotRestTop = _meadowSurfaceY(w / 2, w, groundY) - mascotSize * 0.934 + 3.0;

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
          onTapUp: (d) => _onSkyOrMeadowTap(d, size, groundY),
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
                  // 1. Atmospheric Sky, Celestial Corona, Campus Hall, Hills & Rooted Trees
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        isComplex: true,
                        willChange: animateLive,
                        painter: _AtmosphericWorldPainter(
                          director: _director,
                          palette: palette,
                          groundY: groundY,
                          compact: compact,
                        ),
                      ),
                    ),
                  ),

                  // 2. Hero Meadow, Grounded Stump/Books/Tea & Cast-Iron Lantern,
                  //    Planted Mascot, Cleared Interactive Grass & Slow Butterfly
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _worldEnter,
                      builder: (context, child) {
                        final v = _worldEnter.value;
                        if (v >= 1.0 || _warmFrame) return child!;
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
                          // 2a. Hero Meadow, Back Grass, Realistic Wood/Books/Tea & Lantern Stand
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                isComplex: true,
                                willChange: animateLive,
                                painter: _MeadowStageAndGroundedPropsPainter(
                                  director: _director,
                                  palette: palette,
                                  groundY: groundY,
                                  mascotSize: mascotSize,
                                  compact: compact,
                                ),
                              ),
                            ),
                          ),

                          // 2b. Touch Hit Zones for Left Stump/Tea & Right Campus Lantern
                          if (!compact) ...[
                            Positioned(
                              left: w * 0.03,
                              top: groundY - 86,
                              width: w * 0.25,
                              height: 98,
                              child: Semantics(
                                button: true,
                                label: 'Campus chai and books',
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _onTapChai,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                            ),
                            Positioned(
                              right: w * 0.03,
                              top: groundY - 96,
                              width: w * 0.25,
                              height: 108,
                              child: Semantics(
                                button: true,
                                label: 'Campus lantern',
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _onTapLantern,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                            ),
                          ],

                          // 2c. Grounded Hero 3D Mascot — static Positioned + GPU Transform
                          //     with smooth rightward accompaniment glide into LoginScreen!
                          Positioned(
                            left: mascotRestLeft,
                            top: mascotRestTop,
                            child: _OutgoingMascotCompanion(
                              director: _director,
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

                          // 2d. Tabletop-Cleared Contact Grass, Nestled Shorter Wildflowers,
                          //     Smooth Vapour Steam, GPU Firefly Sprites & Slow Butterfly!
                          Positioned.fill(
                            child: IgnorePointer(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  isComplex: true,
                                  willChange: animateLive,
                                  painter: _ForegroundGrassFlowersAndButterflyPainter(
                                    director: _director,
                                    palette: palette,
                                    groundY: groundY,
                                    mascotSize: mascotSize,
                                    compact: compact,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // 2e. Mascot Speaking Message Bubble (smooth elastic bump-in & bump-out!)
                          Positioned(
                            left: 20,
                            right: 20,
                            bottom: (h - mascotRestTop + (compact ? 4 : 10)).clamp(120.0, h - viewPadding.top - 72),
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
                                      child: Transform.translate(
                                        offset: Offset(0, snap.offsetY),
                                        child: Transform.scale(
                                          scale: snap.scale,
                                          alignment: Alignment.bottomCenter,
                                          child: Center(
                                            child: MascotSpeechBubble(
                                              text: snap.text,
                                              palette: palette,
                                              compact: compact,
                                            ),
                                          ),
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
                        final v = _dockEnter.value;
                        if (v >= 1.0 || _warmFrame) return child!;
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

/// Pre-cached GPU shaders, paints, and reusable Path buffers for Layer 1 so
/// every frame paints with zero native shader allocations or GC churn.
class _WorldPaintCache {
  _WorldPaintCache(this.size, this.palette, this.groundY) {
    final w = size.width;
    final h = size.height;
    final fullRect = Offset.zero & size;

    skyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          palette.skyZenith,
          palette.skyMid,
          palette.skyHorizon,
          palette.meadowDeep,
        ],
        stops: [
          0.0,
          (groundY / h * 0.54).clamp(0.2, 0.50),
          (groundY / h * 0.96).clamp(0.55, 0.82),
          1.0,
        ],
      ).createShader(fullRect);

    outerBloomR = w * 0.82;
    outerBloomPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.celestialBloom,
          palette.celestialBloom.withValues(alpha: palette.celestialBloom.a * 0.32),
          palette.celestialBloom.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.42, 1.0],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: outerBloomR));

    innerCoronaR = w * 0.22;
    innerCoronaPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.celestialCore.withValues(alpha: palette.isDark ? 0.55 : 0.88),
          palette.celestialCore.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: innerCoronaR));

    sunDiscR = palette.isDark ? 16.5 : 22.0;
    sunDiscPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.celestialCore,
          palette.celestialCore.withValues(alpha: palette.isDark ? 0.85 : 0.92),
          palette.celestialCore.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.72, 1.0],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: sunDiscR));

    farHillPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(0.35, -1.0),
        end: const Alignment(-0.2, 0.6),
        colors: [palette.farHillLit, palette.farHillShade],
      ).createShader(Rect.fromLTWH(0, groundY * 0.58, w, groundY * 0.45));

    mistRect = Rect.fromLTWH(0, groundY * 0.62, w, groundY * 0.24);
    final mistZero = palette.valleyHaze.withValues(alpha: 0);
    mistPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [mistZero, palette.valleyHaze, mistZero],
        stops: const [0.0, 0.58, 1.0],
      ).createShader(mistRect);

    midHillPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(0.4, -1.0),
        end: const Alignment(-0.2, 0.7),
        colors: [palette.midHillLit, palette.midHillShade],
      ).createShader(Rect.fromLTWH(0, groundY * 0.68, w, h - groundY * 0.68));

    midRimPaint = Paint()
      ..color = palette.midHillRim.withValues(alpha: palette.isDark ? 0.30 : 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    // Unit cloud paint (scaled in local space -> zero createShader per frame!)
    cloudUnitPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(0.3, -1.0),
        end: const Alignment(-0.2, 1.0),
        colors: [palette.cloudLight, palette.cloudShadow],
      ).createShader(const Rect.fromLTWH(-0.5, -0.25, 1.0, 0.5));

    // Unit tree shadow, bark, seamless hillside root-fade, and foliage shaders!
    unitCastShadowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.groundShadow.withValues(alpha: palette.groundShadow.a * 0.72),
          palette.groundShadow.withValues(alpha: palette.groundShadow.a * 0.25),
          palette.groundShadow.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));

    final localHillColor = Color.lerp(palette.midHillLit, palette.midHillShade, 0.20)!;
    rootGrassTuftPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(palette.foliageHighlight, palette.midHillLit, 0.45)!,
          localHillColor,
          localHillColor.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.68, 1.0],
      ).createShader(const Rect.fromLTWH(-14, -5.5, 28, 10.5));

    unitFoliageFrontPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.38, -0.45),
        radius: 0.92,
        colors: [palette.foliageHighlight, palette.foliageMid, palette.foliageDeep],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));

    unitFoliageBackPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.35, -0.40),
        radius: 0.95,
        colors: [palette.foliageMid, palette.foliageDeep],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));

    Paint makeCypressPaint(double cy, double r) => Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.36, -0.35),
        radius: 1.05,
        colors: [palette.foliageHighlight, palette.foliageMid, palette.foliageDeep],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(Rect.fromCenter(center: Offset(0, cy), width: r * 2, height: r * 1.3));

    cypressBottomPaint = makeCypressPaint(-9, 19);
    cypressMidPaint = makeCypressPaint(-20, 15);
    cypressTopPaint = makeCypressPaint(-31, 11.5);

    unitOakTrunkPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerRight,
        end: Alignment.centerLeft,
        colors: [palette.barkLit, palette.barkMid, palette.barkShade],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(const Rect.fromLTWH(-12, -26, 24, 30));

    unitTrunkMossBlendPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          localHillColor,
          localHillColor.withValues(alpha: 0),
        ],
      ).createShader(const Rect.fromLTWH(-14, -2.5, 28, 7.5));

    unitWindowGlowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.hallWindowGlow.withValues(alpha: 0.34),
          palette.hallWindowGlow.withValues(alpha: 0),
        ],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));
  }

  final Size size;
  final OpenScreenPalette palette;
  final double groundY;

  late final Paint skyPaint;
  late final double outerBloomR;
  late final Paint outerBloomPaint;
  late final double innerCoronaR;
  late final Paint innerCoronaPaint;
  late final double sunDiscR;
  late final Paint sunDiscPaint;
  late final Paint farHillPaint;
  late final Rect mistRect;
  late final Paint mistPaint;
  late final Paint midHillPaint;
  late final Paint midRimPaint;
  late final Paint cloudUnitPaint;
  late final Paint unitCastShadowPaint;
  late final Paint rootGrassTuftPaint;
  late final Paint unitFoliageFrontPaint;
  late final Paint unitFoliageBackPaint;
  late final Paint cypressBottomPaint;
  late final Paint cypressMidPaint;
  late final Paint cypressTopPaint;
  late final Paint unitOakTrunkPaint;
  late final Paint unitTrunkMossBlendPaint;
  late final Paint unitWindowGlowPaint;

  final Paint starPaint = Paint();
  final Paint solidPaint = Paint();
  final Path farPath = Path();
  final Path midPath = Path();
  final Path midRim = Path();
  final Path scratchPath = Path();

  static final Path unitCloudPath = Path()
    ..addRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-0.50, -0.056, 1.0, 0.232),
        const Radius.circular(0.116),
      ),
    )
    ..addOval(const Rect.fromLTWH(-0.39, -0.207, 0.44, 0.39))
    ..addOval(const Rect.fromLTWH(-0.115, -0.261, 0.49, 0.45));

  // Sculpted 3-toe woody root spurs gripping the hillside naturally!
  static final Path oakTrunkPath = Path()
    ..moveTo(-11.8, 3.0)
    ..cubicTo(-7.8, 0.8, -4.8, -5.5, -3.5, -24.0)
    ..lineTo(3.5, -24.0)
    ..cubicTo(4.8, -5.5, 7.8, 0.8, 11.8, 3.0)
    ..quadraticBezierTo(7.2, 3.8, 4.4, 1.6)
    ..quadraticBezierTo(1.2, 4.8, -1.2, 4.6)
    ..quadraticBezierTo(-4.4, 1.8, -7.6, 3.6)
    ..close();

  static final Path cypressTrunkPath = Path()
    ..moveTo(-8.8, 2.6)
    ..cubicTo(-5.6, 0.8, -3.3, -3.8, -2.5, -15.5)
    ..lineTo(2.5, -15.5)
    ..cubicTo(3.3, -3.8, 5.6, 0.8, 8.8, 2.6)
    ..quadraticBezierTo(5.2, 3.2, 3.2, 1.4)
    ..quadraticBezierTo(0.6, 4.0, -1.0, 3.8)
    ..quadraticBezierTo(-3.4, 1.5, -5.8, 3.1)
    ..close();

  static Path _buildRootGrassTuft(double spread) {
    final p = Path();
    final specs = [
      (-0.85 * spread, 3.2, 1.3, 6.2, -3.4),
      (-0.48 * spread, 3.8, 1.4, 7.2, -1.8),
      (-0.12 * spread, 4.2, 1.5, 6.8, -0.5),
      (0.24 * spread, 4.0, 1.4, 7.4, 1.4),
      (0.60 * spread, 3.5, 1.3, 6.4, 2.8),
      (0.90 * spread, 3.0, 1.2, 5.4, 3.6),
    ];
    for (final g in specs) {
      _appendGrassBlade(
        p,
        bx: g.$1,
        by: g.$2,
        halfBase: g.$3,
        height: g.$4,
        tipDx: g.$5,
      );
    }
    return p;
  }

  static final Path oakRootGrassPath = _buildRootGrassTuft(10.5);
  static final Path cypressRootGrassPath = _buildRootGrassTuft(7.8);

  static Path _buildCypressTier(double baseY, double wHalf, double hTier) =>
      Path()
        ..moveTo(0, baseY - hTier)
        ..cubicTo(
          wHalf * 0.55,
          baseY - hTier * 0.55,
          wHalf * 1.12,
          baseY,
          wHalf * 0.72,
          baseY + 3,
        )
        ..quadraticBezierTo(0, baseY + 6, -wHalf * 0.72, baseY + 3)
        ..cubicTo(
          -wHalf * 1.12,
          baseY,
          -wHalf * 0.55,
          baseY - hTier * 0.55,
          0,
          baseY - hTier,
        )
        ..close();

  static final Path cypressTierBottom = _buildCypressTier(0, 19, 20);
  static final Path cypressTierMid = _buildCypressTier(-12, 14.5, 19);
  static final Path cypressTierTop = _buildCypressTier(-23, 10.5, 18);
}

/// Layer 1: Rayleigh sky, soft celestial corona, valley mist, ridge-embedded
/// 3D Campus Hall, rolling hills, and organically rooted 3D Volumetric Trees!
class _AtmosphericWorldPainter extends CustomPainter {
  _AtmosphericWorldPainter({
    required this.director,
    required this.palette,
    required this.groundY,
    required this.compact,
  }) : super(repaint: director);

  final _MeadowDirector director;
  final OpenScreenPalette palette;
  final double groundY;
  final bool compact;

  static _WorldPaintCache? _cache;

  _WorldPaintCache _ensureCache(Size size) {
    final existing = _cache;
    if (existing != null &&
        existing.size == size &&
        existing.palette == palette &&
        existing.groundY == groundY) {
      return existing;
    }
    return _cache = _WorldPaintCache(size, palette, groundY);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = _ensureCache(size);
    final w = size.width;
    final h = size.height;
    final t = director.time;
    final px = director.parallax.dx;
    final py = director.parallax.dy;

    // 1. Natural Rayleigh sky gradient
    canvas.drawRect(Offset.zero & size, c.skyPaint);

    // 2. Twinkling night stars
    if (palette.isDark) {
      const stars = [
        (0.14, 0.10, 1.1, 0.0),
        (0.28, 0.19, 0.9, 1.4),
        (0.46, 0.08, 1.2, 2.7),
        (0.63, 0.15, 0.8, 3.9),
        (0.19, 0.31, 1.0, 5.1),
        (0.54, 0.27, 0.9, 0.8),
      ];
      for (final st in stars) {
        final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * 1.4 + st.$4));
        c.starPaint.color = const Color(0xFFDCEEFF).withValues(alpha: twinkle * 0.7);
        canvas.drawCircle(
          Offset(w * st.$1 + px * 2, groundY * st.$2 + py * 1.5),
          st.$3,
          c.starPaint,
        );
      }
    }

    // 3. Soft Celestial Corona (cached shaders translated to lightPos!)
    final lightPos = Offset(w * 0.80 + px * 3.5, groundY * 0.22 + py * 2.0);
    canvas
      ..save()
      ..translate(lightPos.dx, lightPos.dy)
      ..drawCircle(Offset.zero, c.outerBloomR, c.outerBloomPaint)
      ..drawCircle(Offset.zero, c.innerCoronaR, c.innerCoronaPaint)
      ..drawCircle(Offset.zero, c.sunDiscR, c.sunDiscPaint)
      ..restore();

    // 4. Soft Volumetric Cumulus Clouds
    final c1X = ((w * 0.18 + t * 5.0) % (w + 160)) - 80 + px * 3.5;
    final c2X = ((w * 0.72 + t * 3.6) % (w + 180)) - 90 + px * 4.5;
    _paintCachedCloud(canvas, c, Offset(c1X, groundY * 0.24 + py * 2.0), w * 0.26);
    _paintCachedCloud(canvas, c, Offset(c2X, groundY * 0.35 + py * 2.5), w * 0.21);

    // 5. Far Rolling Hill
    final h1Px = px * 5.2;
    final h1Py = py * 2.8;
    final farPath = c.farPath..reset()..moveTo(-30, h);
    for (var x = -30.0; x <= w + 30; x += 20) {
      farPath.lineTo(x, _farHillY(x - h1Px, w, groundY) + h1Py);
    }
    farPath
      ..lineTo(w + 30, h)
      ..close();
    canvas.drawPath(farPath, c.farHillPaint);

    // 6. Valley Aerial-Perspective Mist
    canvas.drawRect(c.mistRect, c.mistPaint);

    // 7. 3D Campus Clock-Hall occluded cleanly behind mid-hill ridge
    final h2Px = px * 7.0;
    final h2Py = py * 3.6;
    if (!compact) {
      final hallX = w * 0.22 + h2Px * 0.9;
      final ridgeAtHall = _midHillY(hallX - h2Px, w, groundY) + h2Py;
      _paintGroundedCampusHall(
        canvas,
        c,
        Offset(hallX, ridgeAtHall + 6),
        (w / 393.0).clamp(0.82, 1.18),
      );
    }

    // 8. Mid Rolling Hill
    final midPath = c.midPath..reset()..moveTo(-30, h);
    final midRim = c.midRim..reset();
    var first = true;
    for (var x = -30.0; x <= w + 30; x += 18) {
      final y = _midHillY(x - h2Px, w, groundY) + h2Py;
      midPath.lineTo(x, y);
      if (first) {
        midRim.moveTo(x, y);
        first = false;
      } else {
        midRim.lineTo(x, y);
      }
    }
    midPath
      ..lineTo(w + 30, h)
      ..close();
    canvas
      ..drawPath(midPath, c.midHillPaint)
      ..drawPath(midRim, c.midRimPaint);

    // Subtle drifting cloud shadow gliding across the rolling mid hill for
    // living outdoor realism!
    final shadowX = ((w * 0.24 + t * 5.0) % (w + 220)) - 110 + h2Px;
    final shadowY = _midHillY(shadowX - h2Px, w, groundY) + h2Py + 22;
    c.solidPaint.color = palette.groundShadow.withValues(
      alpha: palette.isDark ? 0.14 : 0.08,
    );
    canvas
      ..save()
      ..clipPath(midPath)
      ..drawOval(
        Rect.fromCenter(center: Offset(shadowX, shadowY), width: w * 0.42, height: 26),
        c.solidPaint,
      )
      ..restore();

    // 9. Organically Grounded 3D Oak & Cypress Trees (smooth turf root mounds,
    //    mossy flared root buttresses, directional cast shadows & clover collars!)
    if (!compact) {
      final s = (w / 393.0).clamp(0.82, 1.18);
      void placeOak(double xFrac, double scale, double sinkPx) {
        final tx = w * xFrac + h2Px;
        final ty = _midHillY(tx - h2Px, w, groundY) + h2Py + sinkPx;
        final sway = _windAt(tx, t) * 0.0026;
        _paintGrounded3DOakTree(canvas, c, Offset(tx, ty), scale * s, sway);
      }

      void placeCypress(double xFrac, double scale, double sinkPx) {
        final tx = w * xFrac + h2Px;
        final ty = _midHillY(tx - h2Px, w, groundY) + h2Py + sinkPx;
        final sway = _windAt(tx, t, phase: 1.3) * 0.0024;
        _paintGrounded3DCypressTree(canvas, c, Offset(tx, ty), scale * s, sway);
      }

      placeCypress(0.085, 0.92, 9.5);
      placeOak(0.325, 0.78, 8.0);
      placeOak(0.825, 1.06, 9.5);
      placeCypress(0.932, 0.86, 12.0);
    }
  }

  void _paintCachedCloud(
    Canvas canvas,
    _WorldPaintCache c,
    Offset center,
    double width,
  ) {
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(width, width)
      ..drawPath(_WorldPaintCache.unitCloudPath, c.cloudUnitPaint)
      ..restore();
  }

  void _paintGroundedCampusHall(
    Canvas canvas,
    _WorldPaintCache c,
    Offset ridgeBase,
    double s,
  ) {
    final hallW = 74.0 * s;
    final hallH = 38.0 * s;
    final sideW = 18.0 * s;
    final baseY = ridgeBase.dy + 16 * s;
    final topY = ridgeBase.dy - hallH;
    final paint = c.solidPaint;

    // Shaded 3D left wing
    final p = c.scratchPath
      ..reset()
      ..moveTo(ridgeBase.dx - hallW * 0.52 - sideW, topY + 6 * s)
      ..lineTo(ridgeBase.dx - hallW * 0.52, topY)
      ..lineTo(ridgeBase.dx - hallW * 0.52, baseY)
      ..lineTo(ridgeBase.dx - hallW * 0.52 - sideW, baseY)
      ..close();
    paint.color = palette.hallWallSide;
    canvas.drawPath(p, paint);

    // Lit front facade
    paint.color = palette.hallWallLit;
    canvas.drawRect(
      Rect.fromLTRB(
        ridgeBase.dx - hallW * 0.52,
        topY,
        ridgeBase.dx + hallW * 0.48,
        baseY,
      ),
      paint,
    );

    // Pitched 3D Campus Roof
    final roofPeakX = ridgeBase.dx - hallW * 0.02;
    final roofPeakY = topY - 16 * s;
    p
      ..reset()
      ..moveTo(ridgeBase.dx - hallW * 0.56 - sideW, topY + 6 * s)
      ..lineTo(roofPeakX - sideW * 0.7, roofPeakY + 4 * s)
      ..lineTo(roofPeakX, roofPeakY)
      ..lineTo(ridgeBase.dx - hallW * 0.56, topY + 2 * s)
      ..close();
    paint.color = palette.hallRoofSide;
    canvas.drawPath(p, paint);

    p
      ..reset()
      ..moveTo(ridgeBase.dx - hallW * 0.57, topY + 2 * s)
      ..lineTo(roofPeakX, roofPeakY)
      ..lineTo(ridgeBase.dx + hallW * 0.53, topY + 2 * s)
      ..close();
    paint.color = palette.hallRoofLit;
    canvas.drawPath(p, paint);

    // Center Clock Gable
    p
      ..reset()
      ..moveTo(roofPeakX - 16 * s, topY + 2 * s)
      ..lineTo(roofPeakX, roofPeakY + 3 * s)
      ..lineTo(roofPeakX + 16 * s, topY + 2 * s)
      ..close();
    paint.color = palette.hallWallLit;
    canvas.drawPath(p, paint);

    paint.color = palette.hallWindowGlow;
    canvas.drawCircle(Offset(roofPeakX, topY - 4 * s), 4.8 * s, paint);

    for (final wx in const [-21.0, 0.0, 20.0]) {
      final winCenter = Offset(roofPeakX + wx * s, topY + 14 * s);
      if (palette.isDark) {
        canvas
          ..save()
          ..translate(winCenter.dx, winCenter.dy)
          ..scale(11 * s, 11 * s)
          ..drawCircle(Offset.zero, 1.0, c.unitWindowGlowPaint)
          ..restore();
      }
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromCenter(center: winCenter, width: 8.5 * s, height: 13 * s),
          topLeft: Radius.circular(4.5 * s),
          topRight: Radius.circular(4.5 * s),
          bottomLeft: Radius.circular(1.5 * s),
          bottomRight: Radius.circular(1.5 * s),
        ),
        paint,
      );
    }
  }

  void _paintUnitOval(
    Canvas canvas,
    double dx,
    double dy,
    double rx,
    double ry,
    Paint unitPaint,
  ) {
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(rx, ry)
      ..drawCircle(Offset.zero, 1.0, unitPaint)
      ..restore();
  }

  /// Seamless organic tree-to-ground attachment: directional cast shadow +
  /// 3-toe woody root spurs fading into the hillside + soft hillside-colored
  /// grass blades growing naturally between the root spurs (zero saucer ring!).
  void _paintGrounded3DOakTree(
    Canvas canvas,
    _WorldPaintCache c,
    Offset rootBase,
    double s,
    double crownSwayRad,
  ) {
    canvas
      ..save()
      ..translate(rootBase.dx, rootBase.dy)
      ..scale(s, s);

    // 1. Directional hillside cast shadow (angled left from top-right light!)
    _paintUnitOval(canvas, -6.0, 2.0, 20.0, 4.6, c.unitCastShadowPaint);

    // 2. Organic 3-toe flared woody roots + seamless bottom fade into hillside
    canvas
      ..drawPath(_WorldPaintCache.oakTrunkPath, c.unitOakTrunkPaint)
      ..drawPath(_WorldPaintCache.oakTrunkPath, c.unitTrunkMossBlendPaint)
      // 3. Soft curved hillside grass blades growing naturally between root toes!
      ..drawPath(_WorldPaintCache.oakRootGrassPath, c.rootGrassTuftPaint);

    // 4. Volumetric 5-Sphere 3D Canopy
    canvas
      ..save()
      ..translate(0, -20.0)
      ..rotate(crownSwayRad);

    _paintUnitOval(canvas, -14, -10, 14, 14, c.unitFoliageBackPaint);
    _paintUnitOval(canvas, 14, -9, 13.5, 13.5, c.unitFoliageBackPaint);
    _paintUnitOval(canvas, -8, -22, 14.5, 14.5, c.unitFoliageFrontPaint);
    _paintUnitOval(canvas, 9, -20, 15, 15, c.unitFoliageFrontPaint);
    _paintUnitOval(canvas, 0, -30, 15.5, 15.5, c.unitFoliageFrontPaint);

    canvas
      ..restore()
      ..restore();
  }

  void _paintGrounded3DCypressTree(
    Canvas canvas,
    _WorldPaintCache c,
    Offset rootBase,
    double s,
    double crownSwayRad,
  ) {
    canvas
      ..save()
      ..translate(rootBase.dx, rootBase.dy)
      ..scale(s, s);

    // 1. Directional hillside cast shadow
    _paintUnitOval(canvas, -5.0, 1.8, 16.0, 4.0, c.unitCastShadowPaint);

    // 2. Flared 3-toe bark roots + seamless hillside fade + soft grass blades
    canvas
      ..drawPath(_WorldPaintCache.cypressTrunkPath, c.unitOakTrunkPaint)
      ..drawPath(_WorldPaintCache.cypressTrunkPath, c.unitTrunkMossBlendPaint)
      ..drawPath(_WorldPaintCache.cypressRootGrassPath, c.rootGrassTuftPaint);

    // 3. Sculpted 3-Tier 3D Cypress Boughs (100% pre-cached shaders!)
    canvas
      ..save()
      ..translate(0, -12.5)
      ..rotate(crownSwayRad)
      ..drawPath(_WorldPaintCache.cypressTierBottom, c.cypressBottomPaint)
      ..drawPath(_WorldPaintCache.cypressTierMid, c.cypressMidPaint)
      ..drawPath(_WorldPaintCache.cypressTierTop, c.cypressTopPaint)
      ..restore()
      ..restore();
  }

  @override
  bool shouldRepaint(_AtmosphericWorldPainter old) =>
      old.palette != palette ||
      old.groundY != groundY ||
      old.compact != compact ||
      old.director != director;
}

/// Pre-cached shaders, paints, and sculpted local geometry for Layer 2a
/// (Meadow mound, cedar wood-grain stump, 3/4-perspective hardcover books,
/// glazed porcelain tea cup, mossy river cobbles, and wrought-iron lantern stand).
/// The meadow's near ground, which was one flat gradient from the mascot's
/// feet to the button: a dirt footpath winding up to the mascot (narrowing
/// with distance, a lit crown, soft edges, pebbles), grass tufts that grow
/// and thin out towards the viewer, and the nearest ground a little darker
/// for depth. Static, so it is recorded once per size and palette and drawn
/// as a picture each frame (with the meadow's parallax).
ui.Picture _recordGroundDetail(Size size, OpenScreenPalette p, double groundY) {
  final w = size.width;
  final h = size.height;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final top = _meadowSurfaceY(w / 2, w, groundY) + 4;

  // Depth: the ground nearest the viewer sits in a little more shade.
  canvas.drawRect(
    Rect.fromLTRB(0, top, w, h),
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [p.meadowDeep.withValues(alpha: 0), p.meadowDeep.withValues(alpha: p.isDark ? 0.45 : 0.30)],
        stops: const [0.25, 1.0],
      ).createShader(Rect.fromLTRB(0, top, w, h)),
  );

  // The footpath: s = 0 at the bottom edge (near), 1 at the mascot's feet.
  Offset centre(double s) {
    final y = top + (h + 12 - top) * math.pow(1 - s, 1.7).toDouble();
    final x = w / 2 + w * 0.15 * math.sin(s * math.pi * 1.35 + 0.5) * (1 - s * 0.9);
    return Offset(x, y);
  }

  double halfWidth(double s) => (w * 0.25) + (w * 0.045 - w * 0.25) * math.pow(s, 0.65).toDouble();

  Path band(double widthFactor) {
    const steps = 28;
    final left = <Offset>[];
    final right = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final s = i / steps;
      final c = centre(s);
      final hw = halfWidth(s) * widthFactor;
      left.add(Offset(c.dx - hw, c.dy));
      right.add(Offset(c.dx + hw, c.dy));
    }
    final path = Path()..moveTo(left.first.dx, left.first.dy);
    for (final pt in left.skip(1)) {
      path.lineTo(pt.dx, pt.dy);
    }
    for (final pt in right.reversed) {
      path.lineTo(pt.dx, pt.dy);
    }
    return path..close();
  }

  final dirtFar = Color.lerp(p.woodTopEdge, p.meadowTop, 0.45)!;
  final dirtNear = Color.lerp(p.woodBarkShade, p.woodTopEdge, 0.55)!;
  final pathRect = Rect.fromLTRB(0, top, w, h);
  canvas
    // Soft-edged bed, then the trodden lighter crown.
    ..drawPath(
      band(1),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [dirtFar.withValues(alpha: 0.55), dirtNear.withValues(alpha: p.isDark ? 0.62 : 0.78)],
        ).createShader(pathRect)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
    )
    ..drawPath(
      band(0.45),
      Paint()
        ..color = (p.isDark ? p.stoneLit : p.woodTopCenter).withValues(alpha: p.isDark ? 0.16 : 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

  // Pebbles along the edges, sized by distance.
  final rnd = math.Random(7);
  final stone = Paint()..color = p.stoneLit;
  final stoneShade = Paint()..color = p.stoneShade.withValues(alpha: 0.85);
  for (var i = 0; i < 22; i++) {
    final s = rnd.nextDouble() * 0.85;
    final c = centre(s);
    final side = rnd.nextBool() ? 1.0 : -1.0;
    final hw = halfWidth(s) * (0.82 + rnd.nextDouble() * 0.3);
    final r = 1.2 + 3.6 * (1 - s) * (0.6 + rnd.nextDouble() * 0.6);
    final at = Offset(c.dx + side * hw, c.dy);
    final oval = Rect.fromCenter(center: at, width: r * 2.2, height: r * 1.35);
    canvas
      ..drawOval(oval.shift(Offset(0, r * 0.35)), stoneShade)
      ..drawOval(oval, stone);
  }

  // Grass tufts: bigger and fewer near the viewer, none on the path.
  final tuft = Paint()
    ..shader = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [p.grassBack, p.grassMid, p.grassFrontTip],
    ).createShader(pathRect);
  final blades = Path();
  for (var i = 0; i < 46; i++) {
    final depth = math.pow(rnd.nextDouble(), 0.8).toDouble(); // 0 far .. 1 near
    final y = top + 10 + (h - top - 10) * depth;
    final x = rnd.nextDouble() * w;
    // Off the path: compare with the path centre at this height.
    final s = 1 - math.pow(((y - top) / (h + 12 - top)).clamp(0.0, 1.0), 1 / 1.7).toDouble();
    if ((x - centre(s).dx).abs() < halfWidth(s) * 1.15) continue;
    final size = 5 + 17 * depth;
    for (var b = 0; b < 4; b++) {
      final bx = x + (b - 1.5) * size * 0.22;
      final lean = (rnd.nextDouble() - 0.5) * size * 0.7;
      final bh = size * (0.7 + rnd.nextDouble() * 0.5);
      final half = 0.9 + depth * 1.4;
      blades
        ..moveTo(bx - half, y)
        ..quadraticBezierTo(bx + lean * 0.3, y - bh * 0.6, bx + lean, y - bh)
        ..quadraticBezierTo(bx + lean * 0.35 + half * 0.4, y - bh * 0.55, bx + half, y)
        ..close();
    }
  }
  canvas.drawPath(blades, tuft);
  return recorder.endRecording();
}

class _StagePropsCache {
  _StagePropsCache(this.size, this.palette, this.groundY) {
    final w = size.width;
    final h = size.height;

    stagePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [palette.meadowTop, palette.meadowMid, palette.meadowDeep],
        stops: const [0.0, 0.42, 1.0],
      ).createShader(Rect.fromLTWH(0, groundY - 22, w, h - groundY + 28));

    backGrassPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [palette.grassSunTip, palette.grassBack, palette.meadowTop],
        stops: const [0.0, 0.58, 1.0],
      ).createShader(Rect.fromLTWH(0, groundY - 50, w, 62));

    unitBouncePaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.mascotBounce,
          palette.mascotBounce.withValues(alpha: 0),
        ],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));

    unitShadowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.groundShadow,
          palette.groundShadow.withValues(alpha: palette.groundShadow.a * 0.42),
          palette.groundShadow.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));

    // --- Stump, Books & Glazed Tea Cup Shaders (in unscaled local coordinates) ---
    stumpBarkPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerRight,
        end: Alignment.centerLeft,
        colors: [
          palette.woodBarkLit,
          Color.lerp(palette.woodBarkLit, palette.woodBarkShade, 0.45)!,
          palette.woodBarkShade,
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(const Rect.fromLTWH(-31, -26, 62, 30));

    stumpMossBasePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          palette.meadowMid,
          palette.meadowMid.withValues(alpha: 0),
        ],
      ).createShader(const Rect.fromLTWH(-32, -5, 64, 9));

    woodTopRimPaint = Paint()
      ..color = Color.lerp(palette.woodBarkLit, palette.woodTopEdge, 0.35)!;

    woodTopCutPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.18, -0.15),
        radius: 0.92,
        colors: [palette.woodTopCenter, palette.woodTopEdge],
      ).createShader(const Rect.fromLTWH(-23, -32, 46, 12));

    woodGrainRingPaint = Paint()
      ..color = palette.woodBarkLit.withValues(alpha: palette.isDark ? 0.24 : 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;

    // 3/4 Perspective Lower Book (Indigo-Plum) & Upper Book (Terracotta-Rose)
    bookLowerCoverPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [palette.bookLowerLit, palette.bookLowerShade],
      ).createShader(const Rect.fromLTWH(-25, -39, 31, 13));

    bookUpperCoverPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [palette.bookUpperLit, palette.bookUpperShade],
      ).createShader(const Rect.fromLTWH(-23, -45, 27, 12));

    bookPagesPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerRight,
        end: Alignment.centerLeft,
        colors: [palette.bookPageLit, palette.bookPageShade],
      ).createShader(const Rect.fromLTWH(-20, -44, 24, 16));

    // Smooth Glazed Porcelain Tea Cup
    mugBodyPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(0.85, -0.2),
        end: const Alignment(-0.95, 0.2),
        colors: [
          palette.mugGlazeHighlight,
          palette.mugGlazeMid,
          palette.mugGlazeShade,
        ],
        stops: const [0.0, 0.46, 1.0],
      ).createShader(const Rect.fromLTWH(4, -44, 16.5, 18));

    mugInnerRimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [palette.mugGlazeShade, palette.mugGlazeHighlight],
      ).createShader(const Rect.fromLTWH(5, -45, 14.5, 5));

    teaLiquidPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.22, -0.20),
        radius: 0.88,
        colors: [palette.teaSurfaceLit, palette.teaSurfaceDeep],
      ).createShader(const Rect.fromLTWH(5.5, -44.5, 13.5, 4.2));

    // --- River Cobbles & Sculpted Cast-Iron Lantern Stand Shaders ---
    stoneMainPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.32, -0.45),
        radius: 0.92,
        colors: [palette.stoneLit, palette.stoneShade],
      ).createShader(const Rect.fromLTWH(-29, -18, 28, 19));

    stoneSmallPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.30, -0.42),
        radius: 0.92,
        colors: [palette.stoneLit, palette.stoneShade],
      ).createShader(const Rect.fromLTWH(-9, -11, 16, 12));

    ironColumnPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerRight,
        end: Alignment.centerLeft,
        colors: [
          palette.lanternMetalHighlight,
          palette.lanternMetal,
          palette.lanternMetalShade,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(const Rect.fromLTWH(-3, -52, 22, 54));

    ironRoofPaint = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(0.6, -0.8),
        end: const Alignment(-0.7, 0.8),
        colors: [
          palette.lanternMetalHighlight,
          palette.lanternMetal,
          palette.lanternMetalShade,
        ],
        stops: const [0.0, 0.50, 1.0],
      ).createShader(const Rect.fromLTWH(-6, -84, 28, 18));

    lanternGlassPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.0, 0.1),
        radius: 0.85,
        colors: [
          const Color(0xFFFFFFFF),
          palette.lanternWarmCore,
          const Color(0xFFF59E0B),
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(const Rect.fromLTWH(-2, -70, 20, 22));
  }

  final Size size;
  final OpenScreenPalette palette;
  final double groundY;

  /// The near ground (_recordGroundDetail), recorded on first use.
  late final ui.Picture groundDetail = _recordGroundDetail(size, palette, groundY);

  late final Paint stagePaint;
  late final Paint backGrassPaint;
  late final Paint unitBouncePaint;
  late final Paint unitShadowPaint;

  late final Paint stumpBarkPaint;
  late final Paint stumpMossBasePaint;
  late final Paint woodTopRimPaint;
  late final Paint woodTopCutPaint;
  late final Paint woodGrainRingPaint;
  late final Paint bookLowerCoverPaint;
  late final Paint bookUpperCoverPaint;
  late final Paint bookPagesPaint;
  late final Paint mugBodyPaint;
  late final Paint mugInnerRimPaint;
  late final Paint teaLiquidPaint;

  late final Paint stoneMainPaint;
  late final Paint stoneSmallPaint;
  late final Paint ironColumnPaint;
  late final Paint ironRoofPaint;
  late final Paint lanternGlassPaint;

  final Paint dynamicPaint = Paint();
  final Path stagePath = Path();
  final Path backBlades = Path();

  // Pre-sculpted local paths for Stump, 3D Books, Porcelain Cup & Iron Lantern!
  static final Path stumpBodyPath = Path()
    ..moveTo(-29.5, 2.2)
    ..cubicTo(-25.0, 0.5, -23.5, -8.5, -22.5, -26.0)
    ..lineTo(22.5, -26.0)
    ..cubicTo(23.5, -8.5, 25.0, 0.5, 29.5, 2.2)
    ..quadraticBezierTo(0, 5.2, -29.5, 2.2)
    ..close();

  static final Path barkFluteLeft = Path()
    ..moveTo(-12.0, -23.5)
    ..quadraticBezierTo(-12.5, -10.0, -14.8, 1.5);
  static final Path barkFluteMid = Path()
    ..moveTo(-1.5, -23.0)
    ..quadraticBezierTo(-1.8, -9.5, -2.5, 2.0);
  static final Path barkFluteRight = Path()
    ..moveTo(10.5, -23.5)
    ..quadraticBezierTo(11.2, -10.0, 13.0, 1.5);

  // Lower 3/4-perspective hardcover book resting on wood top (-26)
  static final Path lowerBookSpineAndBottom = Path()
    ..moveTo(-23.5, -29.0)
    ..quadraticBezierTo(-25.2, -31.8, -23.2, -34.2)
    ..lineTo(-15.5, -36.8)
    ..lineTo(3.5, -34.2)
    ..lineTo(3.5, -28.6)
    ..lineTo(-5.2, -26.2)
    ..close();

  static final Path lowerBookPages = Path()
    ..moveTo(-21.5, -28.8)
    ..lineTo(-5.2, -26.6)
    ..lineTo(3.0, -28.9)
    ..lineTo(3.0, -33.2)
    ..lineTo(-5.2, -31.0)
    ..lineTo(-21.5, -33.0)
    ..close();

  static final Path lowerBookTopCover = Path()
    ..moveTo(-23.4, -33.8)
    ..lineTo(-15.2, -36.6)
    ..lineTo(3.8, -34.0)
    ..lineTo(-5.0, -31.0)
    ..close();

  // Upper 3/4-perspective hardcover sketchbook slightly rotated on top
  static final Path upperBookSpineAndBottom = Path()
    ..moveTo(-21.2, -34.6)
    ..quadraticBezierTo(-22.6, -37.0, -20.8, -39.2)
    ..lineTo(-13.5, -41.5)
    ..lineTo(2.2, -39.4)
    ..lineTo(2.2, -34.5)
    ..lineTo(-5.0, -32.4)
    ..close();

  static final Path upperBookPages = Path()
    ..moveTo(-19.5, -34.4)
    ..lineTo(-5.0, -32.7)
    ..lineTo(1.8, -34.7)
    ..lineTo(1.8, -38.5)
    ..lineTo(-5.0, -36.6)
    ..lineTo(-19.5, -38.2)
    ..close();

  static final Path upperBookTopCover = Path()
    ..moveTo(-21.0, -38.8)
    ..lineTo(-13.4, -41.3)
    ..lineTo(2.5, -39.2)
    ..lineTo(-4.8, -36.5)
    ..close();

  static final Path bookmarkRibbon = Path()
    ..moveTo(-2.5, -35.2)
    ..lineTo(0.2, -35.8)
    ..lineTo(0.6, -30.8)
    ..lineTo(-0.8, -31.8)
    ..lineTo(-2.1, -30.5)
    ..close();

  // Smooth rounded glazed ceramic tea cup body (centered at x = 11.8, resting at y = -26.2)
  static final Path teaCupBody = Path()
    ..moveTo(4.4, -42.5)
    ..cubicTo(4.2, -34.0, 5.8, -27.2, 9.0, -26.5)
    ..quadraticBezierTo(11.8, -26.0, 14.6, -26.5)
    ..cubicTo(17.8, -27.2, 19.4, -34.0, 19.2, -42.5)
    ..close();

  // Sculpted 3D Cast-Iron Lantern Pedestal, Tapered Column, Neck Corbels & Head (postX = 8.5)
  static final Path ironBellPedestal = Path()
    ..moveTo(-0.5, 1.2)
    ..lineTo(17.5, 1.2)
    ..quadraticBezierTo(17.2, -1.8, 14.8, -2.5)
    ..cubicTo(13.8, -6.5, 12.6, -9.5, 12.2, -13.0)
    ..lineTo(4.8, -13.0)
    ..cubicTo(4.4, -9.5, 3.2, -6.5, 2.2, -2.5)
    ..quadraticBezierTo(-0.2, -1.8, -0.5, 1.2)
    ..close();

  static final Path ironTaperedShaft = Path()
    ..moveTo(5.2, -13.0)
    ..lineTo(6.1, -46.5)
    ..lineTo(10.9, -46.5)
    ..lineTo(11.8, -13.0)
    ..close();

  static final Path ironCradleBrackets = Path()
    ..moveTo(4.2, -46.5)
    ..cubicTo(2.0, -47.2, 0.8, -49.5, 1.2, -51.5)
    ..lineTo(15.8, -51.5)
    ..cubicTo(16.2, -49.5, 15.0, -47.2, 12.8, -46.5)
    ..close();

  static final Path lanternGlassChamber = Path()
    ..moveTo(1.6, -51.8)
    ..lineTo(-0.4, -68.2)
    ..lineTo(17.4, -68.2)
    ..lineTo(15.4, -51.8)
    ..close();

  static final Path lanternLowerRoof = Path()
    ..moveTo(-3.6, -67.8)
    ..quadraticBezierTo(2.0, -72.2, 5.2, -74.5)
    ..lineTo(11.8, -74.5)
    ..quadraticBezierTo(15.0, -72.2, 20.6, -67.8)
    ..quadraticBezierTo(8.5, -66.5, -3.6, -67.8)
    ..close();

  static final Path lanternUpperCupola = Path()
    ..moveTo(4.4, -74.2)
    ..quadraticBezierTo(8.5, -80.2, 12.6, -74.2)
    ..close();
}

/// Layer 2a: Hero Meadow, Back Grass, Realistic Cedar Stump + 3D Perspective
/// Books + Smooth Glazed Tea Cup, and Sculpted Cast-Iron Campus Lantern Stand!
class _MeadowStageAndGroundedPropsPainter extends CustomPainter {
  _MeadowStageAndGroundedPropsPainter({
    required this.director,
    required this.palette,
    required this.groundY,
    required this.mascotSize,
    required this.compact,
  }) : super(repaint: director);

  final _MeadowDirector director;
  final OpenScreenPalette palette;
  final double groundY;
  final double mascotSize;
  final bool compact;

  static _StagePropsCache? _cache;

  _StagePropsCache _ensureCache(Size size) {
    final existing = _cache;
    if (existing != null &&
        existing.size == size &&
        existing.palette == palette &&
        existing.groundY == groundY) {
      return existing;
    }
    return _cache = _StagePropsCache(size, palette, groundY);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = _ensureCache(size);
    final w = size.width;
    final h = size.height;
    final t = director.time;
    final px = director.parallax.dx * 9.0;
    final py = director.parallax.dy * 4.5;

    // 1. Hero Meadow Mound
    final stagePath = c.stagePath..reset()..moveTo(-30, h);
    for (var x = -30.0; x <= w + 30; x += 16) {
      stagePath.lineTo(x, _meadowSurfaceY(x - px * 0.5, w, groundY) + py);
    }
    stagePath
      ..lineTo(w + 30, h)
      ..close();
    canvas
      ..drawPath(stagePath, c.stagePaint)
      // 1b. The near ground: path, pebbles, tufts (recorded once).
      ..save()
      ..translate(px * 0.5, py)
      ..drawPicture(c.groundDetail)
      ..restore();

    // 2. Root-Blended Back Grass Layer
    final backBlades = c.backBlades..reset();
    for (final b in _backGrassSpecs) {
      final bx = b.xFrac * w + px * 0.85;
      final by = _meadowSurfaceY(bx, w, groundY) + py + b.yOffset * 0.4 + 2.0;
      final bend = b.naturalLean + _windAt(bx, t, phase: b.phase) * 0.9;
      _appendGrassBlade(
        backBlades,
        bx: bx,
        by: by,
        halfBase: b.halfBase,
        height: b.height,
        tipDx: bend,
      );
    }
    canvas.drawPath(backBlades, c.backGrassPaint);

    // 3. Mascot Bounce-Light & Grounded Sole Contact Shadow (GPU RadialGradient!)
    final mascotX = w / 2 + px;
    final centerGroundY = _meadowSurfaceY(w / 2, w, groundY) + py;
    final lift = director.mascotLift.clamp(0.0, 1.0);
    final shadowScale = 1.0 - lift * 0.28;

    canvas
      ..save()
      ..translate(mascotX, centerGroundY + 3)
      ..scale(mascotSize * 0.46, mascotSize * 0.11)
      ..drawCircle(Offset.zero, 1.0, c.unitBouncePaint)
      ..restore()
      ..save()
      ..translate(mascotX, centerGroundY + 2)
      ..scale(mascotSize * 0.34 * shadowScale, mascotSize * 0.068 * shadowScale)
      ..drawCircle(Offset.zero, 1.0, c.unitShadowPaint)
      ..restore();

    // 4. Grounded 3D Midground Props
    if (!compact) {
      final s = (w / 393.0).clamp(0.80, 1.18);
      final leftX = w * 0.145 + px * 0.94;
      final leftY = _meadowSurfaceY(leftX, w, groundY) + py + 4.5;
      _paintRealisticStumpBooksAndTea(canvas, c, Offset(leftX, leftY), s);

      final rightX = w * 0.855 + px * 0.94;
      final rightY = _meadowSurfaceY(rightX, w, groundY) + py + 5.0;
      _paintRealisticLanternAndCobbles(canvas, c, Offset(rightX, rightY), s);
    }
  }

  void _paintRealisticStumpBooksAndTea(
    Canvas canvas,
    _StagePropsCache c,
    Offset rootBase,
    double s,
  ) {
    final p = c.dynamicPaint;
    canvas
      ..save()
      ..translate(rootBase.dx, rootBase.dy)
      ..scale(s, s);

    // 1. Directional soil & turf contact shadow
    canvas
      ..save()
      ..translate(-4.0, 2.2)
      ..scale(38.0, 8.2)
      ..drawCircle(Offset.zero, 1.0, c.unitShadowPaint)
      ..restore();

    // 2. Sculpted Cedar Stump Bark + Natural Bark Flutes + Mossy Root Blend
    canvas
      ..drawPath(_StagePropsCache.stumpBodyPath, c.stumpBarkPaint)
      ..drawPath(_StagePropsCache.stumpBodyPath, c.stumpMossBasePaint);

    p
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.3
      ..color = palette.woodBarkShade.withValues(alpha: 0.48);
    canvas
      ..drawPath(_StagePropsCache.barkFluteLeft, p)
      ..drawPath(_StagePropsCache.barkFluteMid, p)
      ..drawPath(_StagePropsCache.barkFluteRight, p);

    // Bevelled cambium bark rim + smooth radial heartwood top + concentric rings
    p.style = PaintingStyle.fill;
    canvas
      ..drawOval(const Rect.fromLTWH(-22.75, -31.6, 45.5, 11.2), c.woodTopRimPaint)
      ..drawOval(const Rect.fromLTWH(-21.3, -31.1, 42.6, 9.8), c.woodTopCutPaint)
      ..drawOval(const Rect.fromLTWH(-14.5, -29.5, 30.0, 6.6), c.woodGrainRingPaint)
      ..drawOval(const Rect.fromLTWH(-7.25, -27.95, 16.5, 3.5), c.woodGrainRingPaint);

    // 3. Smooth 3/4-Perspective Hardcover Books resting flat on left wood top!
    p.color = const Color(0x36000000);
    canvas
      ..drawOval(const Rect.fromLTWH(-25.0, -28.9, 29.0, 6.2), p)
      // Lower book: spine/backboard + recessed ivory page block + angled top cover
      ..drawPath(_StagePropsCache.lowerBookSpineAndBottom, c.bookLowerCoverPaint)
      ..drawPath(_StagePropsCache.lowerBookPages, c.bookPagesPaint)
      ..drawPath(_StagePropsCache.lowerBookTopCover, c.bookLowerCoverPaint);

    // Subtle gold foil spine bands + cover rim sheen on lower book
    p
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = const Color(0x88FFD98C);
    canvas
      ..drawLine(const Offset(-23.2, -30.5), const Offset(-22.2, -33.2), p)
      ..drawLine(const Offset(-19.5, -29.8), const Offset(-18.6, -32.5), p);

    // Inter-book ambient shadow + Upper terracotta sketchbook + silk bookmark!
    p
      ..style = PaintingStyle.fill
      ..color = const Color(0x29000000);
    canvas
      ..drawOval(const Rect.fromLTWH(-21.5, -35.3, 24.0, 4.2), p)
      ..drawPath(_StagePropsCache.upperBookSpineAndBottom, c.bookUpperCoverPaint)
      ..drawPath(_StagePropsCache.upperBookPages, c.bookPagesPaint)
      ..drawPath(_StagePropsCache.upperBookTopCover, c.bookUpperCoverPaint);

    p.color = const Color(0xFFF5B841);
    canvas.drawPath(_StagePropsCache.bookmarkRibbon, p);

    // 4. Smooth Glazed Ceramic Tea Cup resting on right wood top!
    p.color = const Color(0x3B000000);
    canvas.drawOval(const Rect.fromLTWH(4.5, -28.0, 14.2, 4.0), p);

    // Sculpted 3D Ear Handle (shaded outer stroke + glazed highlight inner stroke)
    const handleRect = Rect.fromLTWH(16.2, -40.2, 6.2, 9.6);
    p
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.6
      ..color = palette.mugGlazeShade;
    canvas.drawArc(handleRect, -math.pi * 0.48, math.pi * 0.96, false, p);
    p
      ..strokeWidth = 1.3
      ..color = palette.mugGlazeHighlight;
    canvas.drawArc(handleRect, -math.pi * 0.42, math.pi * 0.78, false, p);

    // Smooth curved porcelain cup body + footed ceramic ring
    p
      ..style = PaintingStyle.fill
      ..color = palette.mugGlazeShade;
    canvas
      ..drawOval(const Rect.fromLTWH(7.2, -27.55, 9.2, 2.5), p)
      ..drawPath(_StagePropsCache.teaCupBody, c.mugBodyPaint);

    // Soft vertical specular glaze reflection along right side of cup belly
    p.color = palette.mugGlazeHighlight.withValues(alpha: 0.65);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(15.2, -40.2, 1.8, 9.5), const Radius.circular(1.0)),
      p,
    );

    // Porcelain lip, shaded inner wall, glossy masala tea & warm meniscus highlight
    p.color = palette.mugGlazeHighlight;
    canvas
      ..drawOval(const Rect.fromLTWH(4.4, -44.75, 14.8, 4.5), p)
      ..drawOval(const Rect.fromLTWH(5.3, -44.15, 13.0, 3.5), c.mugInnerRimPaint)
      ..drawOval(const Rect.fromLTWH(5.9, -43.55, 11.8, 2.9), c.teaLiquidPaint);

    p
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = const Color(0x99FFF2D6);
    canvas.drawArc(
      const Rect.fromLTWH(6.9, -43.15, 9.8, 2.1),
      0.15,
      math.pi * 0.7,
      false,
      p,
    );

    canvas.restore();
  }

  void _paintRealisticLanternAndCobbles(
    Canvas canvas,
    _StagePropsCache c,
    Offset rootBase,
    double s,
  ) {
    final boost = director.lanternEnv;
    final glowPulse = 0.88 + 0.12 * math.sin(director.time * 2.3) + boost * 0.36;
    final p = c.dynamicPaint;

    canvas
      ..save()
      ..translate(rootBase.dx, rootBase.dy)
      ..scale(s, s);

    // 1. Warm pool of golden lantern light cast onto the meadow grass!
    final groundCastAlpha = (palette.lanternGroundCast.a * glowPulse).clamp(0.0, 0.88);
    final groundCastColor = palette.lanternGroundCast.withValues(alpha: groundCastAlpha);
    const groundCastRect = Rect.fromLTWH(-49.0, -9.0, 94.0, 22.0);
    canvas.drawOval(
      groundCastRect,
      Paint()
        ..shader = RadialGradient(
          colors: [groundCastColor, groundCastColor.withValues(alpha: 0)],
        ).createShader(groundCastRect),
    );

    // 2. Ground AO shadow under cobbles & cast-iron pedestal
    canvas
      ..save()
      ..translate(-3.0, 2.0)
      ..scale(34.0, 7.2)
      ..drawCircle(Offset.zero, 1.0, c.unitShadowPaint)
      ..restore();

    // 3. Smooth 3D River Cobbles + Soft Velvet Moss Cushion beside stand
    canvas
      ..drawRRect(
        RRect.fromRectAndCorners(
          const Rect.fromLTWH(-27.0, -14.5, 25.0, 16.0),
          topLeft: const Radius.circular(12),
          topRight: const Radius.circular(10),
          bottomLeft: const Radius.circular(5),
          bottomRight: const Radius.circular(5),
        ),
        c.stoneMainPaint,
      )
      // Soft moss cap on main cobble
      ..drawRRect(
        RRect.fromRectAndCorners(
          const Rect.fromLTWH(-23.0, -14.8, 15.0, 4.6),
          topLeft: const Radius.circular(6),
          topRight: const Radius.circular(6),
          bottomLeft: const Radius.circular(3),
          bottomRight: const Radius.circular(3),
        ),
        p..style = PaintingStyle.fill..color = palette.meadowTop,
      )
      // Smaller companion pebble nestled in front
      ..drawRRect(
        RRect.fromRectAndCorners(
          const Rect.fromLTWH(-9.5, -8.5, 13.5, 9.8),
          topLeft: const Radius.circular(6.5),
          topRight: const Radius.circular(6.5),
          bottomLeft: const Radius.circular(3.5),
          bottomRight: const Radius.circular(3.5),
        ),
        c.stoneSmallPaint,
      );

    // 4. Sculpted 3D Cast-Iron Pedestal, Tapered Column & Neck Corbel Cradle!
    canvas
      ..drawPath(_StagePropsCache.ironBellPedestal, c.ironColumnPaint)
      // Decorative torus collar moldings
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(3.6, -14.6, 9.8, 2.6), const Radius.circular(1.3)),
        c.ironColumnPaint,
      )
      ..drawPath(_StagePropsCache.ironTaperedShaft, c.ironColumnPaint)
      // Mid-shaft astragal ring + neck capital ring + curved wrought-iron cradle
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(5.0, -31.0, 7.0, 2.0), const Radius.circular(1.0)),
        c.ironColumnPaint,
      )
      ..drawPath(_StagePropsCache.ironCradleBrackets, c.ironColumnPaint);

    // 5. Soft Warm Atmospheric Glow Halo around Lantern Chamber
    const headCenter = Offset(8.5, -60.0);
    final haloR = 35.0 + boost * 14.0;
    final haloAlpha = ((palette.isDark ? 0.56 : 0.42) * glowPulse).clamp(0.0, 0.90);
    canvas.drawCircle(
      headCenter,
      haloR,
      Paint()
        ..shader = RadialGradient(
          colors: [
            palette.lanternWarmCore.withValues(alpha: haloAlpha),
            palette.lanternWarmCore.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: headCenter, radius: haloR)),
    );

    // 6. Tapered 3D Hexagonal Glass Coach Chamber + Glowing Filament Bulb Core!
    canvas.drawPath(_StagePropsCache.lanternGlassChamber, c.lanternGlassPaint);

    // Bright glowing Edison/mantle bulb inside glass
    p
      ..style = PaintingStyle.fill
      ..color = const Color(0xFFFFFFFF);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(6.3, -63.0, 4.4, 6.8), const Radius.circular(2.2)),
      p,
    );

    // 3D Iron Frame Mullion Struts (outer tapered cage + central perspective bar)
    p
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round
      ..color = palette.lanternMetal;
    canvas.drawPath(_StagePropsCache.lanternGlassChamber, p);
    p
      ..strokeWidth = 1.15
      ..color = palette.lanternMetalShade.withValues(alpha: 0.82);
    canvas
      ..drawLine(const Offset(5.4, -68.0), const Offset(6.2, -52.0), p)
      ..drawLine(const Offset(11.6, -68.0), const Offset(10.8, -52.0), p);

    // 7. Double-Tiered Pitched Coach Roof Cap, Eaves & Top Finial!
    canvas
      ..drawPath(_StagePropsCache.lanternLowerRoof, c.ironRoofPaint)
      ..drawPath(_StagePropsCache.lanternUpperCupola, c.ironRoofPaint);

    p
      ..style = PaintingStyle.fill
      ..color = palette.lanternMetalHighlight;
    canvas.drawCircle(const Offset(8.5, -79.2), 1.9, p);
    p
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = palette.lanternMetal;
    canvas.drawCircle(const Offset(8.5, -81.5), 1.5, p);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MeadowStageAndGroundedPropsPainter old) =>
      old.palette != palette ||
      old.groundY != groundY ||
      old.mascotSize != mascotSize ||
      old.compact != compact ||
      old.director != director;
}

/// Pre-cached GPU paints, unit shaders, and reusable Path buffers for Layer 2d
/// (Tabletop-cleared grass, shorter wildflowers, smooth vapour steam, fireflies,
/// and the slow 3D butterfly).
class _ForegroundCache {
  _ForegroundCache(this.size, this.palette, this.groundY) {
    final w = size.width;
    final h = size.height;

    contactGrassPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [palette.grassSunTip, palette.grassMid, palette.meadowTop],
        stops: const [0.0, 0.55, 0.96],
      ).createShader(Rect.fromLTWH(0, groundY - 46, w, 62));

    final fgRidgeY = groundY + 34.0;
    fgGrassPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [palette.grassFrontTip, palette.meadowMid, palette.meadowDeep],
        stops: const [0.0, 0.24, 1.0],
      ).createShader(Rect.fromLTWH(0, fgRidgeY - 52, w, h - fgRidgeY + 60));

    stemPaint = Paint()
      ..color = palette.stemColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    leafPaint = Paint()..color = palette.grassMid;

    stamenUnitPaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0.25, -0.35),
        colors: [Color(0xFFFFF6B3), Color(0xFFF59E0B)],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));

    for (var i = 0; i < _flowerSpecs.length; i++) {
      final f = _flowerSpecs[i];
      petalUnitPaints.add(
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0.25, -0.35),
            colors: [f.petalA, f.petalB],
          ).createShader(const Rect.fromLTRB(-1, -1, 1, 1)),
      );
    }

    unitFireflyHaloPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.pollenGlow.withValues(alpha: palette.pollenGlow.a * 0.55),
          palette.pollenGlow.withValues(alpha: 0),
        ],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));
  }

  final Size size;
  final OpenScreenPalette palette;
  final double groundY;

  /// The near ground again, over the foreground bank (which is opaque).
  late final ui.Picture groundDetail = _recordGroundDetail(size, palette, groundY);

  late final Paint contactGrassPaint;
  late final Paint fgGrassPaint;
  late final Paint stemPaint;
  late final Paint leafPaint;
  late final Paint stamenUnitPaint;
  late final Paint unitFireflyHaloPaint;
  final List<Paint> petalUnitPaints = <Paint>[];

  final Paint dynamicPaint = Paint();
  final Path contactPath = Path();
  final Path fgBank = Path();
  final Path fgBlades = Path();
  final Path stemPath = Path();
  final Path steamPath = Path();

  //Shorter, naturally nestled wildflowers!
  static const _flowerSpecs = [
    (xFrac: 0.068, yOff: 12.5, stemH: 16.5, petalA: Color(0xFFFF9AD5), petalB: Color(0xFFE03E9B), size: 8.6),
    (xFrac: 0.268, yOff: 15.0, stemH: 14.5, petalA: Color(0xFFFFFFFF), petalB: Color(0xFFDCEBFF), size: 7.8),
    (xFrac: 0.732, yOff: 14.5, stemH: 15.0, petalA: Color(0xFFFFF4B8), petalB: Color(0xFFF5B82E), size: 8.0),
    (xFrac: 0.935, yOff: 11.5, stemH: 17.0, petalA: Color(0xFFFFA8DF), petalB: Color(0xFFD9389A), size: 8.5),
  ];

  // Static Butterfly Assets (allocated ONCE for the lifetime of the app!)
  static final Path butterflyUpperWing = Path()
    ..moveTo(1.5, -1)
    ..cubicTo(3, -12, 14, -15, 16.5, -7.5)
    ..cubicTo(18, -2, 10, 2, 1.5, 1)
    ..close();

  static final Path butterflyLowerWing = Path()
    ..moveTo(1.5, 1)
    ..cubicTo(11, 0, 14, 6, 10.5, 10.5)
    ..cubicTo(7, 13, 2, 9, 1.5, 3)
    ..close();

  static final Paint butterflyBorderPaint = Paint()..color = const Color(0xFF391561);
  static final Paint butterflyUpperFillPaint = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topRight,
      end: Alignment.bottomLeft,
      colors: [Color(0xFFA8F5FF), Color(0xFFF54AE0)],
    ).createShader(const Rect.fromLTWH(1.5, -13, 15.5, 14));

  static final Paint butterflyLowerFillPaint = Paint()
    ..shader = const LinearGradient(
      colors: [Color(0xFFFF85E8), Color(0xFF88DEF2)],
    ).createShader(const Rect.fromLTWH(1.5, 0, 12, 11.5));

  static final Paint butterflyBodyPaint = Paint()..color = const Color(0xFF280D47);
  static final Paint butterflyAntennaPaint = Paint()
    ..color = const Color(0xFF391561)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1
    ..strokeCap = StrokeCap.round;

  static final Path butterflyAntLeft = Path()
    ..moveTo(-0.8, -8.5)
    ..quadraticBezierTo(-3.5, -13, -5.5, -13.5);
  static final Path butterflyAntRight = Path()
    ..moveTo(0.8, -8.5)
    ..quadraticBezierTo(3.5, -13, 5.5, -13.5);
}

/// Layer 2d: Tabletop-Cleared Contact Grass, Shorter Nestled 3D Wildflowers,
/// Smooth Gradient Vapour Steam, GPU Firefly Sprites, and Slow 3D Butterfly!
class _ForegroundGrassFlowersAndButterflyPainter extends CustomPainter {
  _ForegroundGrassFlowersAndButterflyPainter({
    required this.director,
    required this.palette,
    required this.groundY,
    required this.mascotSize,
    required this.compact,
  }) : super(repaint: director);

  final _MeadowDirector director;
  final OpenScreenPalette palette;
  final double groundY;
  final double mascotSize;
  final bool compact;

  static _ForegroundCache? _cache;

  static const _pollenSeeds = [
    (x: 0.16, y: 0.46, r: 2.0, sp: 0.24, ph: 0.3),
    (x: 0.31, y: 0.34, r: 1.6, sp: 0.21, ph: 1.7),
    (x: 0.48, y: 0.28, r: 2.1, sp: 0.26, ph: 2.9),
    (x: 0.66, y: 0.38, r: 1.8, sp: 0.22, ph: 4.1),
    (x: 0.81, y: 0.32, r: 2.2, sp: 0.20, ph: 0.9),
    (x: 0.74, y: 0.56, r: 2.0, sp: 0.25, ph: 2.2),
  ];

  _ForegroundCache _ensureCache(Size size) {
    final existing = _cache;
    if (existing != null &&
        existing.size == size &&
        existing.palette == palette &&
        existing.groundY == groundY) {
      return existing;
    }
    return _cache = _ForegroundCache(size, palette, groundY);
  }

  double _bladeBendAt(double bx, double by, double naturalLean, double phase, double w) {
    var bend = naturalLean + _windAt(bx, director.time, phase: phase);

    final px = director.parallax.dx * 9.0;
    final mascotX = w / 2 + px;
    final leftFootX = mascotX - mascotSize * 0.135;
    final rightFootX = mascotX + mascotSize * 0.135;

    final dLeft = bx - leftFootX;
    if (dLeft.abs() < 42) {
      final falloff = 1.0 - dLeft.abs() / 42.0;
      bend += (dLeft >= 0 ? 1.0 : -1.0) *
          falloff *
          (10.5 * director.leftFootGrassPress + 17.0 * director.landGrassShock);
    }

    final dRight = bx - rightFootX;
    if (dRight.abs() < 42) {
      final falloff = 1.0 - dRight.abs() / 42.0;
      bend += (dRight >= 0 ? 1.0 : -1.0) *
          falloff *
          (10.5 * director.rightFootGrassPress + 17.0 * director.landGrassShock);
    }

    if (director.brushStrength > 0.005) {
      final dx = bx - director.smoothBrushPos.dx;
      final dy = by - director.smoothBrushPos.dy;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist < 76) {
        final falloff = (1.0 - dist / 76.0) * director.brushStrength;
        bend += (dx >= 0 ? 1.0 : -1.0) * falloff * 22.0;
      }
    }

    if (director.tapWaveEnv > 0.005) {
      final dx = bx - director.tapWavePos.dx;
      if (dx.abs() < 84) {
        final falloff = (1.0 - dx.abs() / 84.0) * director.tapWaveEnv;
        bend += (dx >= 0 ? 1.0 : -1.0) * falloff * 9.5;
      }
    }
    return bend;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = _ensureCache(size);
    final w = size.width;
    final h = size.height;
    final t = director.time;
    final px = director.parallax.dx * 9.0;
    final py = director.parallax.dy * 4.5;
    final mascotX = w / 2 + px;
    final s = (w / 393.0).clamp(0.80, 1.18);

    final stumpX = w * 0.145 + px * 0.94;
    final stumpRootY = _meadowSurfaceY(stumpX, w, groundY) + py + 4.5;
    final lanternX = w * 0.855 + px * 0.94;
    final lanternRootY = _meadowSurfaceY(lanternX, w, groundY) + py + 5.0;

    // 1. Contact Grass Layer — keeps clean tabletop & cobble clearance so grass
    //    hugs ONLY the bottom 6–8px of the stump roots & river cobbles (never
    //    overlapping the wood tabletop, books, tea cup, or slicing across stone!)
    final contactPath = c.contactPath..reset();
    for (final b in _contactGrassSpecs) {
      final bx = b.xFrac * w + px;
      var by = _meadowSurfaceY(bx, w, groundY) + py + b.yOffset * 0.35 + 4.0;

      final distMascot = ((bx - mascotX).abs() / (mascotSize * 0.42)).clamp(0.0, 1.0);
      var heightScale = 0.46 + 0.54 * distMascot;

      if (!compact) {
        // Stump table clearance: smooth-step from 0.24 at stump to 1.0 outside
        final dStump = (bx - stumpX).abs();
        if (dStump < 44 * s) {
          final clearT = _smoothstep(26 * s, 44 * s, dStump);
          heightScale = math.min(heightScale, 0.24 + 0.76 * clearT);
          // Anchor base neatly along stump root edge so bottom bark lip is buried!
          by = by * clearT + (stumpRootY + 2.8 * s) * (1.0 - clearT);
        }

        // Cobbles & lantern stand clearance: hugs bottom of cobbles cleanly!
        final dLantern = (bx - lanternX).abs();
        if (dLantern < 40 * s) {
          final clearT = _smoothstep(24 * s, 40 * s, dLantern);
          heightScale = math.min(heightScale, 0.26 + 0.74 * clearT);
          by = by * clearT + (lanternRootY + 2.4 * s) * (1.0 - clearT);
        }
      }

      final bend = _bladeBendAt(bx, by, b.naturalLean, b.phase, w) *
          (0.35 + 0.65 * heightScale);
      _appendGrassBlade(
        contactPath,
        bx: bx,
        by: by,
        halfBase: b.halfBase * 0.88,
        height: b.height * heightScale,
        tipDx: bend,
      );
    }
    canvas.drawPath(contactPath, c.contactGrassPaint);

    // 2. Shorter, Nestled 3D Wildflowers with Basal Leaves
    if (!compact) {
      final stemPath = c.stemPath;
      for (var i = 0; i < _ForegroundCache._flowerSpecs.length; i++) {
        final f = _ForegroundCache._flowerSpecs[i];
        final fx = f.xFrac * w + px * 0.9;
        final fy = _meadowSurfaceY(fx, w, groundY) + py + f.yOff;
        final tipBend = _bladeBendAt(fx, fy, 0, f.xFrac * 5.0, w) * 0.44;
        final headPos = Offset(fx + tipBend, fy - f.stemH);

        // Two nestled basal leaves hugging the stem root
        stemPath
          ..reset()
          ..moveTo(fx, fy + 2)
          ..quadraticBezierTo(fx - 5.5, fy - 4.5, fx - 8.0, fy - 2.0)
          ..quadraticBezierTo(fx - 4.0, fy + 1.0, fx, fy + 2)
          ..moveTo(fx, fy + 2)
          ..quadraticBezierTo(fx + 5.5, fy - 5.0, fx + 8.2, fy - 2.2)
          ..quadraticBezierTo(fx + 4.2, fy + 1.0, fx, fy + 2);
        canvas.drawPath(stemPath, c.leafPaint);

        stemPath
          ..reset()
          ..moveTo(fx, fy + 3.5)
          ..quadraticBezierTo(fx + tipBend * 0.34, fy - f.stemH * 0.55, headPos.dx, headPos.dy);
        canvas.drawPath(stemPath, c.stemPaint);

        _paintCachedWildflower(
          canvas,
          c,
          headPos,
          f.size,
          tipBend * 0.024,
          c.petalUnitPaints[i],
        );
      }
    }

    // 3. Continuous Foreground Meadow Bank + Seamless Foreground Grass
    final fgPx = -director.parallax.dx * 13.0;
    final fgRidgeY = groundY + 34.0 + py;
    final fgBank = c.fgBank..reset()..moveTo(-30, h);
    for (var x = -30.0; x <= w + 30; x += 22) {
      final wave = math.sin((x - fgPx) * 0.015) * 5.5;
      fgBank.lineTo(x, _meadowSurfaceY(x, w, fgRidgeY) + wave);
    }
    fgBank
      ..lineTo(w + 30, h)
      ..close();

    final fgBlades = c.fgBlades..reset();
    for (final b in _frontMeadowSpecs) {
      final bx = b.xFrac * w + fgPx;
      final rootY = _meadowSurfaceY(bx, w, fgRidgeY) +
          math.sin((bx - fgPx) * 0.015) * 5.5 +
          3.0;
      final bend = _bladeBendAt(bx, rootY, b.naturalLean, b.phase, w) * 1.08;
      _appendGrassBlade(
        fgBlades,
        bx: bx,
        by: rootY,
        halfBase: b.halfBase * 1.04,
        height: b.height * 0.74,
        tipDx: bend,
      );
    }
    canvas
      ..drawPath(fgBank, c.fgGrassPaint)
      // The path, pebbles and tufts continue on the bank, aligned with the
      // stage's copy (same offset), under the swaying front grass.
      ..save()
      ..clipPath(fgBank)
      ..translate(px * 0.5, py)
      ..drawPicture(c.groundDetail)
      ..restore()
      ..drawPath(fgBlades, c.fgGrassPaint);

    // 4. Smooth Translucent Tapered Tea Vapour Plumes (faded softly at both ends!)
    if (!compact) {
      final mugRimX = stumpX + 11.8 * s;
      final mugRimY = stumpRootY - 43.2 * s;
      final boost = director.chaiEnv;
      for (var i = 0; i < 2; i++) {
        final p = (t * 0.34 + i * 0.5) % 1.0;
        final baseSteam = palette.isDark ? 0.42 : 0.54;
        final env = math.sin(p * math.pi) * (baseSteam + boost * 0.32);
        if (env <= 0.01) continue;

        final baseX = mugRimX + (i == 0 ? -1.8 : 1.8) * s;
        final baseY = mugRimY - p * 4.0 * s;
        final topY = baseY - (14.0 + p * 12.0) * s;
        final sway = math.sin(p * math.pi * 2.0 + i * 2.1) * 3.2 * s +
            _windAt(mugRimX, t) * 0.22 * p;

        final steam = c.steamPath
          ..reset()
          ..moveTo(baseX, baseY)
          ..cubicTo(
            baseX - sway * 0.5,
            baseY - (baseY - topY) * 0.36,
            baseX + sway * 1.1,
            baseY - (baseY - topY) * 0.70,
            baseX + sway * 0.85,
            topY,
          );

        final midSteam = const Color(0xFFFFFFFF).withValues(alpha: env.clamp(0.0, 0.65));
        const zeroSteam = Color(0x00FFFFFF);
        canvas.drawPath(
          steam,
          c.dynamicPaint
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = (1.6 + p * 1.4) * s
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [zeroSteam, midSteam, zeroSteam],
              stops: const [0.0, 0.45, 1.0],
            ).createShader(Rect.fromLTRB(baseX - 8 * s, topY, baseX + 8 * s, baseY)),
        );
      }
      c.dynamicPaint.shader = null;
    }

    // 5. Hardware-Accelerated Radial-Sprite Firefly / Pollen Motes (zero MaskFilter.blur!)
    for (final m in _pollenSeeds) {
      final rise = (t * m.sp + m.ph) % 1.0;
      final mx = w * m.x + math.sin(t * 0.9 + m.ph) * 12 + _windAt(w * m.x, t) * 0.5;
      final my = groundY * (m.y + 0.32 * (1.0 - rise));
      final pulse = math.sin(rise * math.pi) * (0.55 + 0.45 * math.sin(t * 2.4 + m.ph));
      if (pulse <= 0.04) continue;

      final haloR = m.r * (2.6 + pulse * 1.2);
      canvas
        ..save()
        ..translate(mx, my)
        ..scale(haloR, haloR)
        ..drawCircle(Offset.zero, 1.0, c.unitFireflyHaloPaint)
        ..restore();

      c.dynamicPaint
        ..style = PaintingStyle.fill
        ..color = palette.pollenGlow.withValues(alpha: (palette.pollenGlow.a * pulse).clamp(0.0, 1.0));
      canvas.drawCircle(Offset(mx, my), m.r * 0.95, c.dynamicPaint);
    }

    // 6. Slow-Gliding Dual-Wing 3D Butterfly (zero allocations per frame!)
    if (!compact) {
      _paintCachedButterfly(
        canvas,
        Offset(director.butterflyNorm.dx * w, director.butterflyNorm.dy * groundY),
        wingSpan: director.butterflyWingSpan,
        bankRad: director.butterflyBankRad,
      );
    }
  }

  void _paintCachedWildflower(
    Canvas canvas,
    _ForegroundCache c,
    Offset center,
    double r,
    double tiltRad,
    Paint petalUnitPaint,
  ) {
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..rotate(tiltRad);

    final pr = r * 0.48;
    for (var i = 0; i < 5; i++) {
      final angle = (i * 2 * math.pi / 5) - math.pi / 2;
      canvas
        ..save()
        ..translate(math.cos(angle) * r * 0.58, math.sin(angle) * r * 0.58)
        ..scale(pr, pr)
        ..drawCircle(Offset.zero, 1.0, petalUnitPaint)
        ..restore();
    }

    final coreR = r * 0.38;
    canvas
      ..scale(coreR, coreR)
      ..drawCircle(Offset.zero, 1.0, c.stamenUnitPaint)
      ..restore();
  }

  void _paintCachedButterfly(
    Canvas canvas,
    Offset pos, {
    required double wingSpan,
    required double bankRad,
  }) {
    canvas
      ..save()
      ..translate(pos.dx, pos.dy)
      ..rotate(bankRad - 0.12);

    for (final sign in const [-1.0, 1.0]) {
      canvas
        ..save()
        ..scale(sign * wingSpan, 1.0)
        ..drawPath(_ForegroundCache.butterflyUpperWing, _ForegroundCache.butterflyBorderPaint)
        ..save()
        ..scale(0.84, 0.82)
        ..translate(1.2, -1.0)
        ..drawPath(_ForegroundCache.butterflyUpperWing, _ForegroundCache.butterflyUpperFillPaint)
        ..restore()
        ..drawPath(_ForegroundCache.butterflyLowerWing, _ForegroundCache.butterflyBorderPaint)
        ..save()
        ..scale(0.80, 0.80)
        ..translate(1.2, 1.2)
        ..drawPath(_ForegroundCache.butterflyLowerWing, _ForegroundCache.butterflyLowerFillPaint)
        ..restore()
        ..restore();
    }

    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-1.8, -6.5, 3.6, 14.0), const Radius.circular(2)),
        _ForegroundCache.butterflyBodyPaint,
      )
      ..drawCircle(const Offset(0, -7.2), 2.2, _ForegroundCache.butterflyBorderPaint)
      ..drawPath(_ForegroundCache.butterflyAntLeft, _ForegroundCache.butterflyAntennaPaint)
      ..drawPath(_ForegroundCache.butterflyAntRight, _ForegroundCache.butterflyAntennaPaint)
      ..restore();
  }

  @override
  bool shouldRepaint(_ForegroundGrassFlowersAndButterflyPainter old) =>
      old.palette != palette ||
      old.groundY != groundY ||
      old.mascotSize != mascotSize ||
      old.compact != compact ||
      old.director != director;
}

/// Appends one organically arched, soft-curved grass blade into [target].
void _appendGrassBlade(
  Path target, {
  required double bx,
  required double by,
  required double halfBase,
  required double height,
  required double tipDx,
}) {
  final bendDip = (tipDx.abs() * 0.26).clamp(0.0, height * 0.45);
  final tipX = bx + tipDx;
  final tipY = by - height + bendDip;
  final ctrlX = bx + tipDx * 0.22;
  final ctrlY = by - height * 0.72;

  target
    ..moveTo(bx - halfBase, by + 2)
    ..quadraticBezierTo(ctrlX - halfBase * 0.32, ctrlY, tipX, tipY)
    ..quadraticBezierTo(ctrlX + halfBase * 0.32, ctrlY + 2, bx + halfBase, by + 2)
    ..close();
}

/// Smoothly counter-tracks [SlideUnder]'s leftward drift and guides the
/// opening-screen mascot upward-right along the meadow path as [LoginScreen]
/// slides in, handing off continuously to [LoginScreen]'s walking mascot.
class _OutgoingMascotCompanion extends StatelessWidget {
  const _OutgoingMascotCompanion({
    required this.director,
    required this.child,
  });

  final _MeadowDirector director;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final sec = ModalRoute.of(context)?.secondaryAnimation;
    final width = MediaQuery.sizeOf(context).width;
    final listenable = sec != null ? Listenable.merge([director, sec]) : director;
    return AnimatedBuilder(
      animation: listenable,
      child: child,
      builder: (context, cachedChild) {
        final raw = (sec?.value ?? 0.0).clamp(0.0, 1.0);
        if (raw <= 0.001) {
          return Transform.translate(
            offset: Offset(director.parallax.dx * 9.0, director.parallax.dy * 4.5),
            child: cachedChild,
          );
        }
        final s = Curves.easeInOutCubic.transform(raw);
        final stepArc = math.sin(raw * math.pi * 2.0).abs();
        // Counter-track SlideUnder's -0.30*width drift and step smoothly
        // up-right toward LoginScreen's meadow ridge!
        final dx = director.parallax.dx * 9.0 * (1.0 - s) +
            (width * 0.28 + 44.0) * s;
        final dy = director.parallax.dy * 4.5 * (1.0 - s) -
            66.0 * s -
            9.0 * stepArc;
        return Transform.translate(
          offset: Offset(dx, dy),
          child: Transform.rotate(
            angle: 0.085 * s,
            alignment: Alignment.bottomCenter,
            child: Transform.scale(
              scale: 1.0 - 0.34 * s,
              alignment: Alignment.bottomCenter,
              child: cachedChild,
            ),
          ),
        );
      },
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
    ref.read(signupControllerProvider.notifier).previewStep(step, finishing: finishing);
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
