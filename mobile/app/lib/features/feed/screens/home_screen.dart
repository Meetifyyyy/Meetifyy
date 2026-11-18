import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/dev/dev_tools.dart';
import '../../../core/lifecycle/first_frame_gate.dart';
import '../../../core/lifecycle/launch_marks.dart';
import '../application/feed_top.dart';
import '../widgets/home_header.dart';

/// The Home tab: the screen-fixed page gradient, the auto-hiding header and
/// the feed beneath it. The feed itself (composer, communities strip, ranked
/// posts, pull to refresh) is built in P4; until then its place is a
/// [PlaceholderScreen] listed in PROGRESS.md.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, required this.onMenu});

  /// Opens the drawer (the shell owns it).
  final VoidCallback onMenu;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    // Until the feed (P4) marks its first content, Home's first frame is the
    // launch's full display.
    FirstFrameGate.afterFirstFrameShown(() => LaunchMarks.fullyDrawn('home'));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(0);
    } else {
      unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(feedTopProvider, (_, _) => _toTop());
    final media = MediaQuery.of(context);
    final colors = context.colors;
    final headerBottom = media.padding.top + HomeHeader.height;
    return CustomPaint(
      painter: _PageGradient(colors: colors, screen: media.size),
      child: Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: media.copyWith(padding: media.padding.copyWith(top: headerBottom)),
              child: PrimaryScrollController(
                controller: _scroll,
                child: const PlaceholderScreen(
                  title: 'Home feed',
                  location: '/home',
                  missing: 'Composer, Your communities strip, ranked For You feed, pull to refresh.',
                  phase: 'P4',
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: HomeHeader(
              onMenu: widget.onMenu,
              // usePageTransition's default: slide. Search opens with its field focused.
              onSearch: () => unawaited(context.openPage<void>(Routes.search, data: const {'autoFocus': true})),
              onNotifications: () => unawaited(context.openPage<void>(Routes.notifications)),
              onBrand: () => ref.read(feedTopProvider.notifier).request(),
              onBrandLongPress: ref.read(devToolsProvider)
                  ? () => unawaited(context.openPage<void>(Routes.devLab))
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// `--page-gradient`, fixed to the screen (`background-attachment: fixed`).
class _PageGradient extends CustomPainter {
  const _PageGradient({required this.colors, required this.screen});

  final MeetifyyColors colors;
  final Size screen;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = Gradients.page(colors, screen).createShader(Offset.zero & screen),
    );
  }

  @override
  bool shouldRepaint(_PageGradient old) => old.colors != colors || old.screen != screen;
}
