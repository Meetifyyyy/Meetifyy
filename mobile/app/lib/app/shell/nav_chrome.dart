import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/session/session_controller.dart';
import '../../features/messages/messages.dart';
import '../../shared/chrome/chrome_controller.dart';
import '../../shared/widgets/user_avatar.dart';
import '../router/routes.dart';
import '../router/transitions/centre_transition.dart';
import '../router/transitions/meetifyy_page.dart';
import 'bottom_nav.dart';

/// A page with the bottom nav fixed over its foot, as DashboardLayoutWrapper
/// lays out every signed-in page on a phone, plus the auto-hiding chrome
/// (useAutoHideChrome.js).
///
/// The page extends under the nav (the nav is `position: fixed` on the web);
/// it learns the clearance through `MediaQuery.padding.bottom`, which is set to
/// the nav's height plus the system inset (`--bottom-nav-clearance`), so
/// `SafeArea` and padded lists clear it without knowing it exists.
///
/// Scrolling the page's main list down hides the header (Home), the nav and
/// the [launcher]; scrolling up brings them back ([ChromeController]). Every
/// route change puts them back at once and ignores scrolling for 600 ms; the
/// keyboard, or a focused text field, keeps them in place.
class NavChrome extends ConsumerStatefulWidget {
  const NavChrome({
    super.key,
    required this.activeIndex,
    required this.onTab,
    required this.child,
    this.showNav = true,
    this.launcher,
  });

  final int activeIndex;
  final ValueChanged<int> onTab;
  final bool showNav;

  /// The Instant Match dock: 18 px from the right, 76 px above the
  /// navigation inset; slides away with the nav on its own 0.28 s transition.
  final Widget? launcher;
  final Widget child;

  @override
  ConsumerState<NavChrome> createState() => _NavChromeState();
}

class _NavChromeState extends ConsumerState<NavChrome> with SingleTickerProviderStateMixin {
  late final ChromeController _chrome = ChromeController(vsync: this);
  GoRouter? _router;
  String? _path;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (router != _router) {
      _router?.routerDelegate.removeListener(_onRoute);
      _router = router;
      router?.routerDelegate.addListener(_onRoute);
      _path = router?.topUri.path;
    }
    _chrome.reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  void _onRoute() {
    final path = _router?.topUri.path;
    if (path == _path) return;
    _path = path;
    // Only settle for this page's own arrival (e.g. a tab switch) when no
    // covering route is actively animating away over it: otherwise a scrolled-
    // away nav would snap back into view behind a closing centre/slide card.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      final isCurrent = route?.isCurrent ?? true;
      final coveringSettled = route?.secondaryAnimation?.isDismissed ?? true;
      if (isCurrent && coveringSettled) _chrome.settle();
    });
  }

  void _onFocus() {
    if (_textFieldFocused) _chrome.onKeyboard(open: true);
  }

  static bool get _textFieldFocused =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  bool _onScroll(ScrollNotification n) {
    final acceptDepth = n.depth == 0 || (n.depth == 1 && _path == Routes.communities);
    if (acceptDepth && n.metrics.axis == Axis.vertical && n is ScrollUpdateNotification) {
      final viewInsetBottom = View.maybeOf(context)?.viewInsets.bottom ?? 0.0;
      _chrome.onScroll(
        y: n.metrics.pixels,
        scrollable: n.metrics.maxScrollExtent,
        keyboardOpen: viewInsetBottom > 0 || _textFieldFocused,
      );
    }
    return false;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _router?.routerDelegate.removeListener(_onRoute);
    _chrome.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scrollable = NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child);
    // Pages without a BottomNav (e.g. /post/:id, /communities/:id, /crew/:id)
    // do not mount CentreContent at all: route-level CentreTop/CentreUnder own
    // the full-screen geometry directly with zero offscreen OpacityLayer on
    // close and two fewer SnapshotWidgets.
    if (!widget.showNav) return ChromeScope(controller: _chrome, child: scrollable);

    final viewPadding = MediaQuery.viewPaddingOf(context);
    final inset = viewPadding.bottom;
    final navHeight = BottomNav.heightFor(inset);
    final launcher = widget.launcher;
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final unreadMessages = ref.watch(unreadMessagesCountProvider);

    final bodyWithClearance = MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: Builder(
        builder: (innerContext) {
          final base = MediaQuery.of(innerContext);
          return MediaQuery(
            data: base.copyWith(padding: base.padding.copyWith(bottom: navHeight)),
            child: scrollable,
          );
        },
      ),
    );

    // Move the Instant Match launcher inside CentreContent alongside the body
    // (only Home shows it, so it has no twin on pushed pages and should zoom
    // and dim with Home's feed). Only BottomNav stays outside CentreContent so
    // two aligned BottomNavs cross-fade in place when both routes show one.
    final page = CentreContent(
      navVisibleListenable: _chrome,
      isNavVisible: () => !_chrome.hidden || _chrome.progress.value < 0.5,
      bottomClearance: navHeight,
      child: launcher == null
          ? bodyWithClearance
          : Stack(
              children: [
                Positioned.fill(child: bodyWithClearance),
                Positioned(
                  right: 18 + viewPadding.right,
                  bottom: 76 + inset,
                  child: ChromeSlide(
                    distance: 56 + 78 + inset,
                    fade: true,
                    duration: const Duration(milliseconds: 280),
                    curve: const Cubic(0.22, 1, 0.36, 1),
                    child: RepaintBoundary(child: launcher),
                  ),
                ),
              ],
            ),
    );

    return ChromeScope(
      controller: _chrome,
      child: Stack(
        children: [
          Positioned.fill(child: page),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // translateY(calc(100% + 24px)) on the shared chrome transition.
            child: CentreNavFade(
              child: ChromeSlide(
                distance: navHeight + 24,
                child: RepaintBoundary(
                  child: BottomNav(
                    activeIndex: widget.activeIndex,
                    onTab: widget.onTab,
                    unreadMessages: unreadMessages,
                    avatar: user == null ? null : UserAvatar(avatar: user.avatar, size: 28, name: user.shownName),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The chrome of a page pushed above the tabs (D-045): it draws its own
/// bottom nav, lit by its path as the web's is, so a slide or centre
/// transition moves the whole screen, nav included, as the Capacitor app's
/// window snapshot does. Tapping a tab goes to that tab's root. The nav is
/// hidden while a conversation is open.
///
/// Back pops to the page beneath; with nothing beneath (a deep link, a
/// notification) it replaces the page with its fallback
/// ([Routes.backFallbackFor]) instead of leaving the app.
class PageChrome extends StatelessWidget {
  const PageChrome({super.key, required this.location, required this.child});

  /// The page's path (`GoRouterState.uri.path`).
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.of(context);
    final hidesNav = Routes.hidesBottomNav(location);
    return PopScope(
      canPop: router.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) router.go(Routes.backFallbackFor(location));
      },
      child: hidesNav
          ? child
          : NavChrome(
              activeIndex: Routes.tabIndexFor(location),
              showNav: true,
              onTab: (index) => context.go(Routes.tabRoots[index]),
              child: child,
            ),
    );
  }
}
