import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// High-level emotional eye and facial expression for [MeetifyyMascot].
enum MascotExpression {
  /// Relaxed, curious open eyes.
  neutral,

  /// Warm welcoming Duchenne eye smile + gentle rosy glow.
  warm,

  /// Curious, inviting asymmetric eye perk ("So... shall we?").
  inviting,

  /// Playful, fond half-lidded amused eyes ("Just me and you for now, huh?").
  playful,

  /// Bashful look-away expression with warm cheek blush ("I'll look away.").
  shy,
}

/// Frame-synced pose offsets driven by a surrounding scene or story loop
/// (e.g. foot-tapping to a speaker beat, waving at a prop, or dancing) while
/// keeping natural blinks and one-shot tap reactions active.
@immutable
class MascotChoreography {
  const MascotChoreography({
    this.gazeX = 0,
    this.gazeY = 0,
    this.hipShiftX = 0,
    this.bodyTiltDeg = 0,
    this.bodyYaw = 0,
    this.squashX = 1,
    this.squashY = 1,
    this.hopY = 0,
    this.leftArmDeg = 0,
    this.rightArmDeg = 0,
    this.leftFootLift = 0,
    this.rightFootLift = 0,
    this.expression = MascotExpression.neutral,
  });

  static const idle = MascotChoreography();

  final double gazeX;
  final double gazeY;
  final double hipShiftX;
  final double bodyTiltDeg;

  /// Horizontal 3D torso & body rotation (`-1.0` left 3/4 turn .. `0.0` front
  /// .. `+1.0` right 3/4 turn).
  final double bodyYaw;
  final double squashX;
  final double squashY;
  final double hopY;
  final double leftArmDeg;
  final double rightArmDeg;
  final double leftFootLift;
  final double rightFootLift;
  final MascotExpression expression;
}

/// Programmatic handle for triggering [MeetifyyMascot] reactions from any
/// screen (e.g. celebrating a successful sign-in, reacting to a tap, or
/// greeting the user on launch).
class MeetifyyMascotController {
  VoidCallback? _onWinkAndHop;
  VoidCallback? _onWink;
  VoidCallback? _onWave;
  VoidCallback? _onCelebrate;

  /// Triggers the mascot's playful squash-and-stretch hop, right-eye wink,
  /// and specular sparkle burst.
  void winkAndHop() => _onWinkAndHop?.call();

  /// Triggers a solo right-eye wink and sparkle burst without hopping.
  void wink() => _onWink?.call();

  /// Triggers an enthusiastic arm wave with a friendly lean, bounce, and wink.
  void wave() => _onWave?.call();

  /// Triggers a joyful double-bounce celebration with arms raised and multi-star
  /// sparkle burst.
  void celebrate() => _onCelebrate?.call();

  void _attach({
    required VoidCallback onWinkAndHop,
    required VoidCallback onWink,
    required VoidCallback onWave,
    required VoidCallback onCelebrate,
  }) {
    _onWinkAndHop = onWinkAndHop;
    _onWink = onWink;
    _onWave = onWave;
    _onCelebrate = onCelebrate;
  }

  void _detach() {
    _onWinkAndHop = null;
    _onWink = null;
    _onWave = null;
    _onCelebrate = null;
  }
}

/// The 3D vinyl Meetifyy mascot rendered natively via Flutter's GPU-accelerated
/// [CustomPainter] with zero background, zero scenery, and zero external assets.
///
/// All vector geometry, gradients, shaders, and paints are pre-allocated once in
/// logical coordinates and cached statically so every animation frame allocates
/// nothing and runs smoothly at 60/120 fps inside a [RepaintBoundary].
///
/// The mascot's resting face looks straight ahead with balanced, equal-sized
/// glossy cyan eyes inside recessed crimson-magenta sockets, and comes alive
/// with articulated arms, gentle body sway, foot bounce, curious glancing,
/// touch-reactive 3D parallax, waving, and celebratory hops.
class MeetifyyMascot extends StatefulWidget {
  const MeetifyyMascot({
    super.key,
    this.size = 120,
    this.animate = true,
    this.interactive = true,
    this.expressive = false,
    this.grounded = false,
    this.rimLight = false,
    this.eyesClosed = false,
    this.lookAwaySide = 0.0,
    this.expression = MascotExpression.neutral,
    this.gazeOffset,
    this.compressionListenable,
    this.choreography,
    this.controller,
    this.onTap,
    this.onLand,
    this.onLiftChanged,
    this.semanticLabel = 'Meetifyy mascot',
  });

  /// Square layout size in logical pixels. The mascot scales crisply to any size.
  final double size;

  /// Enables idle breathing float, natural periodic blinks, subtle limb sway,
  /// and gentle curious eye saccades. Automatically pauses when the platform
  /// requests reduced motion (`MediaQuery.disableAnimationsOf`).
  final bool animate;

  /// When true, tapping the mascot cycles playful reactions (Wink & Hop,
  /// Wave, Celebrate) with sparkle bursts, and dragging/hovering adds 3D
  /// parallax and eye tracking.
  final bool interactive;

  /// Enables livelier autonomous character behaviors (curious head tilts,
  /// periodic playful mini-bounces, and occasional friendly waves) for hero
  /// showcases like the opening screen.
  final bool expressive;

  /// When true, keeps the mascot's feet firmly planted on the ground at rest
  /// (zero mid-air levitation), breathing via subtle sole-anchored squash and
  /// stretch instead of floating vertically.
  final bool grounded;

  /// Enables the subtle Fresnel rim-light boost along the torso edge.
  final bool rimLight;

  /// Smoothly closes both glossy cyan eyes into peaceful curved closed eyelids,
  /// e.g. when politely looking away on a password screen.
  final bool eyesClosed;

  /// Smoothly turns the mascot's 3D torso, shoulders, feet, crown, and face
  /// toward a side wall (`-1.0` left wall .. `0.0` straight ahead .. `+1.0`
  /// right wall), e.g. when hiding its eyes at the edge of the login screen.
  final double lookAwaySide;

  /// Base facial expression when not overridden by [choreography].
  final MascotExpression expression;

  /// Optional normalized gaze direction where `(-1, -1)` is top-left, `(0, 0)`
  /// is straight ahead, and `(1, 1)` is bottom-right. When null, the mascot
  /// looks straight ahead and performs gentle autonomous glances if [animate]
  /// is enabled.
  final Offset? gazeOffset;

  /// Optional external pull-down squash compression (`0.0` at rest -> `1.0` full
  /// springboard crouch) so a stage gesture can compress the mascot smoothly
  /// before launching a hop.
  final ValueListenable<double>? compressionListenable;

  /// Optional frame-synced pose choreography driven by an environment loop.
  final ValueListenable<MascotChoreography>? choreography;

  /// Optional controller to trigger [MeetifyyMascotController.winkAndHop],
  /// [MeetifyyMascotController.wink], [MeetifyyMascotController.wave], or
  /// [MeetifyyMascotController.celebrate] programmatically.
  final MeetifyyMascotController? controller;

  /// Optional callback invoked when the mascot is tapped while [interactive]
  /// is enabled (e.g. for haptic feedback or UI reactions).
  final VoidCallback? onTap;

  /// Optional callback fired at the exact landing impact frame of a hop so a
  /// host stage can trigger floor bounce or colour shockwaves in sync.
  final VoidCallback? onLand;

  /// Optional notifier updated with the mascot's current normalized vertical
  /// lift (`0.0` at rest -> `1.0` at peak hop) so a host stage can sync its
  /// floor shadow or glow ring with zero widget rebuilds.
  final ValueNotifier<double>? onLiftChanged;

  /// Accessibility label for screen readers. Pass `null` to exclude from
  /// semantics when used decoratively.
  final String? semanticLabel;

  @override
  State<MeetifyyMascot> createState() => _MeetifyyMascotState();
}

