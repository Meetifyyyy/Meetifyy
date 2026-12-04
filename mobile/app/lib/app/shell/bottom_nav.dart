import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// One bottom-nav tab: its label, glyphs and per-glyph geometry
/// (BottomNav.jsx NAV_STROKE and BottomNav.module.css sizes).
class _Tab {
  const _Tab({
    required this.label,
    required this.outline,
    required this.solid,
    required this.size,
    required this.sizeCompact,
    this.outlineStroke,
    this.solidStroke,
  });

  final String label;
  final IconPathData outline;
  final IconPathData solid;

  /// Icon box above 480 px wide, and at ≤ 480 px (the I2208 is 392.7).
  final double size;
  final double sizeCompact;

  /// The `strokeWidth` prop each glyph gets on the web (null: its own).
  final double? outlineStroke;
  final double? solidStroke;
}

const _tabs = [
  _Tab(
    label: 'Home',
    outline: MeetifyyIcons.heroHomeOutline,
    solid: MeetifyyIcons.heroHomeSolid,
    size: 28,
    sizeCompact: 26,
    outlineStroke: 1.75,
  ),
  _Tab(
    label: 'Campus',
    outline: MeetifyyIcons.navCampusOutline,
    solid: MeetifyyIcons.navCampusSolid,
    size: 30.7,
    sizeCompact: 28.7,
    outlineStroke: 1.585,
  ),
  _Tab(
    label: 'Messages',
    outline: MeetifyyIcons.navMessagesOutline,
    solid: MeetifyyIcons.navMessagesSolid,
    size: 27,
    sizeCompact: 25,
    outlineStroke: 1.82,
    solidStroke: 1.82,
  ),
  _Tab(
    label: 'Crew',
    outline: MeetifyyIcons.navCrewOutline,
    solid: MeetifyyIcons.navCrewSolid,
    size: 28.5,
    sizeCompact: 26.5,
    outlineStroke: 1.72,
    solidStroke: 1.72,
  ),
  _Tab(
    label: 'Profile',
    outline: MeetifyyIcons.heroUserOutline,
    solid: MeetifyyIcons.heroUserSolid,
    size: 28,
    sizeCompact: 26,
    outlineStroke: 1.75,
  ),
];

/// The phone bottom navigation (layout/BottomNav.jsx at ≤ 768 px).
///
/// Five tabs, each an icon with its name under it. Height is
/// `LayoutTokens.bottomNavHeight` (64) plus the system navigation inset, with a 1 px
/// `--color-border-light` top border and `--bottom-nav-bg` behind both, so it
/// paints its own strip under the gesture bar. The active glyph swaps in
/// instantly (BottomNav.module.css switches NavIcon's crossfade off here).
/// Micro-transitions (owner, 2026-11-27): a press squeezes the tab, the
/// active glyph pops in, the label's colour and weight ease over.
class BottomNav extends StatelessWidget {
  const BottomNav({super.key, required this.activeIndex, required this.onTab, this.unreadMessages = 0, this.avatar});

  /// 0–4, or -1 when no tab owns the current page.
  final int activeIndex;
  final ValueChanged<int> onTab;

  /// Unread conversations: a dot on Messages; the number is spoken only.
  final int unreadMessages;

  /// The signed-in user's avatar for the Profile tab, sized by the nav; the
  /// person glyph is shown when null.
  final Widget? avatar;

  /// The nav's full height for a bottom system inset of [bottomInset].
  static double heightFor(double bottomInset) => LayoutTokens.bottomNavHeight + bottomInset;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final compact = MediaQuery.sizeOf(context).width <= 480;
    final inset = MediaQuery.paddingOf(context).bottom;
    final horizontal = compact ? Space.x1 : Space.x2;
    return Container(
      height: heightFor(inset),
      decoration: BoxDecoration(
        color: colors.bottomNavBackground,
        border: Border(top: BorderSide(color: colors.borderLight)),
      ),
      padding: EdgeInsets.fromLTRB(horizontal, Space.x1, horizontal, inset),
      child: Row(
        children: [
          for (var i = 0; i < _tabs.length; i++)
            Expanded(
              child: _NavItem(
                tab: _tabs[i],
                active: i == activeIndex,
                compact: compact,
                unread: i == 2 ? unreadMessages : 0,
                avatar: i == 4 ? avatar : null,
                onTap: () => onTab(i),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.tab,
    required this.active,
    required this.compact,
    required this.unread,
    required this.avatar,
    required this.onTap,
  });

  final _Tab tab;
  final bool active;
  final bool compact;
  final int unread;
  final Widget? avatar;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final wrapper = compact ? 26.0 : 28.0;
    final iconSize = compact ? tab.sizeCompact : tab.size;
    final color = active ? colors.primaryInk : colors.iconBase;
    final avatar = this.avatar;

    final Widget glyph;
    if (avatar != null) {
      glyph = AnimatedContainer(
        duration: active ? const Duration(milliseconds: 220) : Duration.zero,
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: active ? [cssShadow(0, 0, 0, colors.primaryInk, spread: 2)] : const [],
        ),
        child: SizedBox.square(
          dimension: wrapper,
          child: ClipOval(child: avatar),
        ),
      );
    } else {
      glyph = OverflowBox(
        minWidth: iconSize,
        maxWidth: iconSize,
        minHeight: iconSize,
        maxHeight: iconSize,
        // Micro-transition: the solid glyph pops in with a small overshoot,
        // the outline one settles back; both cross-fade.
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          // The tab being left switches off at once; only the newly active
          // one animates, so the old highlight never lingers past the page.
          reverseDuration: Duration.zero,
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween<double>(begin: 0.72, end: 1).animate(a), child: child),
          ),
          child: MeetifyyIcon(
            key: ValueKey(active),
            active ? tab.solid : tab.outline,
            size: iconSize,
            color: color,
            strokeWidth: active ? tab.solidStroke : tab.outlineStroke,
          ),
        ),
      );
    }

    final label = unread > 0 ? '${tab.label}, $unread unread' : tab.label;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.88,
        pressedOpacity: 1,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox.square(
              dimension: wrapper,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  glyph,
                  if (unread > 0)
                    Positioned(
                      top: 1,
                      right: 0,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.primaryInk,
                          boxShadow: [cssShadow(0, 0, 0, colors.bottomNavBackground, spread: 2)],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            // Faded over, not animated: every weight in between is its own
            // version of the font, laid out again on each frame.
            AnimatedSwitcher(
              // The tab being left goes grey at once, as its icon does.
              duration: active ? const Duration(milliseconds: 220) : Duration.zero,
              reverseDuration: active ? Duration.zero : const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              child: Text(
                tab.label,
                key: ValueKey(active),
                maxLines: 1,
                overflow: TextOverflow.clip,
                textScaler: TextScaler.noScaling,
                style: MeetifyyFonts.interStyle(
                  size: 11,
                  weight: active ? FontWeight.w700 : FontWeight.w500,
                  height: 1.1,
                  color: active ? colors.primaryInk : colors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
