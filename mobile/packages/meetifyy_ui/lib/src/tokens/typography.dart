import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'colors.dart';

/// The fonts bundled by this package (mobile/docs/05-design-system.md §3).
abstract final class MeetifyyFonts {
  static const package = 'meetifyy_ui';
  static const inter = 'Inter';
  static const changa = 'Changa';
  static const changaOne = 'Changa One';
  static const notoColorEmoji = 'NotoColorEmoji';

  /// The height one line of [size] px text takes on screen at the person's
  /// font size, [height] being the style's line-height multiple (D-099). A row
  /// that holds text sizes itself from this, never from a number measured at
  /// 1.0x, so a large font grows the row instead of clipping the text.
  static double scaledLine(TextScaler scaler, {required double size, double height = 1.2}) =>
      scaler.scale(size) * height;

  /// Platform-native emoji fallback: iOS already ships Apple Color Emoji with
  /// current Unicode coverage, while Android 10–14 system fonts lack Unicode
  /// 16.0+ glyphs (such as U+1FAE9). Bundling Google's official COLRv1
  /// `NotoColorEmoji` (noflags, falling through to the OS flag font) renders
  /// authentic native Android emojis with zero `[NO GLYPH]` boxes.
  static List<String>? get emojiFallback =>
      defaultTargetPlatform == TargetPlatform.android
          ? const <String>[notoColorEmoji]
          : null;

  /// Inter with both variation axes set the way a browser sets them.
  ///
  /// Browsers apply Inter's optical-size axis automatically
  /// (`font-optical-sizing: auto`), so `opsz` follows the font size, clamped to
  /// the axis range 14–32. Flutter does not: without it every size renders at
  /// the axis default (opsz 14). Measured on the I2208 (spike S1) the same
  /// 24 px line is 327.7 px wide at opsz 14 and 315.5 px at opsz 24, so leaving
  /// it out would visibly change every heading.
  ///
  /// Flutter 3.50 maps [fontWeight] onto `wght` by itself, with or without an
  /// explicit variation list (S1 on the device; re-measured in the test
  /// environment 2026-11-18). `wght` is still listed so a style's variations
  /// describe it completely and nothing depends on that engine behaviour.
  static TextStyle interStyle({
    required double size,
    FontWeight weight = FontWeight.w400,
    double? height,
    double letterSpacingEm = 0,
    Color? color,
    FontStyle style = FontStyle.normal,
  }) {
    return TextStyle(
      fontFamily: inter,
      fontFamilyFallback: emojiFallback,
      package: package,
      fontSize: size,
      fontWeight: weight,
      fontStyle: style,
      fontVariations: interVariations(size: size, weight: weight),
      height: height,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: letterSpacingEm == 0 ? null : letterSpacingEm * size,
      color: color,
    );
  }

  /// The `wght` and `opsz` settings Inter needs at [size] and [weight].
  static List<FontVariation> interVariations({required double size, required FontWeight weight}) => [
        FontVariation('wght', weight.value.toDouble()),
        FontVariation('opsz', size.clamp(14.0, 32.0)),
      ];

  /// Changa (variable weight), Instant Match body text.
  static TextStyle changaStyle({
    required double size,
    FontWeight weight = FontWeight.w400,
    double? height,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: changa,
      fontFamilyFallback: emojiFallback,
      package: package,
      fontSize: size,
      fontWeight: weight,
      fontVariations: [FontVariation('wght', weight.value.toDouble())],
      height: height,
      leadingDistribution: TextLeadingDistribution.even,
      color: color,
    );
  }

  /// Changa One (static), the display face.
  static TextStyle changaOneStyle({
    required double size,
    double? height,
    double letterSpacingEm = 0,
    Color? color,
    FontStyle style = FontStyle.normal,
  }) {
    return TextStyle(
      fontFamily: changaOne,
      fontFamilyFallback: emojiFallback,
      package: package,
      fontSize: size,
      fontWeight: FontWeight.w400,
      fontStyle: style,
      height: height,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: letterSpacingEm == 0 ? null : letterSpacingEm * size,
      color: color,
    );
  }
}

/// The type scale of `variables.css` (`--font-size-*`, `--font-weight-*`,
/// `--leading-*`, `--tracking-*`).
abstract final class TypeScale {
  static const double size2xs = 11;
  static const double sizeXs = 12;
  static const double sizeSm = 13;
  static const double sizeBase = 14;
  static const double sizeMd = 15;
  static const double sizeLg = 17;
  static const double sizeXl = 20;
  static const double size2xl = 24;
  static const double size3xl = 32;

