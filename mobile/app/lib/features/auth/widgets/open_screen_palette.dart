import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The opening screen's button, by day and by night.
@immutable
class OpenScreenPalette {
  const OpenScreenPalette._({
    required this.buttonBorder,
    required this.dockShadow,
    required this.primaryPill,
    required this.primaryPillPressed,
    required this.primaryLabel,
    required this.accentPuck,
    required this.accentPuckIcon,
    required this.isDark,
  });

  factory OpenScreenPalette.of(MeetifyyColors colors) => colors.isDark ? _dark : _light;

  static const _light = OpenScreenPalette._(
    buttonBorder: Color(0x33FFFFFF),
    dockShadow: Color(0x36082E14),
    primaryPill: Color(0xFF121814),
    primaryPillPressed: Color(0xFF1E2836),
    primaryLabel: Color(0xFFFFFFFF),
    accentPuck: Color(0xFF2563EB),
    accentPuckIcon: Color(0xFFFFFFFF),
    isDark: false,
  );

  static const _dark = OpenScreenPalette._(
    buttonBorder: Color(0x4560A5FA),
    dockShadow: Color(0x80020D1A),
    primaryPill: Color(0xFFF6FAFF),
    primaryPillPressed: Color(0xFFE0ECFA),
    primaryLabel: Color(0xFF0B1526),
    accentPuck: Color(0xFF2563EB),
    accentPuckIcon: Color(0xFFFFFFFF),
    isDark: true,
  );

  final Color buttonBorder;
  final Color dockShadow;
  final Color primaryPill;
  final Color primaryPillPressed;
  final Color primaryLabel;
  final Color accentPuck;
  final Color accentPuckIcon;
  final bool isDark;
}