class _MeetifyyMascotState extends State<MeetifyyMascot>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _MascotFrameState _frame = _MascotFrameState();

  double _elapsedSeconds = 0;
  double? _hopStartSeconds;
  bool _hopLandedFired = false;
  double? _winkStartSeconds;
  double? _waveStartSeconds;
  double? _celebrateStartSeconds;
  bool _celebrateLandedFired = false;
  int _tapCycle = 0;

  Offset _targetParallax = Offset.zero;
  Offset _currentParallax = Offset.zero;
  Offset _eyeLeadParallax = Offset.zero;
  double _laggedBodyTilt = 0;
  double _laggedHipShift = 0;
  double _lastTickSeconds = 0;

  // Smoothly damped choreography channels so external director transitions or
  // rapid clicks never snap arms, feet, tilt, or squash in a single frame.
  double _smoothChoreoTilt = 0;
  double _smoothChoreoSquashX = 1;
  double _smoothChoreoSquashY = 1;
  double _smoothChoreoHopY = 0;
  double _smoothChoreoLeftArm = 0;
  double _smoothChoreoRightArm = 0;
  double _smoothChoreoLeftFoot = 0;
  double _smoothChoreoRightFoot = 0;

  // Gentle additive micro-bounce energy when tapped rapidly while already
  // mid-gesture, preventing mid-air resets or hyper-extended stacked limbs.
  double _rapidTapPerk = 0;
  double _rapidTapPerkVel = 0;
  double _smoothEyesClosed = 0;

  /// The look-away turn is a damped spring (velocity, last target): a small
  /// wind-up the other way, the turn, a slight overshoot, then rest.
  double _lookVelocity = 0;
  double _smoothOtherYaw = 0;
  double _lookTarget = 0;
  double _smoothLookAwaySide = 0;
  double _smoothBodyYaw = 0;
  double _smoothSmileCheek = 0;
  double _smoothUpperLid = 0;
  double _smoothCuriousAsym = 0;
  double _smoothBlush = 0;

  bool _reduceMotion = false;

  static const double _hopDuration = 0.72;
  static const double _winkDuration = 0.54;
  static const double _sparkleDuration = 0.68;
  static const double _waveDuration = 1.05;
  static const double _celebrateDuration = 1.12;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.compressionListenable?.addListener(_onCompressionChanged);
    widget.choreography?.addListener(_onCompressionChanged);
    widget.controller?._attach(
      onWinkAndHop: _triggerWinkAndHop,
      onWink: _triggerWink,
      onWave: _triggerWave,
      onCelebrate: _triggerCelebrate,
    );
    _applyStaticState();
  }

  void _onCompressionChanged() {
    if (_reduceMotion) {
      _applyStaticState();
      return;
    }
    _syncTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(MeetifyyMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.compressionListenable != widget.compressionListenable) {
      oldWidget.compressionListenable?.removeListener(_onCompressionChanged);
      widget.compressionListenable?.addListener(_onCompressionChanged);
    }
    if (oldWidget.choreography != widget.choreography) {
      oldWidget.choreography?.removeListener(_onCompressionChanged);
      widget.choreography?.addListener(_onCompressionChanged);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach();
      widget.controller?._attach(
        onWinkAndHop: _triggerWinkAndHop,
        onWink: _triggerWink,
        onWave: _triggerWave,
        onCelebrate: _triggerCelebrate,
      );
    }
    if (oldWidget.gazeOffset != widget.gazeOffset ||
        oldWidget.animate != widget.animate ||
        oldWidget.expressive != widget.expressive ||
        oldWidget.rimLight != widget.rimLight ||
        oldWidget.eyesClosed != widget.eyesClosed ||
        oldWidget.lookAwaySide != widget.lookAwaySide ||
        oldWidget.expression != widget.expression) {
      if (!widget.animate && !_hasActiveOneShot && !_hasPendingEyeClose) {
        _applyStaticState();
      }
      _syncTicker();
    }
  }

  @override
  void dispose() {
    widget.compressionListenable?.removeListener(_onCompressionChanged);
    widget.choreography?.removeListener(_onCompressionChanged);
    widget.controller?._detach();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  bool get _hasActiveOneShot {
    final hop = _hopStartSeconds;
    if (hop != null && _elapsedSeconds - hop < _hopDuration) return true;
    final wink = _winkStartSeconds;
    if (wink != null &&
        _elapsedSeconds - wink < math.max(_winkDuration, _sparkleDuration)) {
      return true;
    }
    final wave = _waveStartSeconds;
    if (wave != null && _elapsedSeconds - wave < _waveDuration) return true;
    final celebrate = _celebrateStartSeconds;
    if (celebrate != null && _elapsedSeconds - celebrate < _celebrateDuration) {
      return true;
    }
    if (_rapidTapPerk.abs() > 0.001 || _rapidTapPerkVel.abs() > 0.005) {
      return true;
    }
    return false;
  }

  bool get _hasActiveParallax {
    final choreo = widget.choreography?.value;
    final explicitGaze = widget.gazeOffset ??
        (choreo != null ? Offset(choreo.gazeX, choreo.gazeY) : null);
    final desired = explicitGaze != null
        ? _clampedGaze(explicitGaze)
        : _targetParallax;
    return (desired - _currentParallax).distanceSquared > 0.0001 ||
        (desired - _eyeLeadParallax).distanceSquared > 0.0001 ||
        (_targetParallax == Offset.zero &&
            explicitGaze == null &&
            _currentParallax.distanceSquared > 0.0001);
  }

  bool get _hasPendingChoreo {
    final choreo = widget.choreography?.value;
    final targetTilt = choreo?.bodyTiltDeg ?? 0.0;
    final targetSqX = choreo?.squashX ?? 1.0;
    final targetSqY = choreo?.squashY ?? 1.0;
    final targetHopY = choreo?.hopY ?? 0.0;
    final targetLArm = choreo?.leftArmDeg ?? 0.0;
    final targetRArm = choreo?.rightArmDeg ?? 0.0;
    final targetLFoot = choreo?.leftFootLift ?? 0.0;
    final targetRFoot = choreo?.rightFootLift ?? 0.0;
    return (_smoothChoreoTilt - targetTilt).abs() > 0.02 ||
        (_smoothChoreoSquashX - targetSqX).abs() > 0.002 ||
        (_smoothChoreoSquashY - targetSqY).abs() > 0.002 ||
        (_smoothChoreoHopY - targetHopY).abs() > 0.05 ||
        (_smoothChoreoLeftArm - targetLArm).abs() > 0.05 ||
        (_smoothChoreoRightArm - targetRArm).abs() > 0.05 ||
        (_smoothChoreoLeftFoot - targetLFoot).abs() > 0.05 ||
        (_smoothChoreoRightFoot - targetRFoot).abs() > 0.05;
  }

  MascotExpression get _activeExpression {
    final c = widget.choreography?.value.expression;
    if (c != null && c != MascotExpression.neutral) return c;
    return widget.expression;
  }

  static (double smile, double upperLid, double asym, double blush)
      _targetsForExpression(MascotExpression expr, {required bool eyesClosed}) {
    if (eyesClosed) {
      return switch (expr) {
        MascotExpression.shy => (0.55, 0.0, 0.0, 0.85),
        _ => (0.35, 0.0, 0.0, 0.45),
      };
    }
    return switch (expr) {
      MascotExpression.neutral => (0.0, 0.0, 0.0, 0.0),
      MascotExpression.warm => (0.90, 0.0, 0.0, 0.36),
      MascotExpression.inviting => (0.38, 0.0, 1.0, 0.22),
      MascotExpression.playful => (0.78, 0.21, 0.40, 0.52),
      MascotExpression.shy => (0.45, 0.14, 0.0, 0.82),
    };
  }

  bool get _hasPendingEyeClose {
    final target = widget.eyesClosed ? 1.0 : 0.0;
    final targetLook = widget.lookAwaySide.clamp(-1.0, 1.0);
    // The same composition the tick builds: the spring's look straight in,
    // the story yaw and parallax weighted by what the look leaves.
    final choreoYaw = widget.choreography?.value.bodyYaw ?? 0.0;
    final lookWeight = 1.0 - targetLook.abs();
    final targetYaw = (targetLook + choreoYaw * lookWeight + _currentParallax.dx * 0.14 * lookWeight)
        .clamp(-1.08, 1.08);
    final (tSmile, tLid, tAsym, tBlush) = _targetsForExpression(
      _activeExpression,
      eyesClosed: widget.eyesClosed,
    );
    return (_smoothEyesClosed - target).abs() > 0.002 ||
        (_smoothLookAwaySide - targetLook).abs() > 0.002 ||
        _lookVelocity.abs() > 0.01 ||
        (_smoothBodyYaw - targetYaw).abs() > 0.002 ||
        (_smoothSmileCheek - tSmile).abs() > 0.002 ||
        (_smoothUpperLid - tLid).abs() > 0.002 ||
        (_smoothCuriousAsym - tAsym).abs() > 0.002 ||
        (_smoothBlush - tBlush).abs() > 0.002;
  }

  bool get _shouldTick {
    if (_reduceMotion) return false;
    final comp = widget.compressionListenable?.value ?? 0.0;
    return widget.animate ||
        _hasActiveOneShot ||
        _hasActiveParallax ||
        _hasPendingEyeClose ||
        _hasPendingChoreo ||
        comp > 0.001;
  }

  void _syncTicker() {
    if (_shouldTick) {
      if (!_ticker.isActive) {
        _lastTickSeconds = 0;
        _ticker.start();
      }
    } else {
      if (_ticker.isActive) {
        _ticker.stop();
      }
      _applyStaticState();
    }
  }

  void _applyStaticState() {
    final choreo = widget.choreography?.value;
    final gaze = _clampedGaze(
      widget.gazeOffset ??
          (choreo != null ? Offset(choreo.gazeX, choreo.gazeY) : null),
    );
    _currentParallax = gaze;
    _eyeLeadParallax = gaze;
    _laggedBodyTilt = choreo?.bodyTiltDeg ?? 0;
    _laggedHipShift = choreo?.hipShiftX ?? 0;
    _smoothChoreoTilt = choreo?.bodyTiltDeg ?? 0;
    _smoothChoreoSquashX = choreo?.squashX ?? 1;
    _smoothChoreoSquashY = choreo?.squashY ?? 1;
    _smoothChoreoHopY = choreo?.hopY ?? 0;
    _smoothChoreoLeftArm = choreo?.leftArmDeg ?? 0;
    _smoothChoreoRightArm = choreo?.rightArmDeg ?? 0;
    _smoothChoreoLeftFoot = choreo?.leftFootLift ?? 0;
    _smoothChoreoRightFoot = choreo?.rightFootLift ?? 0;
    _rapidTapPerk = 0;
    _rapidTapPerkVel = 0;
    _smoothEyesClosed = widget.eyesClosed ? 1.0 : 0.0;
    _smoothLookAwaySide = widget.lookAwaySide.clamp(-1.0, 1.0);
    // At rest where it was put: no phantom wind-up when animation resumes.
    _lookTarget = _smoothLookAwaySide;
    _lookVelocity = 0;
    final look = _smoothLookAwaySide;
    final choreoYaw = widget.choreography?.value.bodyYaw ?? 0.0;
    _smoothBodyYaw = (look +
            choreoYaw * (1.0 - look.abs()) +
            _currentParallax.dx * 0.14 * (1.0 - look.abs()))
        .clamp(-1.0, 1.0);
    final (tSmile, tLid, tAsym, tBlush) = _targetsForExpression(
      _activeExpression,
      eyesClosed: widget.eyesClosed,
    );
    _smoothSmileCheek = tSmile;
    _smoothUpperLid = tLid;
    _smoothCuriousAsym = tAsym;
    _smoothBlush = tBlush;
    final closedScale = widget.eyesClosed ? 0.16 : 1.0;
    final double staticLeftArm;
    final double staticRightArm;
    if (look > 0.001) {
      staticLeftArm = 48.0 * look;
      staticRightArm = -40.0 * look;
    } else if (look < -0.001) {
      staticLeftArm = 40.0 * look;
      staticRightArm = -48.0 * look;
    } else {
      staticLeftArm = 0;
      staticRightArm = 0;
    }
    _frame.update(
      floatY: 0,
      hopY: _smoothChoreoHopY,
      hipShiftX: _laggedHipShift,
      crownLagX: 0,
      hopScaleX: _smoothChoreoSquashX,
      hopScaleY: _smoothChoreoSquashY,
      bodyTiltDeg: (look.abs() > 0.01 ? 6.8 * look : (widget.eyesClosed ? -3.0 : 0)) + _smoothChoreoTilt,
      bodyYaw: _smoothBodyYaw,
      leftArmDeltaDeg: staticLeftArm + _smoothChoreoLeftArm,
      rightArmDeltaDeg: staticRightArm + _smoothChoreoRightArm,
      leftFootLiftY: _smoothChoreoLeftFoot,
      rightFootLiftY: _smoothChoreoRightFoot,
      leftEyeScaleY: closedScale * (1.0 - 0.05 * tAsym),
      rightEyeScaleY: closedScale * (1.0 + 0.05 * tAsym),
      eyeCloseProgress: _smoothEyesClosed,
      lookAwaySide: look,
      smileCheek: _smoothSmileCheek,
      upperLidDroop: _smoothUpperLid,
      cheekBlush: _smoothBlush,
      eyeOffsetX: gaze.dx * 10,
      eyeOffsetY: gaze.dy * 3,
      parallaxX: gaze.dx,
      parallaxY: gaze.dy,
      sparkleProgress: -1,
      celebrationSparkles: false,
    );
    final lift = widget.onLiftChanged;
    if (lift != null && lift.value != 0) lift.value = 0;
  }

  bool get _hasActiveBodyGesture {
    final hop = _hopStartSeconds;
    if (hop != null && _elapsedSeconds - hop < _hopDuration * 0.88) return true;
    final wave = _waveStartSeconds;
    if (wave != null && _elapsedSeconds - wave < _waveDuration * 0.88) {
      return true;
    }
    final celebrate = _celebrateStartSeconds;
    if (celebrate != null &&
        _elapsedSeconds - celebrate < _celebrateDuration * 0.88) {
      return true;
    }
    return false;
  }

  void _addRapidTapPerk() {
    // Smooth velocity impulse (clamped so rapid 10Hz clicking stays soft & joyful!)
    _rapidTapPerkVel = (_rapidTapPerkVel + 5.5).clamp(-8.0, 9.0);
  }

  void _triggerWinkSafe() {
    final currentWink = _winkStartSeconds;
    // Never snap a half-closed eye back to 1.0 open if already mid-wink!
    if (currentWink != null &&
        _elapsedSeconds - currentWink < _winkDuration * 0.88) {
      return;
    }
    _winkStartSeconds = _elapsedSeconds;
  }

  void _triggerWinkAndHop() {
    if (_reduceMotion) return;
    if (_hasActiveBodyGesture) {
      _addRapidTapPerk();
      _triggerWinkSafe();
      _syncTicker();
      return;
    }
    _hopStartSeconds = _elapsedSeconds;
    _hopLandedFired = false;
    _triggerWinkSafe();
    _syncTicker();
  }

  void _triggerWink() {
    if (_reduceMotion) return;
    _triggerWinkSafe();
    _syncTicker();
  }

  void _triggerWave() {
    if (_reduceMotion) return;
    if (_hasActiveBodyGesture) {
      _addRapidTapPerk();
      _triggerWinkSafe();
      _syncTicker();
      return;
    }
    _waveStartSeconds = _elapsedSeconds;
    _triggerWinkSafe();
    _syncTicker();
  }

  void _triggerCelebrate() {
    if (_reduceMotion) return;
    if (_hasActiveBodyGesture) {
      _addRapidTapPerk();
      _triggerWinkSafe();
      _syncTicker();
      return;
    }
    _celebrateStartSeconds = _elapsedSeconds;
    _celebrateLandedFired = false;
    _triggerWinkSafe();
    _syncTicker();
  }

  void _handleInteractiveTap() {
    if (_hasActiveBodyGesture) {
      _addRapidTapPerk();
      _triggerWinkSafe();
      _syncTicker();
      widget.onTap?.call();
      return;
    }
    if (widget.expressive) {
      switch (_tapCycle % 3) {
        case 0:
          _triggerWinkAndHop();
        case 1:
          _triggerWave();
        default:
          _triggerCelebrate();
      }
      _tapCycle++;
    } else {
      _triggerWinkAndHop();
    }
    widget.onTap?.call();
  }

  void _updatePointer(Offset localPosition) {
    if (!widget.interactive || _reduceMotion || widget.size <= 0) return;
    final normX = ((localPosition.dx / widget.size) * 2 - 1).clamp(-1.0, 1.0);
    final normY = ((localPosition.dy / widget.size) * 2 - 1).clamp(-1.0, 1.0);
    _targetParallax = Offset(normX, normY);
    _syncTicker();
  }

  void _resetPointer() {
    if (_targetParallax == Offset.zero) return;
    _targetParallax = Offset.zero;
    _syncTicker();
  }

  static Offset _clampedGaze(Offset? gaze) {
    if (gaze == null) return Offset.zero;
    return Offset(gaze.dx.clamp(-1.0, 1.0), gaze.dy.clamp(-1.0, 1.0));
  }

  void _onTick(Duration elapsed) {
    final seconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final dt = _lastTickSeconds == 0
        ? (1 / 60)
        : (seconds - _lastTickSeconds).clamp(0.0, 0.05);
    _lastTickSeconds = seconds;
    _elapsedSeconds += dt;

    final t = _elapsedSeconds;

    // 1. Idle breathing & sway (grounded mode keeps soles 100% planted!).
    double floatY = 0;
    double idleScaleX = 1;
    double idleScaleY = 1;
    double bodyTiltDeg = 0;
    double leftArmDeltaDeg = 0;
    double rightArmDeltaDeg = 0;
    double leftFootLiftY = 0;
    double rightFootLiftY = 0;

    final choreo = widget.choreography?.value;

    if (widget.animate) {
      // Multi-harmonic golden-ratio organic breathing (never metronomic!)
      final primaryFreq = widget.expressive ? 1.56 : 1.32;
      final breathRaw = 0.68 * math.sin(t * primaryFreq) +
          0.32 * math.sin(t * primaryFreq * 1.618 + 1.15);
      final breathWave = (breathRaw * 0.5 + 0.5).clamp(0.0, 1.0);
      if (widget.grounded) {
        // Sole-anchored vinyl breathing: zero mid-air floating!
        idleScaleX = 1.0 - 0.013 * breathWave;
        idleScaleY = 1.0 + 0.017 * breathWave;
      } else {
        final breathAmp = widget.expressive ? 3.8 : 2.5;
        floatY = -breathAmp * (breathWave * 2);
      }

      if (choreo == null) {
        final swayWave = 0.72 * math.sin(t * 1.08) + 0.28 * math.sin(t * 1.74 + 0.8);
        bodyTiltDeg = widget.expressive ? swayWave * 3.0 : swayWave * 1.1;
        final armBreath = math.sin(t * primaryFreq - 0.45);
        leftArmDeltaDeg = armBreath * (widget.expressive ? 5.5 : 2.5);
        rightArmDeltaDeg = -armBreath * (widget.expressive ? 5.5 : 2.5);

        if (widget.expressive && !widget.grounded) {
          final groovePhase = (t % 9.2) / 9.2;
          if (groovePhase > 0.72 && groovePhase < 0.88) {
            final k = (groovePhase - 0.72) / 0.16;
            final bounce = math.sin(k * math.pi * 2);
            floatY -= bounce.abs() * 5.5;
            leftFootLiftY = math.max(0, bounce) * -4.0;
            rightFootLiftY = math.max(0, -bounce) * -4.0;
            leftArmDeltaDeg += bounce * 10.0;
            rightArmDeltaDeg += bounce * 10.0;
          }
        }
      }
    }

    // Apply scene-synced choreography through smooth C1 damping so rapid
    // state switches never snap limbs, tilt, or squash in 1 frame.
    final choreoSmooth = 1 - math.pow(0.0004, dt).toDouble();
    final targetChoreoTilt = choreo?.bodyTiltDeg ?? 0.0;
    final targetChoreoSqX = choreo?.squashX ?? 1.0;
    final targetChoreoSqY = choreo?.squashY ?? 1.0;
    final targetChoreoHopY = choreo?.hopY ?? 0.0;
    final targetChoreoLArm = choreo?.leftArmDeg ?? 0.0;
    final targetChoreoRArm = choreo?.rightArmDeg ?? 0.0;
    final targetChoreoLFoot = choreo?.leftFootLift ?? 0.0;
    final targetChoreoRFoot = choreo?.rightFootLift ?? 0.0;

    _smoothChoreoTilt += (targetChoreoTilt - _smoothChoreoTilt) * choreoSmooth;
    if ((_smoothChoreoTilt - targetChoreoTilt).abs() < 0.015) {
      _smoothChoreoTilt = targetChoreoTilt;
    }
    _smoothChoreoSquashX += (targetChoreoSqX - _smoothChoreoSquashX) * choreoSmooth;
    if ((_smoothChoreoSquashX - targetChoreoSqX).abs() < 0.0015) {
      _smoothChoreoSquashX = targetChoreoSqX;
    }
    _smoothChoreoSquashY += (targetChoreoSqY - _smoothChoreoSquashY) * choreoSmooth;
    if ((_smoothChoreoSquashY - targetChoreoSqY).abs() < 0.0015) {
      _smoothChoreoSquashY = targetChoreoSqY;
    }
    _smoothChoreoHopY += (targetChoreoHopY - _smoothChoreoHopY) * choreoSmooth;
    if ((_smoothChoreoHopY - targetChoreoHopY).abs() < 0.03) {
      _smoothChoreoHopY = targetChoreoHopY;
    }
    _smoothChoreoLeftArm += (targetChoreoLArm - _smoothChoreoLeftArm) * choreoSmooth;
    if ((_smoothChoreoLeftArm - targetChoreoLArm).abs() < 0.03) {
      _smoothChoreoLeftArm = targetChoreoLArm;
    }
    _smoothChoreoRightArm += (targetChoreoRArm - _smoothChoreoRightArm) * choreoSmooth;
    if ((_smoothChoreoRightArm - targetChoreoRArm).abs() < 0.03) {
      _smoothChoreoRightArm = targetChoreoRArm;
    }
    _smoothChoreoLeftFoot += (targetChoreoLFoot - _smoothChoreoLeftFoot) * choreoSmooth;
    if ((_smoothChoreoLeftFoot - targetChoreoLFoot).abs() < 0.03) {
      _smoothChoreoLeftFoot = targetChoreoLFoot;
    }
    _smoothChoreoRightFoot += (targetChoreoRFoot - _smoothChoreoRightFoot) * choreoSmooth;
    if ((_smoothChoreoRightFoot - targetChoreoRFoot).abs() < 0.03) {
      _smoothChoreoRightFoot = targetChoreoRFoot;
    }

    if (choreo != null ||
        _smoothChoreoTilt.abs() > 0.01 ||
        _smoothChoreoLeftArm.abs() > 0.01 ||
        _smoothChoreoRightArm.abs() > 0.01) {
      bodyTiltDeg += _smoothChoreoTilt;
      idleScaleX *= _smoothChoreoSquashX;
      idleScaleY *= _smoothChoreoSquashY;
      leftArmDeltaDeg += _smoothChoreoLeftArm;
      rightArmDeltaDeg += _smoothChoreoRightArm;
      leftFootLiftY += _smoothChoreoLeftFoot;
      rightFootLiftY += _smoothChoreoRightFoot;
    }

    // Critically damped rapid-tap micro-perk spring (smoothly absorbs extra taps!).
    if (_rapidTapPerk.abs() > 0.001 || _rapidTapPerkVel.abs() > 0.001) {
      const kSpring = 180.0;
      const kDamp = 26.0;
      final acc = -kSpring * _rapidTapPerk - kDamp * _rapidTapPerkVel;
      _rapidTapPerkVel += acc * dt;
      _rapidTapPerk = (_rapidTapPerk + _rapidTapPerkVel * dt).clamp(-0.35, 1.0);
      if (_rapidTapPerk.abs() < 0.001 && _rapidTapPerkVel.abs() < 0.005) {
        _rapidTapPerk = 0;
        _rapidTapPerkVel = 0;
      }
    }

    // 2. Hop & squash-stretch (0.72s).
    double hopY = _smoothChoreoHopY - _rapidTapPerk * 5.0;
    double hopScaleX = idleScaleX * (1.0 - _rapidTapPerk * 0.025);
    double hopScaleY = idleScaleY * (1.0 + _rapidTapPerk * 0.032);
    leftArmDeltaDeg += _rapidTapPerk * 8.0;
    rightArmDeltaDeg -= _rapidTapPerk * 8.0;
    final hopStart = _hopStartSeconds;
    if (hopStart != null) {
      final p = (t - hopStart) / _hopDuration;
      if (p >= 1.0) {
        _hopStartSeconds = null;
      } else if (p >= 0.0) {
        if (!_hopLandedFired && p >= 0.70) {
          _hopLandedFired = true;
          widget.onLand?.call();
        }
        final hop = _sampleHop(p);
        hopY = hop.$1;
        hopScaleX = hop.$2;
        hopScaleY = hop.$3;
        final airborne = (-hopY / 20.0).clamp(0.0, 1.0);
        leftArmDeltaDeg += airborne * 22.0;
        rightArmDeltaDeg -= airborne * 22.0;
        leftFootLiftY -= airborne * 3.5;
        rightFootLiftY -= airborne * 3.5;
      }
    }

    // 3. Enthusiastic Wave gesture (1.05s).
    final waveStart = _waveStartSeconds;
    if (waveStart != null) {
      final p = (t - waveStart) / _waveDuration;
      if (p >= 1.0) {
        _waveStartSeconds = null;
      } else if (p >= 0.0) {
        final env = math.sin(p * math.pi);
        final wag = math.sin(p * math.pi * 5.0);
        rightArmDeltaDeg -= env * (34.0 + wag * 14.0);
        leftArmDeltaDeg += env * 8.0;
        bodyTiltDeg -= env * 6.5;
        hopY -= env * 6.0;
      }
    }

    // 4. Celebratory double-hop & arms-up burst (1.12s).
    bool celebrationSparkles = false;
    final celebrateStart = _celebrateStartSeconds;
    if (celebrateStart != null) {
      final p = (t - celebrateStart) / _celebrateDuration;
      if (p >= 1.0) {
        _celebrateStartSeconds = null;
      } else if (p >= 0.0) {
        if (!_celebrateLandedFired && p >= 0.48) {
          _celebrateLandedFired = true;
          widget.onLand?.call();
        }
        celebrationSparkles = true;
        final doubleHop = math.sin(p * math.pi * 2.0).abs();
        final env = math.sin(p * math.pi);
        hopY -= doubleHop * 22.0;
        hopScaleX *= 1.0 - doubleHop * 0.045;
        hopScaleY *= 1.0 + doubleHop * 0.055;
        bodyTiltDeg += math.sin(p * math.pi * 4.0) * 6.0 * env;
        leftArmDeltaDeg += env * 32.0;
        rightArmDeltaDeg -= env * 32.0;
        leftFootLiftY -= doubleHop * 4.5;
        rightFootLiftY -= doubleHop * 4.5;
      }
    }

    // 4b. External pull-down springboard crouch compression.
    final comp = (widget.compressionListenable?.value ?? 0.0).clamp(0.0, 1.0);
    if (comp > 0.001) {
      floatY *= 1.0 - comp;
      hopScaleX *= 1.0 + 0.14 * comp;
      hopScaleY *= 1.0 - 0.18 * comp;
      leftArmDeltaDeg -= 20.0 * comp;
      rightArmDeltaDeg += 20.0 * comp;
    }

    // 5. Organic natural eye blinks (29s non-mechanical cadence with double-blink) & solo wink.
    double leftEyeScaleY = 1;
    double rightEyeScaleY = 1;
    if (widget.animate) {
      leftEyeScaleY = _sampleNaturalBlink(t, isRight: false);
      rightEyeScaleY = _sampleNaturalBlink(t, isRight: true);
    }

    double sparkleProgress = -1;
    final winkStart = _winkStartSeconds;
    if (winkStart != null) {
      final elapsedWink = t - winkStart;
      final totalSparkle = celebrationSparkles ? _celebrateDuration : _sparkleDuration;
      if (elapsedWink >= math.max(_winkDuration, totalSparkle)) {
        _winkStartSeconds = null;
      } else {
        if (elapsedWink < _winkDuration) {
          rightEyeScaleY = _sampleForceWink(elapsedWink / _winkDuration);
        }
        if (elapsedWink < totalSparkle) {
          sparkleProgress = (elapsedWink / totalSparkle).clamp(0.0, 1.0);
        }
      }
    }

    if (comp > 0.001) {
      leftEyeScaleY *= 1.0 - 0.32 * comp;
      rightEyeScaleY *= 1.0 - 0.32 * comp;
    }

    // 5b. Smooth polite eye-close, full 3D body yaw, & emotional expression damping
    final targetClosed = widget.eyesClosed ? 1.0 : 0.0;
    final targetLook = widget.lookAwaySide.clamp(-1.0, 1.0);
    final closeSmooth = 1 - math.pow(0.0002, dt).toDouble();
    final exprSmooth = 1 - math.pow(0.0006, dt).toDouble();

    // Turning away the way a person does it: the body winds up a little the
    // other way, turns, overshoots slightly and settles (a damped spring,
    // ~0.5 s); the lids close once the turn is under way (a third of it),
    // over ~300 ms, and open a little faster (~220 ms). The ease on top is
    // applied where the frame is built (easeInOutCubic).
    if (targetLook != _lookTarget) {
      _lookVelocity -= 1.1 * (targetLook - _smoothLookAwaySide);
      _lookTarget = targetLook;
    }
    const stiffness = 81.0; // ω = 9 rad/s
    const damping = 2 * 0.72 * 9.0; // ζ = 0.72: ~4 % overshoot
    final accel = stiffness * (targetLook - _smoothLookAwaySide) - damping * _lookVelocity;
    _lookVelocity += accel * dt;
    _smoothLookAwaySide += _lookVelocity * dt;
    if ((_smoothLookAwaySide - targetLook).abs() < 0.0015 && _lookVelocity.abs() < 0.01) {
      _smoothLookAwaySide = targetLook;
      _lookVelocity = 0;
    }

    // Turns start from facing front, so progress is simply how far along.
    final turnDone = targetLook == 0 ? 1.0 : (_smoothLookAwaySide / targetLook).clamp(0.0, 1.0);
    final mayClose = targetClosed < _smoothEyesClosed || turnDone >= 0.33;
    if (mayClose) {
      final rate = targetClosed > _smoothEyesClosed ? 1 / 0.30 : 1 / 0.22;
      final step = rate * dt;
      final diff = targetClosed - _smoothEyesClosed;
      _smoothEyesClosed += diff.abs() <= step ? diff : step * diff.sign;
    }

    final (tSmile, tLid, tAsym, tBlush) = _targetsForExpression(
      _activeExpression,
      eyesClosed: widget.eyesClosed,
    );
    _smoothSmileCheek += (tSmile - _smoothSmileCheek) * exprSmooth;
    if ((_smoothSmileCheek - tSmile).abs() < 0.0015) _smoothSmileCheek = tSmile;
    _smoothUpperLid += (tLid - _smoothUpperLid) * exprSmooth;
    if ((_smoothUpperLid - tLid).abs() < 0.0015) _smoothUpperLid = tLid;
    _smoothCuriousAsym += (tAsym - _smoothCuriousAsym) * exprSmooth;
    if ((_smoothCuriousAsym - tAsym).abs() < 0.0015) _smoothCuriousAsym = tAsym;
    _smoothBlush += (tBlush - _smoothBlush) * exprSmooth;
    if ((_smoothBlush - tBlush).abs() < 0.0015) _smoothBlush = tBlush;

    final easedClose = Curves.easeInOutCubic.transform(_smoothEyesClosed.clamp(0.0, 1.0));
    // The spring is already eased at both ends; its wind-up and overshoot
    // are kept (a little past a full turn, never further).
    final easedLook = _smoothLookAwaySide.clamp(-1.08, 1.08);

    // Apply inquisitive asymmetric eye-perk ("So... shall we?") before closing
    if (_smoothCuriousAsym > 0.005) {
      leftEyeScaleY *= 1.0 - 0.06 * _smoothCuriousAsym;
      rightEyeScaleY *= 1.0 + 0.055 * _smoothCuriousAsym;
    }

    if (easedClose > 0.001) {
      // The lids close the eye (_paintClosingLids); the eye itself only
      // narrows a little, as a closing eye does, instead of squashing flat.
      leftEyeScaleY *= 1.0 - 0.08 * easedClose;
      rightEyeScaleY *= 1.0 - 0.08 * easedClose;
      if (easedLook.abs() < 0.05) {
        bodyTiltDeg -= 3.2 * easedClose;
        leftArmDeltaDeg -= 6.0 * easedClose;
        rightArmDeltaDeg += 6.0 * easedClose;
      }
    }
    if (easedLook.abs() > 0.001) {
      bodyTiltDeg += 6.8 * easedLook;
      if (easedLook > 0) {
        leftArmDeltaDeg += 48.0 * easedLook;
        rightArmDeltaDeg -= 40.0 * easedLook;
      } else {
        leftArmDeltaDeg += 40.0 * easedLook;
        rightArmDeltaDeg -= 48.0 * easedLook;
      }
    }

    // 6. Natural eye-lead vs torso/crown secondary follow-through damping.
    final bodySmoothing = 1 - math.pow(0.0018, dt).toDouble();
    final eyeSmoothing = 1 - math.pow(0.00004, dt).toDouble();
    final followSmoothing = 1 - math.pow(0.012, dt).toDouble();

    final explicitGaze = widget.gazeOffset ??
        (choreo != null ? Offset(choreo.gazeX, choreo.gazeY) : null);
    final desiredParallax =
        explicitGaze != null ? _clampedGaze(explicitGaze) : _targetParallax;

    // Eyes dart quickly first (eye-lead), torso follows smoothly behind.
    _eyeLeadParallax = Offset(
      _eyeLeadParallax.dx + (desiredParallax.dx - _eyeLeadParallax.dx) * eyeSmoothing,
      _eyeLeadParallax.dy + (desiredParallax.dy - _eyeLeadParallax.dy) * eyeSmoothing,
    );
    if ((_eyeLeadParallax - desiredParallax).distanceSquared < 0.00005) {
      _eyeLeadParallax = desiredParallax;
    }
    _currentParallax = Offset(
      _currentParallax.dx + (desiredParallax.dx - _currentParallax.dx) * bodySmoothing,
      _currentParallax.dy + (desiredParallax.dy - _currentParallax.dy) * bodySmoothing,
    );
    if ((_currentParallax - desiredParallax).distanceSquared < 0.00005) {
      _currentParallax = desiredParallax;
    }

    // Subtle body lean & hip weight-shift toward active gaze / choreography.
    final targetHipShift = (choreo?.hipShiftX ?? 0.0) + _currentParallax.dx * (widget.grounded ? 5.5 : 0.0);
    bodyTiltDeg += _currentParallax.dx * (widget.expressive ? 4.6 : 2.0);

    // Secondary overlapping follow-through: crown & arms lag slightly behind torso!
    _laggedBodyTilt += (bodyTiltDeg - _laggedBodyTilt) * followSmoothing;
    _laggedHipShift += (targetHipShift - _laggedHipShift) * followSmoothing;
    final tiltInertia = bodyTiltDeg - _laggedBodyTilt;
    final shiftInertia = targetHipShift - _laggedHipShift;
    leftArmDeltaDeg -= tiltInertia * 1.8;
    rightArmDeltaDeg -= tiltInertia * 1.8;
    final crownLagX = -shiftInertia * 0.65 - tiltInertia * 0.9;

    // 7. Eye lens gaze: centered by default, gently glancing around center
    //    when autonomous, or tracking explicit gazeOffset / pointer.
    double eyeOffsetX = 0;
    double eyeOffsetY = 0;
    if (explicitGaze != null || _targetParallax != Offset.zero) {
      eyeOffsetX = (_eyeLeadParallax.dx * 10.5).clamp(-10.5, 10.5);
      eyeOffsetY = (_eyeLeadParallax.dy * 3.5).clamp(-3.5, 3.5);
    } else if (widget.animate) {
      final saccadePhase = (t % 7.6) / 7.6;
      final saccade = _sampleBalancedSaccades(saccadePhase);
      eyeOffsetX = saccade.$1;
      eyeOffsetY = saccade.$2;
    }

    // Vertical-gaze eyelid follow-through (natural human ocular anatomy!)
    final gazeLidMul = eyeOffsetY > 0
        ? (1.0 - (eyeOffsetY / 3.5) * 0.085)
        : (1.0 + (-eyeOffsetY / 3.5) * 0.04);
    final finalLeftEyeY = (leftEyeScaleY * gazeLidMul).clamp(0.06, 1.08);
    final finalRightEyeY = (rightEyeScaleY * gazeLidMul).clamp(0.06, 1.08);

    // Combine side-wall look-away, story bodyYaw, and subtle parallax into true
    // 3D torso/body rotation!
    final choreoYaw = choreo?.bodyYaw ?? 0.0;
    // The look-away turn comes straight from its spring; only the story's
    // yaw and the touch parallax are smoothed on top of it.
    final lookWeight = 1.0 - easedLook.abs().clamp(0.0, 1.0);
    final desiredOtherYaw = choreoYaw * lookWeight + _currentParallax.dx * 0.14 * lookWeight;
    _smoothOtherYaw += (desiredOtherYaw - _smoothOtherYaw) * closeSmooth;
    if ((_smoothOtherYaw - desiredOtherYaw).abs() < 0.0015) {
      _smoothOtherYaw = desiredOtherYaw;
    }
    _smoothBodyYaw = (easedLook + _smoothOtherYaw).clamp(-1.08, 1.08);

    _frame.update(
      floatY: floatY,
      hopY: hopY,
      hipShiftX: _laggedHipShift * 0.35 + targetHipShift * 0.65,
      crownLagX: crownLagX,
      hopScaleX: hopScaleX,
      hopScaleY: hopScaleY,
      bodyTiltDeg: bodyTiltDeg,
      bodyYaw: _smoothBodyYaw,
      leftArmDeltaDeg: leftArmDeltaDeg,
      rightArmDeltaDeg: rightArmDeltaDeg,
      leftFootLiftY: leftFootLiftY,
      rightFootLiftY: rightFootLiftY,
      leftEyeScaleY: finalLeftEyeY,
      rightEyeScaleY: finalRightEyeY,
      eyeCloseProgress: easedClose,
      lookAwaySide: easedLook,
      smileCheek: _smoothSmileCheek,
      upperLidDroop: _smoothUpperLid,
      cheekBlush: _smoothBlush,
      eyeOffsetX: eyeOffsetX,
      eyeOffsetY: eyeOffsetY,
      parallaxX: _currentParallax.dx,
      parallaxY: _currentParallax.dy,
      sparkleProgress: sparkleProgress,
      celebrationSparkles: celebrationSparkles,
    );

    final liftNotifier = widget.onLiftChanged;
    if (liftNotifier != null) {
      final normalizedLift = (-(floatY + hopY) / 28.0).clamp(0.0, 1.0);
      if ((liftNotifier.value - normalizedLift).abs() > 0.002) {
        liftNotifier.value = normalizedLift;
      }
    }

    if (!_shouldTick && _ticker.isActive) {
      _ticker.stop();
    }
  }

  /// Evaluates the 6-keyframe vinyl hop curve (translateY, scaleX, scaleY).
  static (double, double, double) _sampleHop(double p) {
    const keys = [
      (0.00, 0.0, 1.000, 1.000),
      (0.16, 4.0, 1.045, 0.945),
      (0.44, -22.0, 0.960, 1.045),
      (0.72, 2.0, 1.022, 0.978),
      (0.88, -3.0, 0.994, 1.006),
      (1.00, 0.0, 1.000, 1.000),
    ];
    for (var i = 0; i < keys.length - 1; i++) {
      final a = keys[i];
      final b = keys[i + 1];
      if (p <= b.$1) {
        final local = ((p - a.$1) / (b.$1 - a.$1)).clamp(0.0, 1.0);
        final eased = Curves.easeInOutCubic.transform(local);
        return (
          a.$2 + (b.$2 - a.$2) * eased,
          a.$3 + (b.$3 - a.$3) * eased,
          a.$4 + (b.$4 - a.$4) * eased,
        );
      }
    }
    return (0.0, 1.0, 1.0);
  }

  /// Non-mechanical 29-second organic blink schedule with varied intervals,
  /// realistic faster-close / softer-open eyelid curves, and an occasional
  /// charming quick double-blink.
  static double _sampleNaturalBlink(double timeSeconds, {required bool isRight}) {
    final t = timeSeconds % 29.0;
    const blinkStarts = [2.85, 6.45, 11.15, 11.58, 16.75, 21.30, 26.05];
    var scale = 1.0;
    for (final start in blinkStarts) {
      const closeDur = 0.068;
      const openDur = 0.118;
      final local = t - start;
      if (local > 0 && local < closeDur + openDur) {
        final double s;
        if (local <= closeDur) {
          final k = Curves.easeInCubic.transform(local / closeDur);
          s = 1.0 + (0.07 - 1.0) * k;
        } else {
          final k = Curves.easeOutCubic.transform((local - closeDur) / openDur);
          s = 0.07 + (1.0 - 0.07) * k;
        }
        scale = math.min(scale, s);
      }
    }
    if (isRight) {
      // Occasional playful solo right-eye wink at ~19.1s in the 29s cycle.
      final local = t - 19.10;
      if (local > 0 && local < 0.28) {
        final double s;
        if (local < 0.09) {
          s = 1.0 + (0.08 - 1.0) * Curves.easeIn.transform(local / 0.09);
        } else if (local < 0.16) {
          s = 0.08;
        } else {
          s = 0.08 + (1.0 - 0.08) * Curves.easeOutBack.transform(((local - 0.16) / 0.12).clamp(0.0, 1.0));
        }
        scale = math.min(scale, s.clamp(0.07, 1.03));
      }
    }
    return scale;
  }

  static double _sampleForceWink(double p) {
    if (p < 0.35) {
      final k = Curves.easeOut.transform(p / 0.35);
      return 1.0 + (0.06 - 1.0) * k;
    }
    if (p <= 0.65) return 0.06;
    final k = Curves.easeOutBack.transform(((p - 0.65) / 0.35).clamp(0.0, 1.0));
    return (0.06 + (1.0 - 0.06) * k).clamp(0.06, 1.05);
  }

  /// Balanced autonomous curious glancing centered around straight-ahead `(0, 0)`.
  static (double, double) _sampleBalancedSaccades(double p) {
    const keys = [
      (0.00, 0.0, 0.0),
      (0.20, 0.0, 0.0),
      (0.28, -7.5, 0.8),
      (0.42, -7.5, 0.8),
      (0.50, 0.0, -1.2),
      (0.62, 0.0, -1.2),
      (0.70, 7.5, -0.5),
      (0.84, 7.5, -0.5),
      (0.92, 0.0, 0.0),
      (1.00, 0.0, 0.0),
    ];
    for (var i = 0; i < keys.length - 1; i++) {
      final a = keys[i];
      final b = keys[i + 1];
      if (p <= b.$1) {
        final local = ((p - a.$1) / (b.$1 - a.$1)).clamp(0.0, 1.0);
        final eased = Curves.easeInOut.transform(local);
        return (
          a.$2 + (b.$2 - a.$2) * eased,
          a.$3 + (b.$3 - a.$3) * eased,
        );
      }
    }
    return (0.0, 0.0);
  }

  @override
  Widget build(BuildContext context) {
    Widget mascot = RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _MeetifyyMascotPainter(
          frame: _frame,
          rimLight: widget.rimLight,
        ),
        isComplex: true,
        willChange: widget.animate || widget.interactive,
      ),
    );

    if (widget.interactive) {
      mascot = MouseRegion(
        onHover: (event) => _updatePointer(event.localPosition),
        onExit: (_) => _resetPointer(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _handleInteractiveTap,
          onPanUpdate: (details) => _updatePointer(details.localPosition),
          onPanEnd: (_) => _resetPointer(),
          onPanCancel: _resetPointer,
          child: mascot,
        ),
      );
    }

    final label = widget.semanticLabel;
    if (label == null) {
      return ExcludeSemantics(child: mascot);
    }
    return Semantics(
      label: label,
      image: true,
      button: widget.interactive,
      child: mascot,
    );
  }
}

