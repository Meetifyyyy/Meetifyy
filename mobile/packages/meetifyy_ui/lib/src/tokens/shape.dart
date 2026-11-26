import 'package:flutter/painting.dart';

import 'colors.dart';
import 'css.dart';

/// `--radius-*`, `--community-avatar-radius`, `--community-card-radius`.
abstract final class Radii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;

  /// `--radius-full` (9999px): a pill.
  static const double full = 9999;

  /// Community icons are rounded squares at 28% of their size (people stay round).
  static double communityAvatar(double size) => size * 0.28;

  /// A community card's corner, concentric with its 52 px icon plus 14 px padding.
  static const double communityCard = 22;

  /// A post card's corner on the Home feed, and the cards that match it (the
  /// search pages' results).
  static const double postCard = 24;
}

/// `--shadow-sm/-md/-lg/-premium`, light and dark, converted with [cssShadow].
abstract final class Shadows {
  static List<BoxShadow> sm(MeetifyyColors c) => c.isDark ? _smDark : _smLight;
  static List<BoxShadow> md(MeetifyyColors c) => c.isDark ? _mdDark : _mdLight;
  static List<BoxShadow> lg(MeetifyyColors c) => c.isDark ? _lgDark : _lgLight;
  static List<BoxShadow> premium(MeetifyyColors c) => c.isDark ? _premiumDark : _premiumLight;

  /// global.css `.custom-toast`: a close, light shadow (black in dark).
  static List<BoxShadow> toast(MeetifyyColors c) => c.isDark ? _toastDark : _toastLight;

  static final _toastLight = [
    cssShadow(0, 1, 2, rgba(15, 23, 42, 0.06)),
    cssShadow(0, 3, 8, rgba(15, 23, 42, 0.08)),
  ];
  static final _toastDark = [
    cssShadow(0, 1, 2, rgba(0, 0, 0, 0.4)),
    cssShadow(0, 3, 8, rgba(0, 0, 0, 0.35)),
  ];

  static final _smLight = [cssShadow(0, 1, 3, rgba(15, 23, 42, 0.05))];
  static final _mdLight = [
    cssShadow(0, 4, 12, rgba(15, 23, 42, 0.06)),
    cssShadow(0, 1, 3, rgba(15, 23, 42, 0.03)),
  ];
  static final _lgLight = [
    cssShadow(0, 12, 32, rgba(15, 23, 42, 0.08)),
    cssShadow(0, 2, 6, rgba(15, 23, 42, 0.04)),
  ];
  static final _premiumLight = [
    cssShadow(0, 16, 40, rgba(15, 23, 42, 0.06)),
    cssShadow(0, 4, 8, rgba(15, 23, 42, 0.03)),
  ];

  static final _smDark = [cssShadow(0, 1, 3, rgba(0, 0, 0, 0.4))];
  static final _mdDark = [
    cssShadow(0, 4, 12, rgba(0, 0, 0, 0.5)),
    cssShadow(0, 1, 3, rgba(0, 0, 0, 0.3)),
  ];
  static final _lgDark = [
    cssShadow(0, 12, 32, rgba(0, 0, 0, 0.6)),
    cssShadow(0, 2, 6, rgba(0, 0, 0, 0.4)),
  ];
  static final _premiumDark = [
    cssShadow(0, 16, 40, rgba(0, 0, 0, 0.6)),
    cssShadow(0, 4, 8, rgba(0, 0, 0, 0.4)),
  ];
}

/// The CSS gradients (`--page-gradient`, `--empty-cover-gradient`,
/// the activity card gradient).
abstract final class Gradients {
  /// `--page-gradient`: a centred radial wash in light mode (stops 0/45/100%),
  /// flat black in dark mode. Needs the painted [size] because CSS sizes the
  /// circle to the farthest corner.
  static Gradient page(MeetifyyColors c, Size size) {
    if (c.isDark) {
      return LinearGradient(colors: [c.pageGradientMid, c.pageGradientMid]);
    }
    return cssRadialGradientFarthestCorner(
      size,
      [c.pageGradientCenter, c.pageGradientMid, c.pageGradientEdge],
      stops: const [0, 0.45, 1],
    );
  }

  /// `--empty-cover-gradient`: 135deg.
  static Gradient emptyCover(MeetifyyColors c) =>
      cssLinearGradient(135, [c.emptyCoverStart, c.emptyCoverEnd]);

  /// The activity card background (start → end, top to bottom).
  static Gradient activityCard(MeetifyyColors c) =>
      cssLinearGradient(180, [c.activityCardGradientStart, c.activityCardGradientEnd]);
}