  static const regular = FontWeight.w400;
  static const medium = FontWeight.w500;
  static const semibold = FontWeight.w600;

  static const double leadingTight = 1.2;
  static const double leadingSnug = 1.35;
  static const double leadingNormal = 1.5;
  static const double leadingRelaxed = 1.6;

  static const double trackingTight = -0.02;

  /// The page's own text when nothing sets a size: the browser default
  /// (16 px, `line-height: normal`, i.e. the font's own metrics).
  static const double browserDefaultSize = 16;
}

/// The semantic text styles of `frontend/src/styles/typography.css`, coloured
/// for one theme. Components compose these and override only what their CSS
/// module overrides.
@immutable
class MeetifyyTextStyles {
  const MeetifyyTextStyles({
    required this.base,
    required this.pageTitle,
    required this.sectionTitle,
    required this.cardTitle,
    required this.label,
    required this.body,
    required this.secondary,
    required this.caption,
    required this.button,
    required this.nav,
  });

  factory MeetifyyTextStyles.forColors(MeetifyyColors c) {
    return MeetifyyTextStyles(
      base: MeetifyyFonts.interStyle(size: TypeScale.browserDefaultSize, color: c.textMain),
      // .type-page-title (24 px on phones; 32 px only at ≥ 1024 px)
      pageTitle: MeetifyyFonts.interStyle(
        size: TypeScale.size2xl,
        weight: TypeScale.semibold,
        height: TypeScale.leadingTight,
        letterSpacingEm: TypeScale.trackingTight,
        color: c.textMain,
      ),
      sectionTitle: MeetifyyFonts.interStyle(
        size: TypeScale.sizeXl,
        weight: TypeScale.semibold,
        height: TypeScale.leadingSnug,
        color: c.textMain,
      ),
      cardTitle: MeetifyyFonts.interStyle(
        size: TypeScale.sizeLg,
        weight: TypeScale.semibold,
        height: TypeScale.leadingSnug,
        color: c.textMain,
      ),
      label: MeetifyyFonts.interStyle(
        size: TypeScale.sizeSm,
        weight: TypeScale.medium,
        height: TypeScale.leadingSnug,
        color: c.textMuted,
      ),
      body: MeetifyyFonts.interStyle(
        size: TypeScale.sizeBase,
        height: TypeScale.leadingRelaxed,
        color: c.textMain,
      ),
      secondary: MeetifyyFonts.interStyle(
        size: TypeScale.sizeSm,
        height: TypeScale.leadingNormal,
        color: c.textMuted,
      ),
      caption: MeetifyyFonts.interStyle(
        size: TypeScale.sizeXs,
        height: TypeScale.leadingNormal,
        color: c.textLight,
      ),
      button: MeetifyyFonts.interStyle(
        size: TypeScale.sizeBase,
        weight: TypeScale.semibold,
        height: TypeScale.leadingTight,
      ),
      nav: MeetifyyFonts.interStyle(
        size: TypeScale.sizeBase,
        weight: TypeScale.medium,
        height: TypeScale.leadingTight,
      ),
    );
  }

  /// Inherited default for any text without a semantic role.
  final TextStyle base;

  /// `.type-page-title`: route/page heading.
  final TextStyle pageTitle;

  /// `.type-section-title`
  final TextStyle sectionTitle;

  /// `.type-card-title`: card, list item or modal title.
  final TextStyle cardTitle;

  /// `.type-label`: form and group labels (sentence case, never uppercased).
  final TextStyle label;

  /// `.type-body`: paragraph text.
  final TextStyle body;

  /// `.type-secondary`: supporting text beside a value.
  final TextStyle secondary;

  /// `.type-caption`: metadata, timestamps, helper text.
  final TextStyle caption;

  /// `.type-button` (colour comes from the button).
  final TextStyle button;

  /// `.type-nav` (colour comes from the nav item).
  final TextStyle nav;
}

/// Restyles an Inter [TextStyle] at a new size or weight, keeping `opsz` and
/// `wght` in step (a plain `copyWith(fontSize: …)` would leave the old optical
/// size behind). Letter spacing is absolute in Flutter: a tracked style (only
/// the page title is) needs its spacing set again for a new size.
extension InterStyleX on TextStyle {
  TextStyle inter({double? size, FontWeight? weight, Color? color, double? height}) {
    final newSize = size ?? fontSize ?? TypeScale.browserDefaultSize;
    final newWeight = weight ?? fontWeight ?? FontWeight.w400;
    return copyWith(
      fontSize: newSize,
      fontWeight: newWeight,
      fontVariations: MeetifyyFonts.interVariations(size: newSize, weight: newWeight),
      color: color,
      height: height,
    );
  }
}