/// Mutable per-frame animation values notified directly to [_MeetifyyMascotPainter]
/// without triggering widget rebuilds.
class _MascotFrameState extends ChangeNotifier {
  double floatY = 0;
  double hopY = 0;
  double hipShiftX = 0;
  double crownLagX = 0;
  double hopScaleX = 1;
  double hopScaleY = 1;
  double bodyTiltDeg = 0;
  double bodyYaw = 0;
  double leftArmDeltaDeg = 0;
  double rightArmDeltaDeg = 0;
  double leftFootLiftY = 0;
  double rightFootLiftY = 0;
  double leftEyeScaleY = 1;
  double rightEyeScaleY = 1;
  double eyeCloseProgress = 0;
  double lookAwaySide = 0;
  double smileCheek = 0;
  double upperLidDroop = 0;
  double cheekBlush = 0;
  double eyeOffsetX = 0;
  double eyeOffsetY = 0;
  double parallaxX = 0;
  double parallaxY = 0;
  double sparkleProgress = -1;
  bool celebrationSparkles = false;

  void update({
    required double floatY,
    required double hopY,
    required double hipShiftX,
    required double crownLagX,
    required double hopScaleX,
    required double hopScaleY,
    required double bodyTiltDeg,
    required double bodyYaw,
    required double leftArmDeltaDeg,
    required double rightArmDeltaDeg,
    required double leftFootLiftY,
    required double rightFootLiftY,
    required double leftEyeScaleY,
    required double rightEyeScaleY,
    required double eyeCloseProgress,
    required double lookAwaySide,
    required double smileCheek,
    required double upperLidDroop,
    required double cheekBlush,
    required double eyeOffsetX,
    required double eyeOffsetY,
    required double parallaxX,
    required double parallaxY,
    required double sparkleProgress,
    required bool celebrationSparkles,
  }) {
    if (this.floatY == floatY &&
        this.hopY == hopY &&
        this.hipShiftX == hipShiftX &&
        this.crownLagX == crownLagX &&
        this.hopScaleX == hopScaleX &&
        this.hopScaleY == hopScaleY &&
        this.bodyTiltDeg == bodyTiltDeg &&
        this.bodyYaw == bodyYaw &&
        this.leftArmDeltaDeg == leftArmDeltaDeg &&
        this.rightArmDeltaDeg == rightArmDeltaDeg &&
        this.leftFootLiftY == leftFootLiftY &&
        this.rightFootLiftY == rightFootLiftY &&
        this.leftEyeScaleY == leftEyeScaleY &&
        this.rightEyeScaleY == rightEyeScaleY &&
        this.eyeCloseProgress == eyeCloseProgress &&
        this.lookAwaySide == lookAwaySide &&
        this.smileCheek == smileCheek &&
        this.upperLidDroop == upperLidDroop &&
        this.cheekBlush == cheekBlush &&
        this.eyeOffsetX == eyeOffsetX &&
        this.eyeOffsetY == eyeOffsetY &&
        this.parallaxX == parallaxX &&
        this.parallaxY == parallaxY &&
        this.sparkleProgress == sparkleProgress &&
        this.celebrationSparkles == celebrationSparkles) {
      return;
    }
    this.floatY = floatY;
    this.hopY = hopY;
    this.hipShiftX = hipShiftX;
    this.crownLagX = crownLagX;
    this.hopScaleX = hopScaleX;
    this.hopScaleY = hopScaleY;
    this.bodyTiltDeg = bodyTiltDeg;
    this.bodyYaw = bodyYaw;
    this.leftArmDeltaDeg = leftArmDeltaDeg;
    this.rightArmDeltaDeg = rightArmDeltaDeg;
    this.leftFootLiftY = leftFootLiftY;
    this.rightFootLiftY = rightFootLiftY;
    this.leftEyeScaleY = leftEyeScaleY;
    this.rightEyeScaleY = rightEyeScaleY;
    this.eyeCloseProgress = eyeCloseProgress;
    this.lookAwaySide = lookAwaySide;
    this.smileCheek = smileCheek;
    this.upperLidDroop = upperLidDroop;
    this.cheekBlush = cheekBlush;
    this.eyeOffsetX = eyeOffsetX;
    this.eyeOffsetY = eyeOffsetY;
    this.parallaxX = parallaxX;
    this.parallaxY = parallaxY;
    this.sparkleProgress = sparkleProgress;
    this.celebrationSparkles = celebrationSparkles;
    notifyListeners();
  }
}

