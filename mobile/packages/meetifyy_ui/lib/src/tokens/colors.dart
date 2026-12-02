import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// The colour tokens of `frontend/src/styles/variables.css`, light and dark.
///
/// Field names follow the CSS custom properties (`--color-text-main` →
/// [textMain]). `test/tokens/css_parity_test.dart` parses variables.css and
/// fails if any value here drifts from it (mobile/docs/05-design-system.md §2).
///
/// Component colours that live only in a CSS module are added here, named,
/// when their component is built — never written as literals in a widget.
@immutable
class MeetifyyColors {
  const MeetifyyColors({
    required this.brightness,
    required this.primary,
    required this.primaryHover,
    required this.secondary,
    required this.highlight,
    required this.success,
    required this.danger,
    required this.dangerHover,
    required this.navSurface,
    required this.bottomNavBackground,
    required this.bgMain,
    required this.bgWhite,
    required this.bgSoft,
    required this.bgAlt,
    required this.bgDark,
    required this.surfaceScreenCompact,
    required this.activityCardGradientStart,
    required this.activityCardGradientEnd,
    required this.textMain,
    required this.textMuted,
    required this.textLight,
    required this.textInverse,
    required this.iconBase,
    required this.border,
    required this.borderLight,
    required this.borderDark,
    required this.sheetHandle,
    required this.pageGradientCenter,
    required this.pageGradientMid,
    required this.pageGradientEdge,
    required this.emptyCoverStart,
    required this.emptyCoverEnd,
    required this.glass,
    required this.glassBorder,
    required this.brandPrimary,
    required this.brandAccent,
    required this.brandTint,
    required this.brandDark,
    required this.actionSecondaryBg,
    required this.actionSecondaryBgActive,
    required this.actionDangerBg,
    required this.confirmIconPrimaryBg,
    required this.confirmIconPrimary,
    required this.confirmIconDangerBg,
    required this.confirmIconDanger,
    required this.menuItemPressed,
    required this.menuSeparator,
    required this.toastBg,
    required this.toastBorder,
    required this.toastTintSuccess,
    required this.toastTintError,
    required this.toastTintWarning,
    required this.toastTintInfo,
  });

