import 'package:flutter/painting.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The opening screen's own colours and shadows (the `--*` variables of
/// mobile/AppOpenScreen.module.css, light and `[data-theme='dark']`).
class OpenScreenPalette {
  const OpenScreenPalette._({
    required this.accent,
    required this.blob,
    required this.tileBackground,
    required this.tileLine,
    required this.tileShadow,
    required this.cardLine,
    required this.cardShadow,
    required this.dim,
    required this.dot,
    required this.ghostLine,
    required this.ghostPress,
    required this.ctaShadow,
  });

  factory OpenScreenPalette.of(MeetifyyColors colors) => colors.isDark ? _dark(colors) : _light(colors);

  static OpenScreenPalette _light(MeetifyyColors c) => OpenScreenPalette._(
        accent: c.brandPrimary,
        blob: c.brandTint,
        tileBackground: const Color(0xFFFFFFFF),
        tileLine: const Color(0xFFE5E7F1),
        tileShadow: [cssShadow(0, 6, 16, rgba(31, 27, 90, 0.35), spread: -12)],
        cardLine: rgba(255, 255, 255, 0.9),
        cardShadow: [
          cssShadow(0, 22, 40, rgba(31, 27, 90, 0.5), spread: -22),
          cssShadow(0, 6, 14, rgba(31, 27, 90, 0.25), spread: -8),
        ],
        dim: rgba(255, 255, 255, 0.5),
        dot: const Color(0xFFCFD0E3),
        ghostLine: rgba(92, 71, 250, 0.4),
        ghostPress: rgba(92, 71, 250, 0.07),
        ctaShadow: [cssShadow(0, 12, 24, rgba(92, 71, 250, 0.7), spread: -14)],
      );

  static OpenScreenPalette _dark(MeetifyyColors c) => OpenScreenPalette._(
        accent: c.brandAccent,
        blob: rgba(92, 71, 250, 0.17),
        tileBackground: rgba(255, 255, 255, 0.045),
        tileLine: rgba(255, 255, 255, 0.11),
        tileShadow: const [],
        cardLine: rgba(140, 150, 255, 0.35),
        cardShadow: [
          cssShadow(0, 24, 44, rgba(0, 0, 0, 0.9), spread: -20),
          cssShadow(0, 0, 0, rgba(92, 71, 250, 0.18), spread: 1),
        ],
        dim: rgba(0, 0, 0, 0.5),
        dot: rgba(255, 255, 255, 0.2),
        ghostLine: rgba(140, 150, 255, 0.55),
        ghostPress: rgba(121, 101, 251, 0.14),
        ctaShadow: const [],
      );

  /// Accent words, tile icons, the active dot.
  final Color accent;
  final Color blob;
  final Color tileBackground;
  final Color tileLine;
  final List<BoxShadow> tileShadow;

  /// The 1.5 px inner line on each photo.
  final Color cardLine;
  final List<BoxShadow> cardShadow;

  /// The veil over the two back photos.
  final Color dim;
  final Color dot;
  final Color ghostLine;
  final Color ghostPress;
  final List<BoxShadow> ctaShadow;

  /// The photo badge and primary button (brand in both themes).
  static List<BoxShadow> badgeShadow = [cssShadow(0, 10, 20, rgba(92, 71, 250, 0.9), spread: -10)];
}
