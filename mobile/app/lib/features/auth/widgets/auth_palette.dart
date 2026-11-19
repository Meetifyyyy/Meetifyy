import 'package:flutter/painting.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The sign-in screens' own palette (authKit.module.css redefines the colour
/// variables inside `.shell`), as measured from the shipped bundle
/// (mobile/docs/reference/login.md). Light and dark.
class AuthPalette {
  const AuthPalette._({
    required this.page,
    required this.text,
    required this.muted,
    required this.placeholder,
    required this.field,
    required this.fieldBorder,
    required this.fieldFocused,
    required this.focusRing,
    required this.messageError,
    required this.eye,
    required this.backFill,
    required this.backFillPressed,
    required this.textButton,
    required this.footFill,
    required this.footText,
    required this.alertCard,
    required this.alertBorder,
    required this.alertTitle,
    required this.alertText,
    required this.alertBadge,
    required this.alertBadgeFill,
    required this.alertShadow,
    required this.ghostFill,
    required this.ghostBorder,
  });

  factory AuthPalette.of(MeetifyyColors colors) => colors.isDark ? _dark : _light;

  static final _light = AuthPalette._(
    page: const Color(0xFFFFFFFF),
    text: const Color(0xFF0F172A),
    muted: const Color(0xFF3F3D56),
    placeholder: const Color(0xFF6B6885),
    field: const Color(0xFFF4F5F7),
    fieldBorder: const Color(0xFFDCDEE4),
    fieldFocused: const Color(0xFFFFFFFF),
    focusRing: rgba(92, 71, 250, 0.55),
    messageError: const Color(0xFFEF4444),
    eye: const Color(0xFF6B6885),
    backFill: rgba(255, 255, 255, 0.78),
    backFillPressed: rgba(255, 255, 255, 0.9),
    textButton: const Color(0xFF0F172A),
    footFill: const Color(0xFFF4F5F7),
    footText: const Color(0xFF0F172A),
    // The alert is portalled to <body>, outside the shell: app colours.
    alertCard: const Color(0xFFF7F7F9),
    alertBorder: rgba(15, 23, 42, 0.07),
    alertTitle: const Color(0xFF0F172A),
    alertText: const Color(0xFF334155),
    alertBadge: const Color(0xFFE5484D),
    alertBadgeFill: rgba(229, 72, 77, 0.12),
    alertShadow: [cssShadow(0, 1, 2, rgba(15, 23, 42, 0.06)), cssShadow(0, 18, 40, rgba(15, 23, 42, 0.35), spread: -16)],
    ghostFill: const Color(0xFFFFFFFF),
    ghostBorder: const Color(0xFFE7E3FB),
  );

  static final _dark = AuthPalette._(
    page: const Color(0xFF1C1B22),
    text: const Color(0xFFF4F3F8),
    muted: const Color(0xFFB6B3C4),
    placeholder: const Color(0xFF8F8B9E),
    field: const Color(0xFF35333F),
    fieldBorder: rgba(255, 255, 255, 0.1),
    fieldFocused: const Color(0xFF1C1B22),
    focusRing: rgba(139, 123, 255, 0.7),
    messageError: const Color(0xFFF87171),
    eye: const Color(0xFF8C8899),
    backFill: rgba(255, 255, 255, 0.12),
    backFillPressed: rgba(255, 255, 255, 0.18),
    textButton: const Color(0xFFFFFFFF),
    footFill: const Color(0xFFECEBF2),
    footText: const Color(0xFF15141B),
    alertCard: const Color(0xFF151419),
    alertBorder: rgba(255, 255, 255, 0.08),
    alertTitle: const Color(0xFFF4F3F8),
    alertText: const Color(0xFFB6B3C4),
    alertBadge: const Color(0xFFFF6B6F),
    alertBadgeFill: rgba(229, 72, 77, 0.18),
    alertShadow: [cssShadow(0, 1, 2, rgba(0, 0, 0, 0.3)), cssShadow(0, 18, 40, rgba(0, 0, 0, 0.7), spread: -16)],
    ghostFill: const Color(0xFF1C1B22),
    ghostBorder: const Color(0xFF33303F),
  );

  /// `#5C47FA` in both themes (`--color-brand-primary`).
  static const brand = Color(0xFF5C47FA);

  /// The progress fill's far end (`--color-brand-accent`).
  static const brandAccent = Color(0xFF7965FB);

  /// `--color-success`: the sent screen's mail tile.
  static const success = Color(0xFF10B981);

  /// The primary button's lift (`.button`, `.button[aria-busy]`).
  static final buttonShadow = [cssShadow(0, 10, 22, rgba(92, 71, 250, 0.5), spread: -12)];

  /// `--color-danger`.
  static const danger = Color(0xFFEF4444);
  static final invalidFill = rgba(239, 68, 68, 0.07);
  static final invalidRing = rgba(239, 68, 68, 0.6);

  final Color page;
  final Color text;
  final Color muted;
  final Color placeholder;
  final Color field;
  final Color fieldBorder;
  final Color fieldFocused;
  final Color focusRing;
  final Color messageError;
  final Color eye;
  final Color backFill;
  final Color backFillPressed;
  final Color textButton;
  final Color footFill;
  final Color footText;
  final Color alertCard;
  final Color alertBorder;
  final Color alertTitle;
  final Color alertText;
  final Color alertBadge;
  final Color alertBadgeFill;
  final List<BoxShadow> alertShadow;

  /// `.buttonGhost`: the page surface with a soft violet border.
  final Color ghostFill;
  final Color ghostBorder;
}