/// Pre-allocated geometry, gradients, and paints for the 3D vinyl mascot.
///
/// Everything is defined in the original 600x600 design coordinate system and
/// mapped tightly into a 410x410 cropped square (origin at 95, 99) so the
/// mascot fills its widget bounds with zero background or wasted margin.
class _MascotAssets {
  _MascotAssets._();

  static const double cropOriginX = 95;
  static const double cropOriginY = 99;
  static const double cropSize = 410;

  // --- Feet ---
  static final RRect leftFootRRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(206, 432, 76, 50),
    const Radius.circular(23),
  );
  static final RRect rightFootRRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(318, 432, 76, 50),
    const Radius.circular(23),
  );

  static final Paint leftFootBasePaint = _linearPaint(
    leftFootRRect.outerRect,
    Alignment.topCenter,
    Alignment.bottomCenter,
    const [
      Color(0xFF420F75),
      Color(0xFF561691),
      Color(0xFF491180),
      Color(0xFF350A61),
    ],
    const [0.0, 0.48, 0.82, 1.0],
  );
  static final Paint leftFootSheenPaint = _radialPaint(
    leftFootRRect.outerRect,
    const Alignment(0.0, 0.24),
    0.54,
    const [
      Color(0x478638D4),
      Color(0x1A6B23B3),
      Color(0x00561691),
    ],
    const [0.0, 0.60, 1.0],
  );
  static final Paint leftFootAoPaint = _linearPaint(
    leftFootRRect.outerRect,
    const Alignment(0.0, -0.70),
    const Alignment(0.0, 0.36),
    const [
      Color(0x8F26054A),
      Color(0x3D370B66),
      Color(0x00561691),
    ],
    const [0.0, 0.48, 1.0],
  );

  static final Paint rightFootBasePaint = _linearPaint(
    rightFootRRect.outerRect,
    Alignment.topCenter,
    Alignment.bottomCenter,
    const [
      Color(0xFF420F75),
      Color(0xFF561691),
      Color(0xFF491180),
      Color(0xFF350A61),
    ],
    const [0.0, 0.48, 0.82, 1.0],
  );
  static final Paint rightFootSheenPaint = _radialPaint(
    rightFootRRect.outerRect,
    const Alignment(0.0, 0.24),
    0.54,
    const [
      Color(0x478638D4),
      Color(0x1A6B23B3),
      Color(0x00561691),
    ],
    const [0.0, 0.60, 1.0],
  );
  static final Paint rightFootAoPaint = _linearPaint(
    rightFootRRect.outerRect,
    const Alignment(0.0, -0.70),
    const Alignment(0.0, 0.36),
    const [
      Color(0x8F26054A),
      Color(0x3D370B66),
      Color(0x00561691),
    ],
    const [0.0, 0.48, 1.0],
  );

  // --- Arms ---
  static final RRect leftArmRRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(122, 323, 70, 46),
    const Radius.circular(23),
  );
  static final RRect rightArmRRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(408, 323, 70, 46),
    const Radius.circular(23),
  );

  static final Paint leftArmBasePaint = _linearPaint(
    leftArmRRect.outerRect,
    const Alignment(-0.30, -1.0),
    const Alignment(0.30, 1.0),
    const [Color(0xFFBD2DCC), Color(0xFF8C1FB5), Color(0xFF591491)],
    const [0.0, 0.50, 1.0],
  );
  static final Paint leftArmSheenPaint = _radialPaint(
    leftArmRRect.outerRect,
    const Alignment(-0.08, -0.56),
    0.58,
    const [Color(0x61F272ED), Color(0x1FCF3EDE), Color(0x008C1FB5)],
    const [0.0, 0.55, 1.0],
  );
  static final Paint leftArmAoPaint = _linearPaint(
    leftArmRRect.outerRect,
    Alignment.centerRight,
    const Alignment(-0.16, 0.0),
    const [Color(0x75390A69), Color(0x2E4D1187), Color(0x00591491)],
    const [0.0, 0.45, 1.0],
  );

  static final Paint rightArmBasePaint = _linearPaint(
    rightArmRRect.outerRect,
    const Alignment(0.30, -1.0),
    const Alignment(-0.30, 1.0),
    const [Color(0xFFBD2DCC), Color(0xFF8C1FB5), Color(0xFF591491)],
    const [0.0, 0.50, 1.0],
  );
  static final Paint rightArmSheenPaint = _radialPaint(
    rightArmRRect.outerRect,
    const Alignment(-0.08, -0.56),
    0.58,
    const [Color(0x61F272ED), Color(0x1FCF3EDE), Color(0x008C1FB5)],
    const [0.0, 0.55, 1.0],
  );
  static final Paint rightArmAoPaint = _linearPaint(
    rightArmRRect.outerRect,
    Alignment.centerLeft,
    const Alignment(0.16, 0.0),
    const [Color(0x75390A69), Color(0x2E4D1187), Color(0x00591491)],
    const [0.0, 0.45, 1.0],
  );

  // --- Crown Blocks ---
  static final RRect crown1Depth = RRect.fromRectAndRadius(
    const Rect.fromLTWH(248, 128, 58, 72),
    const Radius.circular(10),
  );
  static final RRect crown1Front = RRect.fromRectAndRadius(
    const Rect.fromLTWH(244, 128, 58, 72),
    const Radius.circular(10),
  );
  static final Path crown1Bevel = Path()
    ..moveTo(248, 132)
    ..quadraticBezierTo(273, 127, 298, 132)
    ..lineTo(293, 141)
    ..quadraticBezierTo(273, 137, 253, 141)
    ..close();
  static final Path crown1Rim = Path()
    ..moveTo(251, 132)
    ..quadraticBezierTo(273, 128, 295, 132);

  static final RRect crown4Depth = RRect.fromRectAndRadius(
    const Rect.fromLTWH(348, 150, 42, 50),
    const Radius.circular(9),
  );
  static final RRect crown4Front = RRect.fromRectAndRadius(
    const Rect.fromLTWH(345, 150, 40, 50),
    const Radius.circular(9),
  );
  static final Path crown4Bevel = Path()
    ..moveTo(348, 153)
    ..quadraticBezierTo(365, 150, 382, 153)
    ..lineTo(379, 160)
    ..quadraticBezierTo(365, 158, 351, 160)
    ..close();

  static final RRect crown2Depth = RRect.fromRectAndRadius(
    const Rect.fromLTWH(204, 148, 84, 52),
    const Radius.circular(10),
  );
  static final RRect crown2Front = RRect.fromRectAndRadius(
    const Rect.fromLTWH(204, 148, 82, 52),
    const Radius.circular(10),
  );
  static final Path crown2Bevel = Path()
    ..moveTo(208, 152)
    ..quadraticBezierTo(245, 147, 282, 152)
    ..lineTo(277, 161)
    ..quadraticBezierTo(245, 157, 213, 161)
    ..close();
  static final Path crown2Rim = Path()
    ..moveTo(211, 152)
    ..quadraticBezierTo(245, 148, 279, 152);

  static final RRect crown3ContactShadow = RRect.fromRectAndRadius(
    const Rect.fromLTWH(275, 144, 10, 54),
    const Radius.circular(4),
  );
  static final Path crown3Depth = Path()
    ..moveTo(282, 140)
    ..cubicTo(282, 133, 288, 128, 295, 128)
    ..lineTo(335, 128)
    ..cubicTo(342, 128, 348, 133, 348, 140)
    ..lineTo(348, 150)
    ..lineTo(355, 150)
    ..cubicTo(362, 150, 367, 155, 367, 162)
    ..lineTo(367, 198)
    ..lineTo(282, 198)
    ..close();
  static final Path crown3Front = Path()
    ..moveTo(278, 140)
    ..cubicTo(278, 133, 284, 128, 291, 128)
    ..lineTo(330, 128)
    ..cubicTo(337, 128, 343, 133, 343, 140)
    ..lineTo(343, 150)
    ..lineTo(350, 150)
    ..cubicTo(357, 150, 362, 155, 362, 162)
    ..lineTo(362, 198)
    ..lineTo(278, 198)
    ..close();
  static final Path crown3UpperBevel = Path()
    ..moveTo(282, 132)
    ..quadraticBezierTo(310, 128, 339, 132)
    ..lineTo(334, 140)
    ..quadraticBezierTo(310, 137, 286, 140)
    ..close();
  static final Path crown3ShoulderBevel = Path()
    ..moveTo(343, 152)
    ..quadraticBezierTo(352, 150, 360, 153)
    ..lineTo(357, 159)
    ..quadraticBezierTo(350, 157, 343, 158)
    ..close();
  static final Path crown3Rim = Path()
    ..moveTo(285, 132)
    ..quadraticBezierTo(310, 129, 336, 132);

  static const Rect _crownBounds = Rect.fromLTWH(204, 126, 186, 74);
  static final Paint crownFrontPaint = _linearPaint(
    _crownBounds,
    const Alignment(-0.4, -1.0),
    const Alignment(0.4, 1.0),
    const [Color(0xFFF754E5), Color(0xFFE32CCF), Color(0xFFC91CB7)],
    const [0.0, 0.55, 1.0],
  );
  static final Paint crownBackPaint = _linearPaint(
    _crownBounds,
    const Alignment(-0.4, -1.0),
    const Alignment(0.4, 1.0),
    const [Color(0xFFED3ED9), Color(0xFFCF1FBF), Color(0xFFB315A5)],
    const [0.0, 0.60, 1.0],
  );
  static final Paint crownTopFacetPaint = _linearPaint(
    _crownBounds,
    const Alignment(-0.6, -1.0),
    const Alignment(0.6, 1.0),
    const [Color(0xFFFFA8F8), Color(0xFFFA6EEB), Color(0xFFED3ED9)],
    const [0.0, 0.55, 1.0],
  );
  static final Paint crownSideDepthPaint = _linearPaint(
    _crownBounds,
    Alignment.topLeft,
    Alignment.bottomRight,
    const [Color(0xFFC419B2), Color(0xFF960E88)],
    const [0.0, 1.0],
  );
  static final Paint crownContactShadowPaint = Paint()
    ..color = const Color(0x478A0C7C)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
  static final Paint crownRimLight1Paint = Paint()
    ..color = const Color(0xBFFFD1FC)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.8
    ..strokeCap = StrokeCap.round;
  static final Paint crownRimLight2Paint = Paint()
    ..color = const Color(0xD1FFD6FC)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.8
    ..strokeCap = StrokeCap.round;
  static final Paint crownRimLight3Paint = Paint()
    ..color = const Color(0xE0FFDBFE)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0
    ..strokeCap = StrokeCap.round;

  // --- Torso ---
  static final RRect torsoRRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(165, 188, 270, 266),
    const Radius.circular(64),
  );
  static final Paint torsoBasePaint = _linearPaint(
    torsoRRect.outerRect,
    Alignment.topCenter,
    Alignment.bottomCenter,
    const [
      Color(0xFFF54AE0),
      Color(0xFFEC33D6),
      Color(0xFF841EB0),
      Color(0xFF52158C),
    ],
    const [0.0, 0.28, 0.68, 1.0],
  );
  static final Paint torsoTopLightPaint = _radialPaint(
    torsoRRect.outerRect,
    const Alignment(0.0, -0.82),
    0.66,
    const [
      Color(0x85FFA3F6),
      Color(0x33F25CE2),
      Color(0x0AEC33D6),
      Color(0x00841EB0),
    ],
    const [0.0, 0.44, 0.78, 1.0],
  );
  static final Paint torsoBottomBouncePaint = _linearPaint(
    torsoRRect.outerRect,
    const Alignment(0.0, 0.60),
    Alignment.bottomCenter,
    const [
      Color(0x007A2EC4),
      Color(0x3D7A2EC4),
      Color(0x246B23B3),
    ],
    const [0.0, 0.72, 1.0],
  );
  static final Paint torsoEdgeRimPaint = _radialPaint(
    torsoRRect.outerRect,
    const Alignment(0.0, -0.04),
    0.60,
    const [
      Color(0x00390B6B),
      Color(0x38390B6B),
    ],
    const [0.72, 1.0],
  );
  static final Paint torsoFresnelPaint = _radialPaint(
    torsoRRect.outerRect,
    const Alignment(0.0, -0.08),
    0.58,
    const [
      Color(0x00FFB8F9),
      Color(0x57FF9CF6),
      Color(0x8CFFE0FD),
    ],
    const [0.76, 0.93, 1.0],
  );
  static final Path crownHeadAoPath = Path()
    ..moveTo(204, 191)
    ..quadraticBezierTo(296, 186, 384, 190);
  static final Paint crownHeadAoPaint = Paint()
    ..color = const Color(0x478C0C7D)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 9
    ..strokeCap = StrokeCap.round
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

  // --- Eyes (centered resting pupils inside equal-sized recessed sockets) ---
  static final RRect leftEyeSocket = RRect.fromRectAndRadius(
    const Rect.fromLTWH(221, 256, 62, 72),
    const Radius.circular(21),
  );
  static final RRect rightEyeSocket = RRect.fromRectAndRadius(
    const Rect.fromLTWH(317, 256, 62, 72),
    const Radius.circular(21),
  );
  static final RRect leftEyeLens = RRect.fromRectAndRadius(
    const Rect.fromLTWH(233, 256, 38, 73),
    const Radius.circular(18),
  );
  static final RRect rightEyeLens = RRect.fromRectAndRadius(
    const Rect.fromLTWH(329, 256, 38, 73),
    const Radius.circular(18),
  );

  static final Paint leftEyeSocketPaint = _linearPaint(
    leftEyeSocket.outerRect,
    const Alignment(-0.30, -1.0),
    const Alignment(0.40, 1.0),
    const [Color(0xFF940E5A), Color(0xFFB51670), Color(0xFFCF1D82)],
    const [0.0, 0.48, 1.0],
  );
  static final Paint rightEyeSocketPaint = _linearPaint(
    rightEyeSocket.outerRect,
    const Alignment(-0.30, -1.0),
    const Alignment(0.40, 1.0),
    const [Color(0xFF940E5A), Color(0xFFB51670), Color(0xFFCF1D82)],
    const [0.0, 0.48, 1.0],
  );
  static final Paint eyeSocketStrokePaint = Paint()
    ..color = const Color(0x85690840)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6;
  static final Paint eyeSocketTopShadowPaint = Paint()
    ..color = const Color(0x57590636)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

  static final Paint leftCyanLensPaint = _linearPaint(
    leftEyeLens.outerRect,
    const Alignment(-0.60, -1.0),
    const Alignment(0.60, 1.0),
    const [Color(0xFFE3FBFF), Color(0xFFB5F0FF), Color(0xFF88DEF2)],
    const [0.0, 0.48, 1.0],
  );
  static final Paint rightCyanLensPaint = _linearPaint(
    rightEyeLens.outerRect,
    const Alignment(-0.60, -1.0),
    const Alignment(0.60, 1.0),
    const [Color(0xFFE3FBFF), Color(0xFFB5F0FF), Color(0xFF88DEF2)],
    const [0.0, 0.48, 1.0],
  );
  static final Paint eyeHighlightPrimaryPaint = Paint()
    ..color = const Color(0xE0FFFFFF);
  static final Paint eyeHighlightSecondaryPaint = Paint()
    ..color = const Color(0xB8FFFFFF);
  static final Paint eyeLensShadowPaint = Paint()
    ..color = const Color(0x40540433)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);

  // --- Interactive Sparkles ---
  static final Path sparklePath = Path()
    ..moveTo(0, -10)
    ..quadraticBezierTo(1.8, -1.8, 10, 0)
    ..quadraticBezierTo(1.8, 1.8, 0, 10)
    ..quadraticBezierTo(-1.8, 1.8, -10, 0)
    ..quadraticBezierTo(-1.8, -1.8, 0, -10)
    ..close();

  // --- 3D Sculpted Pastel-Cyan Mustache ---
  static final Path mustacheExtrudePath = Path()
    ..moveTo(197, 331)
    ..cubicTo(197, 327, 203, 325, 212, 327)
    ..cubicTo(218, 328, 221, 333, 227, 333)
    ..lineTo(285, 333)
    ..cubicTo(291, 333, 294, 329, 300, 329)
    ..cubicTo(306, 329, 309, 333, 315, 333)
    ..lineTo(373, 333)
    ..cubicTo(379, 333, 382, 328, 388, 327)
    ..cubicTo(397, 325, 403, 327, 403, 331)
    ..cubicTo(403, 337, 397, 344, 389, 348)
    ..cubicTo(384, 350, 383, 356, 382, 366)
    ..cubicTo(381, 375, 376, 380, 367, 380)
    ..lineTo(322, 380)
    ..cubicTo(314, 380, 310, 375, 305, 369)
    ..cubicTo(302, 365, 298, 365, 295, 369)
    ..cubicTo(290, 375, 286, 380, 278, 380)
    ..lineTo(233, 380)
    ..cubicTo(224, 380, 219, 375, 218, 366)
    ..cubicTo(217, 356, 216, 350, 211, 348)
    ..cubicTo(203, 344, 197, 337, 197, 331)
    ..close();

  static final Path mustacheBodyPath = Path()
    ..moveTo(197, 328)
    ..cubicTo(197, 324, 203, 322, 212, 324)
    ..cubicTo(218, 325, 221, 330, 227, 330)
    ..lineTo(285, 330)
    ..cubicTo(291, 330, 294, 326, 300, 326)
    ..cubicTo(306, 326, 309, 330, 315, 330)
    ..lineTo(373, 330)
    ..cubicTo(379, 330, 382, 325, 388, 324)
    ..cubicTo(397, 322, 403, 324, 403, 328)
    ..cubicTo(403, 333, 397, 339, 389, 342)
    ..cubicTo(384, 344, 383, 350, 382, 360)
    ..cubicTo(381, 369, 376, 374, 367, 374)
    ..lineTo(322, 374)
    ..cubicTo(314, 374, 310, 369, 305, 363)
    ..cubicTo(302, 359, 298, 359, 295, 363)
    ..cubicTo(290, 369, 286, 374, 278, 374)
    ..lineTo(233, 374)
    ..cubicTo(224, 374, 219, 369, 218, 360)
    ..cubicTo(217, 350, 216, 344, 211, 342)
    ..cubicTo(203, 339, 197, 333, 197, 328)
    ..close();

  static final Path mustacheRimPath = Path()
    ..moveTo(203, 327)
    ..cubicTo(209, 326, 217, 329, 226, 332)
    ..lineTo(285, 332)
    ..cubicTo(291, 332, 295, 328, 300, 328)
    ..cubicTo(305, 328, 309, 332, 315, 332)
    ..lineTo(374, 332)
    ..cubicTo(383, 329, 391, 326, 397, 327);

  static const Rect _mustacheBounds = Rect.fromLTWH(197, 322, 206, 58);
  static final Paint mustacheShadowPaint = Paint()
    ..color = const Color(0x5C2E0757)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.5);
  static final Paint mustacheExtrudePaint = _linearPaint(
    _mustacheBounds,
    Alignment.topCenter,
    Alignment.bottomCenter,
    const [Color(0xFF7CD1E6), Color(0xFF6CC2D9), Color(0xFF55ADC4)],
    const [0.0, 0.60, 1.0],
  );
  static final Paint mustacheBodyPaint = _linearPaint(
    _mustacheBounds,
    Alignment.topCenter,
    Alignment.bottomCenter,
    const [
      Color(0xFFE6FCFF),
      Color(0xFFBDF3FF),
      Color(0xFF99E3F5),
      Color(0xFF85D7EB),
    ],
    const [0.0, 0.30, 0.78, 1.0],
  );
  static final Paint mustacheRimPaint = Paint()
    ..color = const Color(0xEBFFFFFF)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.5
    ..strokeCap = StrokeCap.round;

  static Paint _linearPaint(
    Rect bounds,
    Alignment begin,
    Alignment end,
    List<Color> colors,
    List<double> stops,
  ) {
    return Paint()
      ..shader = LinearGradient(
        begin: begin,
        end: end,
        colors: colors,
        stops: stops,
      ).createShader(bounds);
  }

  static Paint _radialPaint(
    Rect bounds,
    Alignment center,
    double radius,
    List<Color> colors,
    List<double> stops,
  ) {
    return Paint()
      ..shader = RadialGradient(
        center: center,
        radius: radius,
        colors: colors,
        stops: stops,
      ).createShader(bounds);
  }
}

