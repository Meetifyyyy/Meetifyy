import 'package:flutter/animation.dart';

/// Durations and curves copied from the web (mobile/docs/01-inventory/
/// interactions-and-motion.md). Each names its source so a change on the web
/// can be found here.
abstract final class Motion {
  /// CSS `ease`.
  static const ease = Cubic(0.25, 0.1, 0.25, 1);

  /// `--transition-fast` (0.15s ease).
  static const fast = Duration(milliseconds: 150);

  /// `--transition-normal` (0.2s ease).
  static const normal = Duration(milliseconds: 200);

  /// `--transition-slow` (0.3s ease).
  static const slow = Duration(milliseconds: 300);

  // -- Page transitions -------------------------------------------------------

  /// slideTransition.js: open 380 ms, close 340 ms, cubic-bezier(0.3, 0.6, 0.2, 1).
  static const slideOpen = Duration(milliseconds: 380);
  static const slideClose = Duration(milliseconds: 340);
  static const slideCurve = Cubic(0.3, 0.6, 0.2, 1);

  /// The page beneath drifts by this share of the width.
  static const double slideParallax = 0.3;

  /// Black wash over the covered page at full cover, per theme.
  static const double slideDimLight = 0.14;
  static const double slideDimDark = 0.32;

  /// Shadow on the incoming page's leading edge (CSS px) and its alpha per theme.
  static const double slideShadowWidth = 16;
  static const double slideShadowAlphaLight = 0.12;
  static const double slideShadowAlphaDark = 0.32;

  /// PageEffect.java DEFAULT_CORNER_RADIUS_CSS: the moving page's corners.
  static const double pageCornerRadius = 20;

  /// Centre-zoom page transition: snappy decelerating open/close tuned for
  /// 60–120 Hz Flutter/Impeller. Spatial scale runs on these curves while
  /// opacity, corner bloom and depth scrim run on linear elapsed time so
  /// dissolves stay pop-free (≤ 0.16 alpha/frame at 60 Hz).
  static const centreOpen = Duration(milliseconds: 280);
  static const centreClose = Duration(milliseconds: 240);
  static const centreOpenCurve = Cubic(0.18, 0.84, 0.22, 1.0);
  static const centreCloseCurve = Cubic(0.22, 0.82, 0.28, 1.0);

  /// Fraction of linear close time by which the closing page has fully
  /// dissolved (~173 ms of the 240 ms close).
  static const double centreFadeEnd = 0.72;

  // -- Chrome ------------------------------------------------------------------

  /// mobile.css: the Home header (with the status-bar strip) hiding on scroll.
  static const chromeHide = Duration(milliseconds: 260);
  static const chromeCurve = Cubic(0.22, 0.9, 0.3, 1);

  /// themeTransition.js: the circle reveal, 800 ms linear.
  static const themeReveal = Duration(milliseconds: 800);

  /// The press-to-reveal gap before the circle starts (startup pass 2026-10-26).
  static const themeRevealPressGap = Duration(milliseconds: 50);

  // -- Sheets -------------------------------------------------------------------

  /// How long a sheet's entrance and exit take (the entrance includes its
  /// small settle past rest).
  static const sheetEnter = Duration(milliseconds: 420);
  static const sheetExit = Duration(milliseconds: 270);

  /// A slight bump both ways (owner, 2026-11-25, then reduced): the sheet
  /// rises about 1.2 % of its height past rest and settles; leaving, it lifts
  /// about 0.7 % first.
  static const sheetEnterCurve = BackOutCurve(0.6);
  static const sheetExitCurve = BackInCurve(0.5);

  /// dsBlurOut: the backdrop blur is gone after this share of the exit
  /// (linear), ahead of the dim; dragging, after this share of the way down.
  static const double sheetBlurGone = 0.4;

  /// useSheetDrag: the gesture's spring (a slight bounce on the snap-back).
  static const double sheetDragStiffness = 520;
  static const double sheetDragDampingRatio = 0.86;

