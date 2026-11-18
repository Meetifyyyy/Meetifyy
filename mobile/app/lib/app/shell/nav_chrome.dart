import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../router/routes.dart';
import 'bottom_nav.dart';

/// A page with the bottom nav fixed over its foot, as DashboardLayoutWrapper
/// lays out every signed-in page on a phone.
///
/// The page extends under the nav (the nav is `position: fixed` on the web);
/// it learns the clearance through `MediaQuery.padding.bottom`, which is set to
/// the nav's height plus the system inset (`--bottom-nav-clearance`), so
/// `SafeArea` and padded lists clear it without knowing it exists.
class NavChrome extends StatelessWidget {
  const NavChrome({
    super.key,
    required this.activeIndex,
    required this.onTab,
    required this.child,
    this.showNav = true,
  });

  final int activeIndex;
  final ValueChanged<int> onTab;
  final bool showNav;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!showNav) return child;
    final media = MediaQuery.of(context);
    final clearance = BottomNav.heightFor(media.padding.bottom);
    return Stack(
      children: [
        Positioned.fill(
          child: MediaQuery(
            data: media.copyWith(padding: media.padding.copyWith(bottom: clearance)),
            child: child,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          // Unread total and avatar arrive with the session (P1) and Messages (P6).
          child: BottomNav(activeIndex: activeIndex, onTab: onTab),
        ),
      ],
    );
  }
}

/// The chrome of a page pushed above the tabs (D-045): it draws its own
/// bottom nav, lit by its path as the web's is, so a slide or centre
/// transition moves the whole screen, nav included, as the Capacitor app's
/// window snapshot does. Tapping a tab goes to that tab's root. The nav is
/// hidden while a conversation is open.
class PageChrome extends StatelessWidget {
  const PageChrome({super.key, required this.location, required this.child});

  /// The page's path (`GoRouterState.uri.path`).
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NavChrome(
      activeIndex: Routes.tabIndexFor(location),
      showNav: !Routes.isChatOpen(location),
      onTab: (index) => context.go(Routes.tabRoots[index]),
      child: child,
    );
  }
}
