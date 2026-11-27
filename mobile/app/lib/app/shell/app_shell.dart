import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/dev/dev_tools.dart';
import '../../core/session/session_controller.dart';
import '../../core/theme/theme_reveal.dart';
import '../../features/feed/feed.dart';
import '../../features/instant_match/instant_match.dart';
import '../router/routes.dart';
import '../router/transitions/meetifyy_page.dart';
import 'app_drawer.dart';
import 'nav_chrome.dart';

/// The five tab roots (Home, Campus, Messages, Crew, Profile), each kept alive
/// so switching is an instant swap that keeps scroll and state
/// (StatefulShellRoute.indexedStack). Every other page is pushed above this
/// shell and draws its own chrome (D-045).
///
/// The drawer lives here, above the bottom nav, so a page opened from it
/// slides over the screen with the drawer still showing, as the Capacitor
/// app's window snapshot does; once that page covers the shell completely,
/// the drawer closes without motion.
///
/// Back (useSmartNavigation.js, useOverlayBack.js): an open drawer closes;
/// on a tab root other than Home it goes to Home; on Home it leaves the app.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _drawerExit = Duration(milliseconds: 250);

  final _drawer = AppDrawerController();
  final _shellSnapshot = SnapshotController();
  ThemeRevealController? _reveal;
  Animation<double>? _covered;
  Timer? _afterClose;
  bool _drawerVisible = false;
  bool? _lastDark;

  @override
  void initState() {
    super.initState();
    _drawer.addListener(_onDrawer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.of(context)?.secondaryAnimation;
    if (covered != _covered) {
      _covered?.removeStatusListener(_onCovered);
      _covered = covered;
      covered?.addStatusListener(_onCovered);
    }
    final reveal = ref.read(themeRevealProvider);
    if (!identical(_reveal, reveal)) {
      _reveal?.removeListener(_syncShellSnapshot);
      _reveal = reveal..addListener(_syncShellSnapshot);
    }
    final isDark = context.colors.isDark;
    if (_lastDark != null && _lastDark != isDark) {
      // Theme flipped while drawer was open: clear the old-theme shell texture
      // so the live shell paints the new theme immediately under the reveal.
      _shellSnapshot.clear();
    }
    _lastDark = isDark;
    _syncShellSnapshot();
  }

  void _syncShellSnapshot() {
    final revealing = _reveal?.running ?? false;
    final freeze = _drawerVisible && !revealing;
    if (_shellSnapshot.allowSnapshotting != freeze) {
      _shellSnapshot.allowSnapshotting = freeze;
    }
  }

  void _onDrawerVisibility(bool visible) {
    if (_drawerVisible == visible) return;
    _drawerVisible = visible;
    _syncShellSnapshot();
  }

  void _onDrawer() => setState(() {});

  void _onCovered(AnimationStatus status) {
    if (status == AnimationStatus.completed) _drawer.closeInstantly();
  }

  @override
  void dispose() {
    _afterClose?.cancel();
    _covered?.removeStatusListener(_onCovered);
    _reveal?.removeListener(_syncShellSnapshot);
    _shellSnapshot.dispose();
    _drawer
      ..removeListener(_onDrawer)
      ..dispose();
    super.dispose();
  }

  /// Closes the drawer, then navigates once it has gone (Header.jsx waits
  /// DRAWER_EXIT_MS before opening the profile).
  void _afterDrawer(VoidCallback go) {
    _drawer.close();
    _afterClose?.cancel();
    _afterClose = Timer(MediaQuery.disableAnimationsOf(context) ? Duration.zero : _drawerExit, () {
      if (mounted) go();
    });
  }

  AppDrawerActions get _actions => AppDrawerActions(
        onProfile: (list) {
          final username = ref.read(sessionControllerProvider).user?.username ?? '';
          final query = list == null ? '' : '?tab=$list';
          _afterDrawer(() => unawaited(context.openPage<void>('${Routes.profile}/$username$query', effect: PageEffect.none)));
        },
        onSettings: () => unawaited(context.openPage<void>(Routes.settings)),
        onCommunity: (id) {
          _drawer.closeInstantly();
          unawaited(context.openPage<void>('${Routes.communities}/$id', effect: PageEffect.none));
        },
        onAllCommunities: (any) {
          _afterDrawer(
            () => unawaited(
              context.openPage<void>(
                any ? Routes.communities : '${Routes.communities}?tab=explore',
                effect: PageEffect.centre,
              ),
            ),
          );
        },
        onComponentLab: ref.read(devToolsProvider) ? () => unawaited(context.openPage<void>(Routes.devLab)) : null,
      );

  /// The tab a page jumped here from (Campus "Activities" opens Crew):
  /// Back returns there before Home. A nav-bar tap clears it.
  int? _returnTab;
  int? _lastIndex;
  bool _tabTapped = false;

  void _trackTab(int index) {
    final last = _lastIndex;
    if (last != null && last != index) {
      _returnTab = _tabTapped || index == 0 ? null : last;
    }
    _tabTapped = false;
    _lastIndex = index;
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.navigationShell;
    final index = shell.currentIndex;
    _trackTab(index);
    return PopScope(
      canPop: index == 0 && !_drawer.isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_drawer.isOpen) {
          _drawer.close();
        } else if (_returnTab != null) {
          final back = _returnTab!;
          _returnTab = null;
          _tabTapped = true; // A return is not a new jump.
          shell.goBranch(back);
        } else {
          shell.goBranch(0);
        }
      },
      child: AppDrawerScope(
        controller: _drawer,
        child: Stack(
          children: [
            Positioned.fill(
              child: SnapshotWidget(
                controller: _shellSnapshot,
                mode: SnapshotMode.permissive,
                child: NavChrome(
                  activeIndex: index,
                  launcher: InstantMatchFab(visibleOnRoute: index == 0),
                  // A tab always opens at its root, as the web navigates to the
                  // tab's path (pages above the tabs are popped by the change).
                  // Re-tapping the already-active Home tab scrolls Home to top.
                  onTab: (tab) {
                    _tabTapped = true;
                    if (tab == 0 && index == 0) {
                      ref.read(feedTopProvider.notifier).request();
                      return;
                    }
                    shell.goBranch(tab, initialLocation: true);
                  },
                  child: shell,
                ),
              ),
            ),
            Positioned.fill(
              child: AppDrawer(
                controller: _drawer,
                actions: _actions,
                onVisibilityChanged: _onDrawerVisibility,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