  /// `:root` (light).
  static const light = MeetifyyColors(
    brightness: Brightness.light,
    primary: Color(0xFF2563EB),
    primaryHover: Color(0xFF1D4ED8),
    secondary: Color(0xFF7C3AED),
    highlight: Color(0xFFFF6B35),
    success: Color(0xFF10B981),
    danger: Color(0xFFEF4444),
    dangerHover: Color(0xFFDC2626),
    navSurface: Color(0xFFFFFFFF),
    bottomNavBackground: Color(0xFFFFFFFF),
    bgMain: Color(0xFFF0F5FC),
    bgWhite: Color(0xFFFFFFFF),
    bgSoft: Color(0xFFF1F5F9),
    bgAlt: Color(0xFFF1F5F9),
    bgDark: Color(0xFF0F172A),
    surfaceScreenCompact: Color(0xFFFFFFFF),
    activityCardGradientStart: Color(0xFFE2E8F0),
    activityCardGradientEnd: Color(0xFFF1F5F9),
    textMain: Color(0xFF0F172A),
    textMuted: Color(0xFF334155),
    textLight: Color(0xFF475569),
    textInverse: Color(0xFFFFFFFF),
    iconBase: Color(0xFF000000),
    border: Color(0xFFE2E8F0),
    borderLight: Color(0xFFF1F5F9),
    borderDark: Color(0xFFCBD5E1),
    sheetHandle: Color(0xFF94A3B8),
    pageGradientCenter: Color(0xFFFFFFFF),
    pageGradientMid: Color(0xFFF0F5FC),
    pageGradientEdge: Color(0xFFD1E3F8),
    emptyCoverStart: Color(0xFFECF1F6),
    emptyCoverEnd: Color(0xFFC8D3DB),
    glass: Color.fromRGBO(255, 255, 255, 0.75),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.4),
    brandPrimary: Color(0xFF5C47FA),
    brandAccent: Color(0xFF7965FB),
    brandTint: Color(0xFFF0EEFF),
    brandDark: Color(0xFF0A0F1D),
    actionSecondaryBg: Color.fromRGBO(15, 23, 42, 0.06),
    actionSecondaryBgActive: Color.fromRGBO(15, 23, 42, 0.14),
    actionDangerBg: Color(0xFFDC2626),
    confirmIconPrimaryBg: Color.fromRGBO(37, 99, 235, 0.12),
    confirmIconPrimary: Color(0xFF2563EB),
    confirmIconDangerBg: Color.fromRGBO(239, 68, 68, 0.12),
    confirmIconDanger: Color(0xFFEF4444),
    menuItemPressed: Color(0xFFE7E5E4),
    menuSeparator: Color(0xFFE7E5E4),
    toastBg: Color(0xFFFFFFFF),
    toastBorder: Color(0xFFE2E8F0),
    toastTintSuccess: Color.fromRGBO(22, 163, 74, 0.12),
    toastTintError: Color.fromRGBO(220, 38, 38, 0.11),
    toastTintWarning: Color.fromRGBO(217, 119, 6, 0.13),
    toastTintInfo: Color.fromRGBO(92, 71, 250, 0.11),
  );

  /// `[data-theme="dark"]`, plus the phone-width rule that takes full-screen
  /// surfaces to pure black ([surfaceScreenCompact]).
  static const dark = MeetifyyColors(
    brightness: Brightness.dark,
    primary: Color(0xFF2563EB),
    primaryHover: Color(0xFF1D4ED8),
    secondary: Color(0xFF7C3AED),
    highlight: Color(0xFFFF6B35),
    success: Color(0xFF10B981),
    danger: Color(0xFFEF4444),
    dangerHover: Color(0xFFDC2626),
    navSurface: Color(0xFF000000),
    bottomNavBackground: Color(0xFF000000),
    bgMain: Color(0xFF121212),
    bgWhite: Color(0xFF202020),
    bgSoft: Color(0xFF2A2A2A),
    bgAlt: Color(0xFF2A2A2A),
    bgDark: Color(0xFF0F172A),
    surfaceScreenCompact: Color(0xFF000000),
    activityCardGradientStart: Color(0xFF404247),
    activityCardGradientEnd: Color(0xFF2B2D31),
    textMain: Color(0xFFFFFFFF),
    textMuted: Color(0xFFB3B3B3),
    textLight: Color(0xFF8A8A8A),
    textInverse: Color(0xFF121212),
    iconBase: Color(0xFFFFFFFF),
    border: Color(0xFF404040),
    borderLight: Color(0xFF333333),
    borderDark: Color(0xFF4D4D4D),
    sheetHandle: Color(0xFF737373),
    pageGradientCenter: Color(0xFF000000),
    pageGradientMid: Color(0xFF000000),
    pageGradientEdge: Color(0xFF000000),
    emptyCoverStart: Color(0xFF404650),
    emptyCoverEnd: Color(0xFF22262C),
    glass: Color.fromRGBO(32, 32, 32, 0.75),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.1),
    brandPrimary: Color(0xFF5C47FA),
    brandAccent: Color(0xFF7965FB),
    brandTint: Color(0xFFF0EEFF),
    brandDark: Color(0xFF0A0F1D),
    actionSecondaryBg: Color.fromRGBO(255, 255, 255, 0.08),
    actionSecondaryBgActive: Color.fromRGBO(255, 255, 255, 0.16),
    actionDangerBg: Color(0xFFDC2626),
    confirmIconPrimaryBg: Color.fromRGBO(59, 130, 246, 0.18),
    confirmIconPrimary: Color(0xFF3B82F6),
    confirmIconDangerBg: Color.fromRGBO(239, 68, 68, 0.18),
    confirmIconDanger: Color(0xFFF87171),
    menuItemPressed: Color(0xFF404040),
    menuSeparator: Color(0xFF4D4D4D),
    toastBg: Color(0xFF262626),
    toastBorder: Color.fromRGBO(255, 255, 255, 0.08),
    toastTintSuccess: Color.fromRGBO(34, 197, 94, 0.16),
    toastTintError: Color.fromRGBO(248, 113, 113, 0.16),
    toastTintWarning: Color.fromRGBO(251, 191, 36, 0.16),
    toastTintInfo: Color.fromRGBO(139, 125, 255, 0.18),
  );

  final Brightness brightness;

  // --color-primary, -hover, --color-secondary, --color-highlight,
  // --color-success, --color-danger, -hover
  final Color primary;
  final Color primaryHover;
  final Color secondary;
  final Color highlight;
  final Color success;
  final Color danger;
  final Color dangerHover;

  /// --color-nav-surface: the bottom navigation and the system bars' area.
  final Color navSurface;

  /// --bottom-nav-bg
  final Color bottomNavBackground;

  // --color-bg-main, --color-bg-white (cards), --color-bg-soft, --color-bg-alt,
  // --color-bg-dark
  final Color bgMain;
  final Color bgWhite;
  final Color bgSoft;
  final Color bgAlt;
  final Color bgDark;

  /// --color-surface-screen at phone width (≤ 768 px): full-screen surfaces
  /// (settings, messages, chat, details). Pure black in dark mode; on wider
  /// layouts it is [bgWhite] (see [surfaceScreen]).
  final Color surfaceScreenCompact;

  // --color-activity-card-grad-start / -end
  final Color activityCardGradientStart;
  final Color activityCardGradientEnd;

  // --color-text-main, -muted, -light, -inverse
  final Color textMain;
  final Color textMuted;
  final Color textLight;
  final Color textInverse;

  /// --color-icon-base: inactive icons. Active and semantic icons set their own.
  final Color iconBase;

  // --color-border, -light, -dark; --sheet-handle-color
  final Color border;
  final Color borderLight;
  final Color borderDark;
  final Color sheetHandle;

  // --bg-gradient-center / -mid / -edge (stops of --page-gradient)
  final Color pageGradientCenter;
  final Color pageGradientMid;
  final Color pageGradientEdge;

  // --empty-cover-gradient (135deg)
  final Color emptyCoverStart;
  final Color emptyCoverEnd;

  // --bg-glass, --border-glass
  final Color glass;
  final Color glassBorder;

  // --color-brand-primary / -accent / -tint / -dark (opening and auth screens)
  final Color brandPrimary;
  final Color brandAccent;
  final Color brandTint;
  final Color brandDark;

  // global.css `.action-btn` tokens: --action-secondary-bg, -active,
  // --action-danger-bg (#DC2626 keeps white text above 4.5:1).
  final Color actionSecondaryBg;
  final Color actionSecondaryBgActive;
  final Color actionDangerBg;

  // ConfirmModal.module.css: the icon disc above a confirmation's title.
  final Color confirmIconPrimaryBg;
  final Color confirmIconPrimary;
  final Color confirmIconDangerBg;
  final Color confirmIconDanger;

  // Menu.module.css: a row while pressed (`.item:active`), the separator.
  final Color menuItemPressed;
  final Color menuSeparator;

  // global.css `.custom-toast`: the card (dark: #262626 with a faint white
  // edge) and the tinted tile behind each type's glyph.
  final Color toastBg;
  final Color toastBorder;
  final Color toastTintSuccess;
  final Color toastTintError;
  final Color toastTintWarning;
  final Color toastTintInfo;

  bool get isDark => brightness == Brightness.dark;

  /// Theme-safe primary foreground/accent for text, icons, links, borders,
  /// cursors, spinners and indicators on theme surfaces (`#2563EB` on light,
  /// `#3B82F6` on dark). Keep [primary] for solid filled controls that carry
  /// white text on top.
  Color get primaryInk => confirmIconPrimary;

  /// Soft translucent primary tint behind [primaryInk] chips, pills and icon
  /// tiles (`rgba(37, 99, 235, 0.12)` on light, `rgba(59, 130, 246, 0.18)` on
  /// dark).
  Color get primarySoft => confirmIconPrimaryBg;

  /// --color-surface-screen for a layout of [width] logical px.
  Color surfaceScreen(double width) => width <= 768 ? surfaceScreenCompact : bgWhite;

  /// A theme colour named by its CSS custom property without the leading
  /// dashes (`color-bg-white`), as icons reference them; null if unknown.
  Color? byCssName(String name) => _byCssName[name]?.call(this);

  static final Map<String, Color Function(MeetifyyColors)> _byCssName = {
    'color-primary': (c) => c.primary,
    'color-primary-hover': (c) => c.primaryHover,
    'color-secondary': (c) => c.secondary,
    'color-highlight': (c) => c.highlight,
    'color-success': (c) => c.success,
    'color-danger': (c) => c.danger,
    'color-danger-hover': (c) => c.dangerHover,
    'color-nav-surface': (c) => c.navSurface,
    'bottom-nav-bg': (c) => c.bottomNavBackground,
    'color-bg-main': (c) => c.bgMain,
    'color-bg-white': (c) => c.bgWhite,
    'color-bg-soft': (c) => c.bgSoft,
    'color-bg-alt': (c) => c.bgAlt,
    'color-bg-dark': (c) => c.bgDark,
    'color-activity-card-grad-start': (c) => c.activityCardGradientStart,
    'color-activity-card-grad-end': (c) => c.activityCardGradientEnd,
    'color-text-main': (c) => c.textMain,
    'color-text-muted': (c) => c.textMuted,
    'color-text-light': (c) => c.textLight,
    'color-text-inverse': (c) => c.textInverse,
    'color-icon-base': (c) => c.iconBase,
    'color-border': (c) => c.border,
    'color-border-light': (c) => c.borderLight,
    'color-border-dark': (c) => c.borderDark,
    'sheet-handle-color': (c) => c.sheetHandle,
    'bg-gradient-center': (c) => c.pageGradientCenter,
    'bg-gradient-mid': (c) => c.pageGradientMid,
    'bg-gradient-edge': (c) => c.pageGradientEdge,
    'bg-glass': (c) => c.glass,
    'color-brand-primary': (c) => c.brandPrimary,
    'color-brand-accent': (c) => c.brandAccent,
    'color-brand-tint': (c) => c.brandTint,
    'color-brand-dark': (c) => c.brandDark,
  };

  /// The CSS names [byCssName] understands (used by the parity test).
  static Iterable<String> get cssNames => _byCssName.keys;

  /// Interpolates every colour, for animated theme changes.
  static MeetifyyColors lerp(MeetifyyColors a, MeetifyyColors b, double t) {
    Color c(Color x, Color y) => Color.lerp(x, y, t)!;
    return MeetifyyColors(
      brightness: t < 0.5 ? a.brightness : b.brightness,
      primary: c(a.primary, b.primary),
      primaryHover: c(a.primaryHover, b.primaryHover),
      secondary: c(a.secondary, b.secondary),
      highlight: c(a.highlight, b.highlight),
      success: c(a.success, b.success),
      danger: c(a.danger, b.danger),
      dangerHover: c(a.dangerHover, b.dangerHover),
      navSurface: c(a.navSurface, b.navSurface),
      bottomNavBackground: c(a.bottomNavBackground, b.bottomNavBackground),
      bgMain: c(a.bgMain, b.bgMain),
      bgWhite: c(a.bgWhite, b.bgWhite),
      bgSoft: c(a.bgSoft, b.bgSoft),
      bgAlt: c(a.bgAlt, b.bgAlt),
      bgDark: c(a.bgDark, b.bgDark),
      surfaceScreenCompact: c(a.surfaceScreenCompact, b.surfaceScreenCompact),
      activityCardGradientStart: c(a.activityCardGradientStart, b.activityCardGradientStart),
      activityCardGradientEnd: c(a.activityCardGradientEnd, b.activityCardGradientEnd),
      textMain: c(a.textMain, b.textMain),
      textMuted: c(a.textMuted, b.textMuted),
      textLight: c(a.textLight, b.textLight),
      textInverse: c(a.textInverse, b.textInverse),
      iconBase: c(a.iconBase, b.iconBase),
      border: c(a.border, b.border),
      borderLight: c(a.borderLight, b.borderLight),
      borderDark: c(a.borderDark, b.borderDark),
      sheetHandle: c(a.sheetHandle, b.sheetHandle),
      pageGradientCenter: c(a.pageGradientCenter, b.pageGradientCenter),
      pageGradientMid: c(a.pageGradientMid, b.pageGradientMid),
      pageGradientEdge: c(a.pageGradientEdge, b.pageGradientEdge),
      emptyCoverStart: c(a.emptyCoverStart, b.emptyCoverStart),
      emptyCoverEnd: c(a.emptyCoverEnd, b.emptyCoverEnd),
      glass: c(a.glass, b.glass),
      glassBorder: c(a.glassBorder, b.glassBorder),
      brandPrimary: c(a.brandPrimary, b.brandPrimary),
      brandAccent: c(a.brandAccent, b.brandAccent),
      brandTint: c(a.brandTint, b.brandTint),
      brandDark: c(a.brandDark, b.brandDark),
      actionSecondaryBg: c(a.actionSecondaryBg, b.actionSecondaryBg),
      actionSecondaryBgActive: c(a.actionSecondaryBgActive, b.actionSecondaryBgActive),
      actionDangerBg: c(a.actionDangerBg, b.actionDangerBg),
      confirmIconPrimaryBg: c(a.confirmIconPrimaryBg, b.confirmIconPrimaryBg),
      confirmIconPrimary: c(a.confirmIconPrimary, b.confirmIconPrimary),
      confirmIconDangerBg: c(a.confirmIconDangerBg, b.confirmIconDangerBg),
      confirmIconDanger: c(a.confirmIconDanger, b.confirmIconDanger),
      menuItemPressed: c(a.menuItemPressed, b.menuItemPressed),
      menuSeparator: c(a.menuSeparator, b.menuSeparator),
      toastBg: c(a.toastBg, b.toastBg),
      toastBorder: c(a.toastBorder, b.toastBorder),
      toastTintSuccess: c(a.toastTintSuccess, b.toastTintSuccess),
      toastTintError: c(a.toastTintError, b.toastTintError),
      toastTintWarning: c(a.toastTintWarning, b.toastTintWarning),
      toastTintInfo: c(a.toastTintInfo, b.toastTintInfo),
    );
  }
}
