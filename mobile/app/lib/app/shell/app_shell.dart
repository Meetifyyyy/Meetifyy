import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'nav_chrome.dart';

/// The five tab roots (Home, Campus, Messages, Crew, Profile), each kept alive
/// so switching is an instant swap that keeps scroll and state
/// (StatefulShellRoute.indexedStack). Every other page is pushed above this
/// shell and draws its own chrome (D-045).
///
/// Back (useSmartNavigation.js): on a tab root other than Home it goes to
/// Home; on Home it leaves the app.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final index = navigationShell.currentIndex;
    return PopScope(
      canPop: index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) navigationShell.goBranch(0);
      },
      child: NavChrome(
        activeIndex: index,
        // A tab always opens at its root, as the web navigates to the tab's
        // path (pages above the tabs are popped by the route change).
        onTab: (tab) => navigationShell.goBranch(tab, initialLocation: true),
        child: navigationShell,
      ),
    );
  }
}
