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
import '../../../shared/chrome/chrome_controller.dart';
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
/// - Auto-hiding [HomeHeader] (`51 px + safeTop`).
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

  /// A list too short to reach the end of the screen never scrolls, so the
  /// scroll listener never asks for more: after the list changes, the next
  /// page is fetched if the end is already in reach (the web's sentinel is in
  /// view), quietly (no spinner under the posts).
  void _fillIfShort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (position.maxScrollExtent - position.pixels <= 480) {
        unawaited(ref.read(homeFeedProvider.notifier).loadMore(quiet: true));
      }
    });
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
    ref.listen(homeFeedProvider, (before, after) {
      if (after.hasMore &&
          !after.loading &&
          !after.refreshing &&
          (before?.postIds.length != after.postIds.length ||
              before?.refreshing != after.refreshing ||
              before?.loading != after.loading)) {
        _fillIfShort();
      }
    });
    final screenSize = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final padding = MediaQuery.paddingOf(context);
    final colors = context.colors;
    final headerBottom = viewPadding.top + HomeHeader.height;
    final bottomPadding = (padding.bottom > 0 ? padding.bottom : viewPadding.bottom) + 24;
    final feed = ref.watch(homeFeedProvider);
    final feedNotifier = ref.read(homeFeedProvider.notifier);
    final online = ref.watch(onlineProvider);
    final isVerified =
        ref.watch(sessionControllerProvider.select((s) => s.user?.isVerified ?? false));

    final hasPosts = feed.postIds.isNotEmpty;
    final showLoading = feed.loading && !hasPosts;
    final showError = !showLoading && feed.error != null && !hasPosts;
    final showEmpty = !showLoading && !showError && !hasPosts;
    final showFooter = hasPosts &&
        ((feed.loadingMore && !feed.loadingMoreQuietly) || feed.loadMoreError != null);

    // Header slot 0: PostComposer / VerificationGate
    // Header slot 1: HomeCommunitiesStrip
    // Body slots: lazy post rows (or 1 status/skeleton block), plus optional footer.
    const headerSlots = 2;
    final bodyCount = hasPosts
        ? feed.postIds.length + (showFooter ? 1 : 0)
        : 1;
    final totalCount = headerSlots + bodyCount;

    Widget buildItem(BuildContext context, int index) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: isVerified
              ? const PostComposer()
              : const VerificationGate(child: SizedBox.shrink()),
        );
      }
      if (index == 1) {
        // Its 8 px gap is its own, so a hidden box leaves none.
        return const RepaintBoundary(child: HomeCommunitiesStrip());
      }

      final bodyIndex = index - headerSlots;
      if (showLoading) {
        return const Column(
          children: [
            HomePostSkeleton(showMedia: true),
            SizedBox(height: 8),
            HomePostSkeleton(),
            SizedBox(height: 8),
            HomePostSkeleton(),
          ],
        );
      }
      if (showError) {
        return !online
            ? const OfflineState()
            : ErrorState(
                title: 'Could not load feed',
                message: 'There was a problem loading your campus feed.',
                onRetry: () => unawaited(feedNotifier.refresh()),
              );
      }
      if (showEmpty) {
        return EmptyState(
          icon: StateGlyphs.compose,
          title: 'No posts yet',
          message: 'Be the first to share something with your campus!',
        );
      }

      if (bodyIndex < feed.postIds.length) {
        final postId = feed.postIds[bodyIndex];
        return _HomePostRow(
          key: ValueKey('feed-post-$postId'),
          postId: postId,
          topGap: bodyIndex > 0 ? 8.0 : 0.0,
          onViewed: feedNotifier.notePostViewed,
        );
      }

      if (feed.loadingMore && !feed.loadingMoreQuietly) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Center(child: MeetifyySpinner(size: 22)),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: StateButton(
            label: 'Retry loading more',
            fontSize: 13.3,
            onPressed: () => unawaited(feedNotifier.loadMore()),
          ),
        ),
      );
    }

    return CustomPaint(
      painter: _PageGradient(colors: colors, screen: screenSize),
      child: Stack(
        children: [
          Positioned.fill(
            child: PrimaryScrollController(
              controller: _scroll,
              child: AppPullToRefresh(
                controller: _pullController,
                topOffset: headerBottom,
                quietOffline: hasPosts,
                onRefresh: feedNotifier.refresh,
                child: ClipRRect(
                  clipper: FeedTopClipper(
                    headerBottom: headerBottom,
                    progress: ChromeScope.read(context)?.progress,
                  ),
                  child: ListView.builder(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                    padding: EdgeInsets.fromLTRB(
                      8,
                      headerBottom + (8 - HomeHeader.bottomInset),
                      8,
                      bottomPadding,
                    ),
                    itemCount: totalCount,
                    itemBuilder: buildItem,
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

/// Isolated per-post feed row so mutating one post (like, bookmark, vote)
/// rebuilds only that single card instead of the entire HomeScreen list.
class _HomePostRow extends ConsumerWidget {
  const _HomePostRow({
    super.key,
    required this.postId,
    required this.topGap,
    required this.onViewed,
  });

  final String postId;
  final double topGap;
  final ValueChanged<String> onViewed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final post = ref.watch(postEntityProvider(postId));
    if (post == null) return const SizedBox.shrink();
    final card = ViewedPostDetector(
      postId: postId,
      onViewed: onViewed,
      child: PostCard(post: post),
    );
    if (topGap <= 0) return card;
    return Padding(
      padding: EdgeInsets.only(top: topGap),
      child: card,
    );
  }
}

/// The feed's viewport as one box with its top two corners rounded, its top
/// edge level with the header's bottom edge: posts scrolling up under the header
/// vanish into that rounded edge. One clip on the list viewport, not one per
/// row. The edge rides the header (it slides away with it, [progress] 0 shown
/// to 1 hidden) and its radius shrinks to nothing as it goes, so a hidden
/// header leaves a plain full-screen list.
class FeedTopClipper extends CustomClipper<RRect> {
  FeedTopClipper({required this.headerBottom, this.progress}) : super(reclip: progress);

  /// The header block's height, status strip included.
  final double headerBottom;
  final Animation<double>? progress;

  /// A 16 px arc stays clear of the first card, which sits 4 px under the edge
  /// and 8 px in from the side.
  static const double radius = 16;

  @override
  RRect getClip(Size size) {
    final shown = 1 - (progress?.value ?? 0);
    final r = Radius.circular(radius * shown);
    return RRect.fromLTRBAndCorners(
      0,
      headerBottom * shown,
      size.width,
      size.height,
      topLeft: r,
      topRight: r,
    );
  }

  @override
  bool shouldReclip(FeedTopClipper old) => old.headerBottom != headerBottom || old.progress != progress;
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
