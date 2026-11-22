import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/dev/dev_tools.dart';
import '../../../core/lifecycle/first_frame_gate.dart';
import '../../../core/lifecycle/launch_marks.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_gate.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../posts/posts.dart';
import '../application/feed_scroll_memory.dart';
import '../application/feed_top.dart';
import '../application/home_feed_controller.dart';
import '../widgets/home_communities_strip.dart';
import '../widgets/home_header.dart';
import '../widgets/home_skeleton.dart';

/// The Home tab (`features/feed/pages/FeedRoute.jsx` + `components/Feed.jsx`):
/// - Fixed `--page-gradient` background (`_PageGradient`).
/// - Auto-hiding [HomeHeader] (`58 px + safeTop`).
/// - [AppPullToRefresh] wrapping the feed list:
///   - [VerificationGate] banner when unverified, or [PostComposer] when verified.
///   - [HomeCommunitiesStrip] (`"Your communities"`).
///   - Ranked `"For You"` post cards ([PostCard]) or loading/empty/error states.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, required this.onMenu});

  /// Opens the drawer (the shell owns it).
  final VoidCallback onMenu;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: ref.read(feedScrollMemoryProvider).lastOffset,
  );
  final PullToRefreshController _pullController = PullToRefreshController();
  bool _markedDrawn = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrollChanged);
    FirstFrameGate.afterFirstFrameShown(_markFullyDrawn);
  }

  void _markFullyDrawn() {
    if (_markedDrawn) return;
    _markedDrawn = true;
    LaunchMarks.fullyDrawn('home');
  }

  void _onScrollChanged() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    ref.read(feedScrollMemoryProvider).record(position.pixels);
    if (position.maxScrollExtent - position.pixels <= 480) {
      unawaited(ref.read(homeFeedProvider.notifier).loadMore());
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScrollChanged)
      ..dispose();
    super.dispose();
  }

  void _toTopAndRefresh() {
    if (_scroll.hasClients) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(0);
      } else {
        unawaited(
          _scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
    unawaited(_pullController.refresh(ref.read(homeFeedProvider.notifier).refresh));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(feedTopProvider, (_, _) => _toTopAndRefresh());
    final media = MediaQuery.of(context);
    final colors = context.colors;
    final headerBottom = media.padding.top + HomeHeader.height;
    final bottomPadding = media.padding.bottom + 24;
    final feed = ref.watch(homeFeedProvider);
    final feedNotifier = ref.read(homeFeedProvider.notifier);
    final online = ref.watch(onlineProvider);
    final isVerified =
        ref.watch(sessionControllerProvider.select((s) => s.user?.isVerified ?? false));

    final children = <Widget>[
      if (isVerified)
        const PostComposer()
      else
        const VerificationGate(
          child: SizedBox.shrink(),
        ),
      const SizedBox(height: 11.64),
      const RepaintBoundary(child: HomeCommunitiesStrip()),
      const SizedBox(height: 11.64),
    ];

    if (feed.loading && feed.postIds.isEmpty) {
      children.addAll(const [
        HomePostSkeleton(showMedia: true),
        SizedBox(height: 11.64),
        HomePostSkeleton(),
        SizedBox(height: 11.64),
        HomePostSkeleton(),
      ]);
    } else if (feed.error != null && feed.postIds.isEmpty) {
      children.add(
        !online
            ? const OfflineState()
            : ErrorState(
                title: 'Could not load feed',
                message: 'There was a problem loading your campus feed.',
                onRetry: () => unawaited(feedNotifier.refresh()),
              ),
      );
    } else if (feed.postIds.isEmpty) {
      children.add(
        EmptyState(
          icon: StateGlyphs.compose,
          title: 'No posts yet',
          message: 'Be the first to share something with your campus!',
        ),
      );
    } else {
      for (var i = 0; i < feed.postIds.length; i++) {
        final postId = feed.postIds[i];
        final post = ref.watch(postEntityProvider(postId));
        if (post == null) continue;
        if (i > 0) {
          children.add(const SizedBox(height: 11.64));
        }
        children.add(
          RepaintBoundary(
            key: ValueKey('feed-post-$postId'),
            child: ViewedPostDetector(
              postId: postId,
              onViewed: feedNotifier.notePostViewed,
              child: PostCard(post: post),
            ),
          ),
        );
      }

      if (feed.loadingMore) {
        children.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: MeetifyySpinner(size: 22)),
          ),
        );
      } else if (feed.loadMoreError != null) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: StateButton(
                label: 'Retry loading more',
                fontSize: 13.3,
                onPressed: () => unawaited(feedNotifier.loadMore()),
              ),
            ),
          ),
        );
      }
    }

    return CustomPaint(
      painter: _PageGradient(colors: colors, screen: media.size),
      child: Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(top: headerBottom),
              ),
              child: PrimaryScrollController(
                controller: _scroll,
                child: AppPullToRefresh(
                  controller: _pullController,
                  topOffset: headerBottom,
                  quietOffline: feed.postIds.isNotEmpty,
                  onRefresh: feedNotifier.refresh,
                  child: ListView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      8,
                      headerBottom + 10,
                      8,
                      bottomPadding,
                    ),
                    children: children,
                  ),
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
              onSearch: () => unawaited(
                context.openPage<void>(
                  Routes.search,
                  data: const {'autoFocus': true},
                ),
              ),
              onNotifications: () =>
                  unawaited(context.openPage<void>(Routes.notifications)),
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
  bool shouldRepaint(_PageGradient old) =>
      old.colors != colors || old.screen != screen;
}