  /// useSheetDrag: leaving by drag, critically damped, at least 1.2 px/ms.
  static const double sheetLeaveStiffness = 320;
  static const double sheetLeaveMinSpeed = 1.2;

  /// gestureSpring.js defaults: stiffness 500, critically damped.
  static const double springStiffness = 500;
  static const double springDampingRatio = 1;

  // -- Menu ---------------------------------------------------------------------

  /// Menu.module.css menuSpring: 0.32 s, a damped spring (ζ 0.82) sampled
  /// into `linear()`, from scale (0.95, 0.78) at the trigger.
  static const menuOpen = Duration(milliseconds: 320);
  static const menuSpringSamples = <double>[
    0, 0.0221, 0.0781, 0.1553, 0.2439, 0.3369, 0.4289, 0.5164, 0.5972, 0.67, 0.7342, //
    0.7898, 0.8371, 0.8766, 0.9091, 0.9355, 0.9564, 0.9728, 0.9852, 0.9945, 1.0011,
    1.0057, 1.0086, 1.0103, 1.011, 1.0111, 1.0106, 1.0099, 1.009, 1.0079, 1,
  ];

  /// menuFade: 0.12 s ease-out (CSS `ease-out`).
  static const menuFadeIn = Duration(milliseconds: 120);
  static const cssEaseOut = Cubic(0, 0, 0.58, 1);

  /// menuOut: 0.14 s `cubic-bezier(0.4, 0, 1, 1)` to scale (0.95, 0.8); the
  /// items fade first, in 0.09 s ease-out (menuContentOut).
  static const menuClose = Duration(milliseconds: 140);
  static const menuCloseCurve = Cubic(0.4, 0, 1, 1);
  static const menuContentOut = Duration(milliseconds: 90);

  // -- Toast --------------------------------------------------------------------

  /// global.css `.custom-toast`: opacity over 0.32 s and the transform over
  /// 0.42 s, both `cubic-bezier(0.22, 1, 0.36, 1)`, each way. A toast is
  /// removed when its opacity transition ends (the first `transitionend`).
  static const toastFade = Duration(milliseconds: 320);
  static const toastMove = Duration(milliseconds: 420);
  static const toastCurve = Cubic(0.22, 1, 0.36, 1);

  /// How far a phone toast rises into place (`translateY(24px)`), and the
  /// size a centred one grows from.
  static const double toastTravel = 24;
  static const double toastCentreScale = 0.94;

  /// prefers-reduced-motion: opacity only, 0.2 s linear.
  static const toastReducedFade = Duration(milliseconds: 200);

  // -- Keyboard -----------------------------------------------------------------

  /// mobile.css --kb-easing default (replaced by the IME's own curve when known).
  static const keyboardCurve = Cubic(0.2, 0, 0, 1);

  // -- Splash -------------------------------------------------------------------

  /// MainActivity.java SPLASH_* (the native exit; mirrored in SplashExit.kt).
  static const splashIconExit = Duration(milliseconds: 100);
  static const double splashIconExitScale = 0.92;
  static const splashBackgroundDelay = Duration(milliseconds: 55);
  static const splashBackgroundExit = Duration(milliseconds: 170);
}

/// Ease-out that runs past 1 and settles back (`easeOutBack` with tension
/// [s]: 1.0 overshoots by 3.7 %).
class BackOutCurve extends Curve {
  const BackOutCurve(this.s);

  final double s;

  @override
  double transformInternal(double t) {
    final u = t - 1;
    return u * u * ((s + 1) * u + s) + 1;
  }
}

/// Ease-in that dips below 0 before it goes (`easeInBack` with tension [s]:
/// 0.8 dips by 2.3 %).
class BackInCurve extends Curve {
  const BackInCurve(this.s);

  final double s;

  @override
  double transformInternal(double t) => t * t * ((s + 1) * t - s);
}

