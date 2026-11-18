/// Layout constants and breakpoints (variables.css, the CSS modules, and the
/// wide-screen plan D-036 in mobile/docs/05-design-system.md §7).
abstract final class LayoutTokens {
  /// `--bottom-nav-height`. Pages reserve this plus the bottom inset
  /// (`--bottom-nav-clearance`), never a literal.
  static const double bottomNavHeight = 52;

  /// The web switches to its phone layout at ≤ 768 px; the dark full-screen
  /// surface rule uses the same breakpoint.
  static const double webPhoneMaxWidth = 768;

  /// Below this the app is the Capacitor phone layout, exactly.
  static const double compactMaxWidth = 600;

  /// From here: navigation rail and two panes where the website has them.
  static const double expandedMinWidth = 840;

  /// The narrowest width every layout must hold without overflow.
  static const double minSupportedWidth = 320;

  /// Readable content column on wide screens.
  static const double maxContentWidth = 640;
}

/// The window class a layout adapts to.
enum WindowSize {
  /// < 600 dp: phones (the parity target).
  compact,

  /// 600–839 dp: small tablets, unfolded foldables.
  medium,

  /// ≥ 840 dp: tablets.
  expanded;

  static WindowSize of(double width) {
    if (width < LayoutTokens.compactMaxWidth) return WindowSize.compact;
    if (width < LayoutTokens.expandedMinWidth) return WindowSize.medium;
    return WindowSize.expanded;
  }
}

/// The spacing values the CSS modules use, named so widgets never write a
/// literal. Extended (with the source rule noted) when a component needs a
/// value not listed here.
abstract final class Space {
  static const double x1 = 4;
  static const double x1_5 = 6;
  static const double x2 = 8;
  static const double x2_5 = 10;
  static const double x3 = 12;
  static const double x3_5 = 14;
  static const double x4 = 16;
  static const double x5 = 20;
  static const double x6 = 24;
  static const double x8 = 32;
}