class _MeetifyyMascotPainter extends CustomPainter {
  _MeetifyyMascotPainter({
    required this.frame,
    required this.rimLight,
  }) : super(repaint: frame);

  final _MascotFrameState frame;
  final bool rimLight;

  static const double _degToRad = math.pi / 180.0;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / _MascotAssets.cropSize;
    final dx = (size.width - _MascotAssets.cropSize * scale) / 2;
    final dy = (size.height - _MascotAssets.cropSize * scale) / 2;

    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale)
      ..translate(-_MascotAssets.cropOriginX, -_MascotAssets.cropOriginY);

    // Float & hop vertical translation (feet stay planted on ground without sliding
    // sideways when hips shift or torso leans!).
    canvas
      ..save()
      ..translate(0, frame.floatY + frame.hopY);

    _paintFeet(canvas);

    // Upper body (hips, torso, arms, crown, face) pivots naturally around the
    // hip joint (300, 444) with horizontal weight-shift and squash-stretch.
    canvas
      ..save()
      ..translate(300 + frame.hipShiftX, 444)
      ..rotate(frame.bodyTiltDeg * _degToRad)
      ..scale(frame.hopScaleX, frame.hopScaleY)
      ..translate(-300, -444);

    // Depth-sorted 3D arms: when torso rotates in 3D (|bodyYaw| > 0.24),
    // the far arm stays behind the torso while the near arm wraps IN FRONT of
    // the rotating torso with a soft contact shadow!
    final yaw = frame.bodyYaw;
    final leftArmInFront = yaw > 0.24;
    final rightArmInFront = yaw < -0.24;

    if (!leftArmInFront) _paintLeftArm(canvas, yaw, inFront: false);
    if (!rightArmInFront) _paintRightArm(canvas, yaw, inFront: false);
    _paintCrown(canvas);
    _paintTorso(canvas);
    _paintCheekBlush(canvas);
    _paintEyes(canvas);
    _paintMustache(canvas);
    if (leftArmInFront) _paintLeftArm(canvas, yaw, inFront: true);
    if (rightArmInFront) _paintRightArm(canvas, yaw, inFront: true);
    _paintSparkles(canvas);

    canvas
      ..restore() // upper body hip pivot
      ..restore() // float & hop
      ..restore(); // crop & scale
  }

  void _paintFeet(Canvas canvas) {
    final yaw = frame.bodyYaw;
    // Full-body stance rotation: near foot pivots forward, far foot tucks back!
    final leftDx = yaw * 15.0;
    final leftDy = yaw * 3.2;
    final rightDx = yaw * 11.0;
    final rightDy = -yaw * 3.8;

    void drawFoot({
      required RRect rrect,
      required Paint base,
      required Paint sheen,
      required Paint ao,
      required double dx,
      required double dy,
      required double backShade,
    }) {
      canvas
        ..save()
        ..translate(dx, dy)
        ..drawRRect(rrect, base)
        ..drawRRect(rrect, sheen)
        ..drawRRect(rrect, ao);
      if (backShade > 0.01) {
        canvas.drawRRect(
          rrect,
          Paint()..color = const Color(0xFF1F043B).withValues(alpha: backShade),
        );
      }
      canvas.restore();
    }

    if (yaw >= 0) {
      // Turning right: far right foot draws behind, near left foot draws in front.
      drawFoot(
        rrect: _MascotAssets.rightFootRRect,
        base: _MascotAssets.rightFootBasePaint,
        sheen: _MascotAssets.rightFootSheenPaint,
        ao: _MascotAssets.rightFootAoPaint,
        dx: rightDx,
        dy: frame.rightFootLiftY + rightDy,
        backShade: yaw * 0.20,
      );
      drawFoot(
        rrect: _MascotAssets.leftFootRRect,
        base: _MascotAssets.leftFootBasePaint,
        sheen: _MascotAssets.leftFootSheenPaint,
        ao: _MascotAssets.leftFootAoPaint,
        dx: leftDx,
        dy: frame.leftFootLiftY + leftDy,
        backShade: 0,
      );
    } else {
      drawFoot(
        rrect: _MascotAssets.leftFootRRect,
        base: _MascotAssets.leftFootBasePaint,
        sheen: _MascotAssets.leftFootSheenPaint,
        ao: _MascotAssets.leftFootAoPaint,
        dx: leftDx,
        dy: frame.leftFootLiftY + leftDy,
        backShade: (-yaw) * 0.20,
      );
      drawFoot(
        rrect: _MascotAssets.rightFootRRect,
        base: _MascotAssets.rightFootBasePaint,
        sheen: _MascotAssets.rightFootSheenPaint,
        ao: _MascotAssets.rightFootAoPaint,
        dx: rightDx,
        dy: frame.rightFootLiftY + rightDy,
        backShade: 0,
      );
    }
  }

  void _paintLeftArm(Canvas canvas, double yaw, {required bool inFront}) {
    // When turning right (yaw > 0), left shoulder rotates forward across the
    // curved torso silhouette; when turning left (yaw < 0), it tucks behind!
    final shiftX = yaw >= 0 ? yaw * 34.0 : yaw * 14.0;
    final shiftY = yaw >= 0 ? -yaw * 5.0 : yaw * 2.0;
    final scaleX = yaw >= 0 ? 1.0 - yaw * 0.14 : 1.0 + yaw * 0.24;

    canvas
      ..save()
      ..translate(176 + shiftX, 346 + shiftY)
      ..rotate((-8 + frame.leftArmDeltaDeg) * _degToRad)
      ..scale(scaleX, 1.0)
      ..translate(-176, -346);
    if (inFront) {
      final shadowAlpha = ((yaw - 0.24) / 0.50).clamp(0.0, 1.0) * 0.28;
      canvas
        ..save()
        ..translate(5, 8)
        ..drawRRect(
          _MascotAssets.leftArmRRect,
          Paint()
            ..color = const Color(0xFF32055E).withValues(alpha: shadowAlpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        )
        ..restore();
    }
    canvas
      ..drawRRect(_MascotAssets.leftArmRRect, _MascotAssets.leftArmBasePaint)
      ..drawRRect(_MascotAssets.leftArmRRect, _MascotAssets.leftArmSheenPaint)
      ..drawRRect(_MascotAssets.leftArmRRect, _MascotAssets.leftArmAoPaint)
      ..restore();
  }

  void _paintRightArm(Canvas canvas, double yaw, {required bool inFront}) {
    final shiftX = yaw <= 0 ? yaw * 34.0 : -yaw * 16.0;
    final shiftY = yaw <= 0 ? yaw * 5.0 : -yaw * 2.0;
    final scaleX = yaw <= 0 ? 1.0 + yaw * 0.14 : 1.0 - yaw * 0.24;

    canvas
      ..save()
      ..translate(424 + shiftX, 346 + shiftY)
      ..rotate((8 + frame.rightArmDeltaDeg) * _degToRad)
      ..scale(scaleX, 1.0)
      ..translate(-424, -346);
    if (inFront) {
      final shadowAlpha = ((-yaw - 0.24) / 0.50).clamp(0.0, 1.0) * 0.28;
      canvas
        ..save()
        ..translate(-5, 8)
        ..drawRRect(
          _MascotAssets.rightArmRRect,
          Paint()
            ..color = const Color(0xFF32055E).withValues(alpha: shadowAlpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        )
        ..restore();
    }
    canvas
      ..drawRRect(_MascotAssets.rightArmRRect, _MascotAssets.rightArmBasePaint)
      ..drawRRect(_MascotAssets.rightArmRRect, _MascotAssets.rightArmSheenPaint)
      ..drawRRect(_MascotAssets.rightArmRRect, _MascotAssets.rightArmAoPaint)
      ..restore();
  }

  void _paintCrown(Canvas canvas) {
    final yaw = frame.bodyYaw;
    final crownScaleX = 1.0 - yaw.abs() * 0.095;
    canvas
      ..save()
      ..translate(
        frame.parallaxX * 2.8 + frame.crownLagX + yaw * 11.5,
        frame.parallaxY * 2.0,
      )
      ..translate(300, 175)
      ..scale(crownScaleX, 1.0)
      ..translate(-300, -175);

    // 1. Back-Center upright block (-6 deg around 274, 164) — deeper Z parallax
    canvas
      ..save()
      ..translate(274 - yaw * 5.0, 164)
      ..rotate((-6 + yaw * 3.5) * _degToRad)
      ..translate(-274, -164)
      ..drawRRect(_MascotAssets.crown1Depth, _MascotAssets.crownSideDepthPaint)
      ..drawRRect(_MascotAssets.crown1Front, _MascotAssets.crownFrontPaint)
      ..drawPath(_MascotAssets.crown1Bevel, _MascotAssets.crownTopFacetPaint)
      ..drawPath(_MascotAssets.crown1Rim, _MascotAssets.crownRimLight1Paint)
      ..restore();

    // 4. Far-Right small angled block (+13 deg around 367, 176)
    canvas
      ..save()
      ..translate(367 - yaw * 3.0, 176)
      ..rotate((13 + yaw * 2.5) * _degToRad)
      ..translate(-367, -176)
      ..drawRRect(_MascotAssets.crown4Depth, _MascotAssets.crownSideDepthPaint)
      ..drawRRect(_MascotAssets.crown4Front, _MascotAssets.crownBackPaint)
      ..drawPath(_MascotAssets.crown4Bevel, _MascotAssets.crownTopFacetPaint)
      ..restore();

    // 2. Front-Left horizontal block (-5 deg around 245, 174) — forward Z parallax
    canvas
      ..save()
      ..translate(245 + yaw * 5.0, 174)
      ..rotate((-5 + yaw * 3.0) * _degToRad)
      ..translate(-245, -174)
      ..drawRRect(_MascotAssets.crown2Depth, _MascotAssets.crownSideDepthPaint)
      ..drawRRect(_MascotAssets.crown2Front, _MascotAssets.crownFrontPaint)
      ..drawPath(_MascotAssets.crown2Bevel, _MascotAssets.crownTopFacetPaint)
      ..drawPath(_MascotAssets.crown2Rim, _MascotAssets.crownRimLight2Paint)
      ..restore();

    // 3. Center-Right hero stepped block (+5 deg around 322, 166)
    canvas
      ..save()
      ..translate(322 + yaw * 6.5, 166)
      ..rotate((5 + yaw * 3.0) * _degToRad)
      ..translate(-322, -166)
      ..drawRRect(
        _MascotAssets.crown3ContactShadow,
        _MascotAssets.crownContactShadowPaint,
      )
      ..drawPath(_MascotAssets.crown3Depth, _MascotAssets.crownSideDepthPaint)
      ..drawPath(_MascotAssets.crown3Front, _MascotAssets.crownFrontPaint)
      ..drawPath(
        _MascotAssets.crown3UpperBevel,
        _MascotAssets.crownTopFacetPaint,
      )
      ..drawPath(
        _MascotAssets.crown3ShoulderBevel,
        _MascotAssets.crownTopFacetPaint,
      )
      ..drawPath(_MascotAssets.crown3Rim, _MascotAssets.crownRimLight3Paint)
      ..restore();

    canvas.restore();
  }

  void _paintTorso(Canvas canvas) {
    final yaw = frame.bodyYaw;
    final torsoScaleX = 1.0 - yaw.abs() * 0.088;

    canvas
      ..save()
      ..translate(300, 318)
      ..scale(torsoScaleX, 1.0)
      ..translate(-300, -318)
      ..drawRRect(_MascotAssets.torsoRRect, _MascotAssets.torsoBasePaint);

    // Shift top specular wrap across the cylindrical 3D torso as it rotates!
    canvas
      ..save()
      ..clipRRect(_MascotAssets.torsoRRect)
      ..save()
      ..translate(yaw * 26.0, 0)
      ..drawRRect(_MascotAssets.torsoRRect, _MascotAssets.torsoTopLightPaint)
      ..restore()
      ..drawRRect(_MascotAssets.torsoRRect, _MascotAssets.torsoBottomBouncePaint)
      ..drawRRect(_MascotAssets.torsoRRect, _MascotAssets.torsoEdgeRimPaint);

    // 3D volumetric form shadow on the viewer-facing flank + luminous turned rim
    if (yaw.abs() > 0.02) {
      final strength = yaw.abs().clamp(0.0, 1.0);
      final isRightTurn = yaw > 0;
      canvas.drawRect(
        _MascotAssets.torsoRRect.outerRect,
        Paint()
          ..shader = LinearGradient(
            begin: isRightTurn ? Alignment.centerLeft : Alignment.centerRight,
            end: isRightTurn ? Alignment.centerRight : Alignment.centerLeft,
            colors: [
              const Color(0xFF39086E).withValues(alpha: 0.34 * strength),
              const Color(0xFF39086E).withValues(alpha: 0.08 * strength),
              const Color(0x00FF8BF0),
              const Color(0xFFFFB5F6).withValues(alpha: 0.24 * strength),
            ],
            stops: const [0.0, 0.24, 0.72, 1.0],
          ).createShader(_MascotAssets.torsoRRect.outerRect),
      );
    }

    if (rimLight) {
      canvas.drawRRect(
        _MascotAssets.torsoRRect,
        _MascotAssets.torsoFresnelPaint,
      );
    }

    // Soft contact shadow cast by crown onto top rim of head.
    canvas
      ..drawPath(_MascotAssets.crownHeadAoPath, _MascotAssets.crownHeadAoPaint)
      ..restore() // clipRRect
      ..restore(); // torsoScaleX
  }

  void _paintCheekBlush(Canvas canvas) {
    final blush = frame.cheekBlush;
    if (blush <= 0.01) return;
    final yaw = frame.bodyYaw;
    final leftX = 228.0 + yaw * 26.0;
    final rightX = 372.0 + yaw * 18.0;

    void drawBlush(double cx, double cy, double rx) {
      final rect = Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: 22);
      canvas.drawOval(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFFF6E9C).withValues(alpha: 0.42 * blush),
              const Color(0xFFFF6E9C).withValues(alpha: 0.0),
            ],
          ).createShader(rect),
      );
    }

    drawBlush(leftX, 326, 22);
    drawBlush(rightX, 326, 22 * (1.0 - yaw.clamp(0.0, 1.0) * 0.28));
  }

  void _paintEyes(Canvas canvas) {
    final yaw = frame.bodyYaw;
    final leftShiftX = yaw >= 0 ? yaw * 27.0 : yaw * 20.0;
    final rightShiftX = yaw >= 0 ? yaw * 20.0 : yaw * 27.0;
    final leftScaleX = yaw < 0 ? 1.0 + yaw * 0.20 : 1.0 - yaw * 0.05;
    final rightScaleX = yaw > 0 ? 1.0 - yaw * 0.20 : 1.0 + yaw * 0.05;

    canvas
      ..save()
      ..translate(leftShiftX, -yaw.abs() * 2.0)
      ..translate(252, 292)
      ..scale(leftScaleX, 1.0)
      ..translate(-252, -292);
    _paintSingleEye(
      canvas: canvas,
      centerX: 252,
      scaleY: frame.leftEyeScaleY,
      isLeft: true,
      socket: _MascotAssets.leftEyeSocket,
      socketPaint: _MascotAssets.leftEyeSocketPaint,
      topShadowStart: const Offset(234, 261),
      topShadowEnd: const Offset(270, 261),
      lens: _MascotAssets.leftEyeLens,
      lensPaint: _MascotAssets.leftCyanLensPaint,
      primaryHighlightRect: const Rect.fromLTWH(242.5, 266, 9, 12),
      secondaryHighlightCenter: const Offset(252, 283),
    );
    canvas
      ..restore()
      ..save()
      ..translate(rightShiftX, -yaw.abs() * 2.0)
      ..translate(348, 292)
      ..scale(rightScaleX, 1.0)
      ..translate(-348, -292);
    _paintSingleEye(
      canvas: canvas,
      centerX: 348,
      scaleY: frame.rightEyeScaleY,
      isLeft: false,
      socket: _MascotAssets.rightEyeSocket,
      socketPaint: _MascotAssets.rightEyeSocketPaint,
      topShadowStart: const Offset(330, 261),
      topShadowEnd: const Offset(366, 261),
      lens: _MascotAssets.rightEyeLens,
      lensPaint: _MascotAssets.rightCyanLensPaint,
      primaryHighlightRect: const Rect.fromLTWH(338.5, 266, 9, 12),
      secondaryHighlightCenter: const Offset(348, 283),
    );
    canvas.restore();
  }

  void _paintSparkles(Canvas canvas) {
    final sp = frame.sparkleProgress;
    if (sp < 0 || sp >= 1) return;

    void drawStar(double x, double y, double sizeMul, Color color, double localP) {
      if (localP <= 0 || localP >= 1) return;
      final double opacity;
      final double scale;
      final double angleDeg;
      if (localP < 0.4) {
        final k = Curves.easeOut.transform(localP / 0.4);
        opacity = k;
        scale = (0.35 + 0.85 * k) * sizeMul;
        angleDeg = -15 + 27 * k;
      } else {
        final k = Curves.easeOut.transform((localP - 0.4) / 0.6);
        opacity = 1.0 - k;
        scale = (1.20 - 0.60 * k) * sizeMul;
        angleDeg = 12 + 20 * k;
      }
      if (opacity <= 0.01) return;
      final paint = Paint()..color = color.withValues(alpha: opacity.clamp(0.0, 1.0));
      canvas
        ..save()
        ..translate(x, y)
        ..rotate(angleDeg * _degToRad)
        ..scale(scale)
        ..drawPath(_MascotAssets.sparklePath, paint)
        ..restore();
    }

    drawStar(378, 250, 1.05, const Color(0xFFFFFFFF), sp);
    if (frame.celebrationSparkles) {
      drawStar(188, 212 - sp * 18, 0.95, const Color(0xFFB5F0FF), ((sp - 0.08) / 0.88).clamp(0.0, 1.0));
      drawStar(422, 224 - sp * 22, 0.85, const Color(0xFFFFA8F8), ((sp - 0.14) / 0.84).clamp(0.0, 1.0));
      drawStar(220, 148 - sp * 16, 0.72, const Color(0xFFFFFFFF), ((sp - 0.18) / 0.80).clamp(0.0, 1.0));
    }
  }

  void _paintSingleEye({
    required Canvas canvas,
    required double centerX,
    required double scaleY,
    required bool isLeft,
    required RRect socket,
    required Paint socketPaint,
    required Offset topShadowStart,
    required Offset topShadowEnd,
    required RRect lens,
    required Paint lensPaint,
    required Rect primaryHighlightRect,
    required Offset secondaryHighlightCenter,
  }) {
    final closeP = frame.eyeCloseProgress;

    if (closeP < 0.96) {
      canvas
        ..save()
        ..translate(centerX, 292)
        ..scale(1, scaleY)
        ..translate(-centerX, -292)
        ..drawRRect(socket, socketPaint)
        ..drawRRect(socket, closeP > 0.001 ? _fadedRim(closeP) : _MascotAssets.eyeSocketStrokePaint)
        ..drawLine(
          topShadowStart,
          topShadowEnd,
          closeP > 0.001 ? _fadedTopShadow(closeP) : _MascotAssets.eyeSocketTopShadowPaint,
        )
        ..save()
        ..clipRRect(socket)
        ..save()
        ..translate(frame.eyeOffsetX, frame.eyeOffsetY)
        ..save()
        ..translate(0, 2)
        ..drawRRect(lens, _MascotAssets.eyeLensShadowPaint)
        ..restore()
        ..drawRRect(lens, lensPaint)
        ..drawOval(primaryHighlightRect, _MascotAssets.eyeHighlightPrimaryPaint)
        ..drawCircle(
          secondaryHighlightCenter,
          2.2,
          _MascotAssets.eyeHighlightSecondaryPaint,
        )
        ..restore(); // the gaze offset: lids do not slide with the eye
      if (closeP > 0.001) _paintClosingLids(canvas, socket.outerRect, centerX, closeP);
      canvas.restore(); // clipRRect

      // Expressive Duchenne smile lower-cheek lift (warm / playful) &
      // relaxed fond upper-eyelid droop (playful) when eyes are open!
      if (closeP < 0.25) {
        final exprFade = (1.0 - closeP / 0.25).clamp(0.0, 1.0);
        final smile = frame.smileCheek * exprFade;
        if (smile > 0.02) {
          final lift = 13.0 * smile;
          final cheekPath = Path()
            ..moveTo(socket.left - 2, socket.bottom + 2)
            ..lineTo(socket.left - 2, socket.bottom - lift * 0.45)
            ..quadraticBezierTo(
              centerX,
              socket.bottom - lift * 1.45,
              socket.right + 2,
              socket.bottom - lift * 0.45,
            )
            ..lineTo(socket.right + 2, socket.bottom + 2)
            ..close();
          canvas.drawPath(cheekPath, Paint()..color = const Color(0xFFDA1EC2));
        }

        final droop = frame.upperLidDroop * exprFade;
        if (droop > 0.02) {
          final drop = 18.0 * droop;
          final lidPath = Path()
            ..moveTo(socket.left - 2, socket.top - 2)
            ..lineTo(socket.right + 2, socket.top - 2)
            ..lineTo(socket.right + 2, socket.top + drop * 0.95)
            ..quadraticBezierTo(
              centerX,
              socket.top + drop * 0.58,
              socket.left - 2,
              socket.top + drop * 0.95,
            )
            ..close();
          canvas
            ..drawPath(lidPath, Paint()..color = const Color(0xFFE627CF))
            ..drawPath(
              Path()
                ..moveTo(socket.left + 2, socket.top + drop * 0.95)
                ..quadraticBezierTo(
                  centerX,
                  socket.top + drop * 0.58,
                  socket.right - 2,
                  socket.top + drop * 0.95,
                ),
              Paint()
                ..color = const Color(0xFF7B0B52).withValues(alpha: 0.60 * droop)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.8
                ..strokeCap = StrokeCap.round,
            );
        }
      }

      canvas.restore();
    }

    // Peaceful 3D sculpted curved closed-eyelid arc (zero cyan slit!)
    // Shown once the lids have met (they meet at 0.92).
    if (closeP > 0.86) {
      final arcAlpha = ((closeP - 0.86) / 0.10).clamp(0.0, 1.0);
      final highlightPath = Path()
        ..moveTo(centerX - 20, 285)
        ..quadraticBezierTo(centerX, 297, centerX + 20, 285);
      final lashPath = Path()
        ..moveTo(centerX - 23.5, 288.5)
        ..quadraticBezierTo(centerX, 302.5, centerX + 23.5, 288.5);
      if (isLeft) {
        lashPath
          ..moveTo(centerX - 21.0, 290.0)
          ..lineTo(centerX - 26.5, 286.0);
      } else {
        lashPath
          ..moveTo(centerX + 21.0, 290.0)
          ..lineTo(centerX + 26.5, 286.0);
      }

      canvas
        ..drawPath(
          highlightPath,
          Paint()
            ..color = const Color(0xFFFFA6F2).withValues(alpha: 0.56 * arcAlpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.6
            ..strokeCap = StrokeCap.round,
        )
        ..drawPath(
          lashPath,
          Paint()
            ..color = const Color(0xFF6B0844).withValues(alpha: arcAlpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6.2
            ..strokeCap = StrokeCap.round,
        );
    }
  }

  /// Real eyelids instead of a fade: the upper lid sweeps down with a bowed,
  /// darker lash edge and casts a soft shadow on the eye, the lower lid rises
  /// to meet it, and where they meet is exactly the closed-eye crease drawn
  /// after (ends at y 288.5, sagging 7 px at the middle), so the hand-off is
  /// seamless.
  void _paintClosingLids(Canvas canvas, Rect socket, double centerX, double closeP) {
    final k = (closeP / 0.92).clamp(0.0, 1.0);
    const meet = 288.5;
    final bow = 14.0 * k;
    final left = socket.left - 2;
    final right = socket.right + 2;
    final upperY = (socket.top - 2) + (meet - socket.top + 2) * k;
    final lowerY = (socket.bottom + 2) - (socket.bottom + 2 - meet) * k;
    final upper = Path()
      ..moveTo(left, socket.top - 2)
      ..lineTo(right, socket.top - 2)
      ..lineTo(right, upperY)
      ..quadraticBezierTo(centerX, upperY + bow, left, upperY)
      ..close();
    final lower = Path()
      ..moveTo(left, socket.bottom + 2)
      ..lineTo(right, socket.bottom + 2)
      ..lineTo(right, lowerY)
      ..quadraticBezierTo(centerX, lowerY + bow, left, lowerY)
      ..close();
    final lash = Path()
      ..moveTo(socket.left, upperY)
      ..quadraticBezierTo(centerX, upperY + bow, socket.right, upperY);
    canvas
      ..drawPath(upper.shift(const Offset(0, 3)), _lidShadowPaint)
      ..drawPath(lower, _lowerLidPaint)
      ..drawPath(upper, _upperLidPaint);
    _lashPaint.strokeWidth = 2.0 + 3.8 * k;
    canvas.drawPath(lash, _lashPaint);
  }

  // A closed lid is the face itself (sampled beside the eyes), not the
  // socket's crimson; the socket's rim and shadow fade as the lids cover it.
  static final Paint _upperLidPaint = Paint()..color = const Color(0xFFE744D8);
  static final Paint _lowerLidPaint = Paint()..color = const Color(0xFFDD3BCF);
  static final Paint _rimPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6;
  static final Paint _topShadowPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

  static Paint _fadedRim(double closeP) {
    final c = _MascotAssets.eyeSocketStrokePaint.color;
    return _rimPaint..color = c.withValues(alpha: c.a * (1 - (closeP / 0.92).clamp(0.0, 1.0)));
  }

  static Paint _fadedTopShadow(double closeP) {
    final c = _MascotAssets.eyeSocketTopShadowPaint.color;
    return _topShadowPaint..color = c.withValues(alpha: c.a * (1 - (closeP / 0.92).clamp(0.0, 1.0)));
  }
  static final Paint _lidShadowPaint = Paint()
    ..color = const Color(0x66420024)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
  static final Paint _lashPaint = Paint()
    ..color = const Color(0xFF6B0844)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  void _paintMustache(Canvas canvas) {
    final yaw = frame.bodyYaw;
    canvas
      ..save()
      ..translate(
        frame.parallaxX * 3.6 + yaw * 24.0,
        frame.parallaxY * 2.4 - yaw.abs() * 1.5,
      )
      ..translate(300, 348)
      ..scale(1.0 - yaw.abs() * 0.13, 1.0)
      ..translate(-300, -348)
      ..save()
      ..translate(0, 7.5)
      ..drawPath(
        _MascotAssets.mustacheExtrudePath,
        _MascotAssets.mustacheShadowPaint,
      )
      ..restore()
      ..drawPath(
        _MascotAssets.mustacheExtrudePath,
        _MascotAssets.mustacheExtrudePaint,
      )
      ..drawPath(
        _MascotAssets.mustacheBodyPath,
        _MascotAssets.mustacheBodyPaint,
      )
      ..drawPath(
        _MascotAssets.mustacheRimPath,
        _MascotAssets.mustacheRimPaint,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_MeetifyyMascotPainter oldDelegate) =>
      oldDelegate.rimLight != rimLight || oldDelegate.frame != frame;
}
