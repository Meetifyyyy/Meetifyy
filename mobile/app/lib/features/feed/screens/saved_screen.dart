import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../posts/posts.dart';
import '../application/saved_controller.dart';
import '../widgets/home_skeleton.dart';

/// `/saved` screen (`features/posts/pages/SavedPage.jsx` + `.module.css`).
///
/// Matches the shipped Capacitor reference measurements in
/// `mobile/docs/reference/home-and-posts.md` §3:
/// - Header: `36 × 36` soft-square back button (`radius = 10`), `"Saved"` title in
///   `Changa One` (`28 px`, `letterSpacingEm: 0.01`), and `36 × 36` view-mode
///   toggle button (`expanded` vs `compact`, persisted in `LocalFlagsStore`).
/// - Empty state: `"Nothing saved yet"` card (`radius = 16`, `48 × 48` blue
///   bookmark disc).
/// - Populated: full [PostCard] list (`expanded`) or compact row cards (`compact`).
class SavedScreen extends ConsumerStatefulWidget {
  const SavedScreen({super.key});

  @override
  ConsumerState<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends ConsumerState<SavedScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent - pos.pixels <= 360) {
      unawaited(ref.read(savedPostsProvider.notifier).loadMore());
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(savedPostsProvider);
    final notifier = ref.read(savedPostsProvider.notifier);
    final viewMode = ref.watch(savedViewModeProvider);
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final media = MediaQuery.of(context);

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
      child: Row(
        children: [
          Pressable(
            onTap: _goBack,
            semanticLabel: 'Back',
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.borderLight),
              ),
              child: SizedBox(
                width: 36,
                height: 36,
                child: Center(
                  child: MeetifyyIcon(
                    MeetifyyIcons.chevronLeft,
                    size: 20,
                    color: colors.textMain,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Saved',
              style: MeetifyyFonts.changaOneStyle(
                size: 28,
                height: 1.2,
                letterSpacingEm: 0.01,
                color: colors.textMain,
              ),
            ),
          ),
          Pressable(
            onTap: () => ref.read(savedViewModeProvider.notifier).toggle(),
            semanticLabel: viewMode == SavedViewMode.expanded
                ? 'Compact view'
                : 'Expanded view',
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.borderLight),
              ),
              child: SizedBox(
                width: 36,
                height: 36,
                child: Center(
                  child: MeetifyyIcon(
                    viewMode == SavedViewMode.expanded
                        ? MeetifyyIcons.list
                        : MeetifyyIcons.grid,
                    size: 18,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final hasPosts = saved.postIds.isNotEmpty;
    final showLoading = saved.loading && !hasPosts;
    final showError = !showLoading && saved.error != null && !hasPosts;
    final showEmpty = !showLoading && !showError && !hasPosts;
    final itemCount = 1 +
        (hasPosts ? saved.postIds.length + (saved.loadingMore ? 1 : 0) : 1);

    return ColoredBox(
      color: colors.surfaceScreen(media.size.width),
      child: AppPullToRefresh(
        onRefresh: notifier.refresh,
        child: ListView.builder(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          padding: EdgeInsets.fromLTRB(
            8,
            media.padding.top,
            8,
            media.padding.bottom + 24,
          ),
          itemCount: itemCount,
          itemBuilder: (context, index) {
            if (index == 0) return header;
            if (showLoading) {
              return const Column(
                children: [
                  HomePostSkeleton(),
                  SizedBox(height: 11.64),
                  HomePostSkeleton(),
                ],
              );
            }
            if (showError) {
              return !online
                  ? const OfflineState()
                  : ErrorState(
                      title: 'Could not load saved posts',
                      onRetry: () => unawaited(notifier.refresh()),
                    );
            }
            if (showEmpty) {
              return const _SavedEmptyCard();
            }
            final postIndex = index - 1;
            if (postIndex < saved.postIds.length) {
              final id = saved.postIds[postIndex];
              return _SavedPostRow(
                key: ValueKey('saved-post-$id'),
                postId: id,
                compact: viewMode == SavedViewMode.compact,
                topGap: postIndex > 0
                    ? (viewMode == SavedViewMode.compact ? 8.0 : 11.64)
                    : 0.0,
              );
            }
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(child: MeetifyySpinner(size: 20)),
            );
          },
        ),
      ),
    );
  }
}

class _SavedPostRow extends ConsumerWidget {
  const _SavedPostRow({
    super.key,
    required this.postId,
    required this.compact,
    required this.topGap,
  });

  final String postId;
  final bool compact;
  final double topGap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final post = ref.watch(postEntityProvider(postId));
    if (post == null) return const SizedBox.shrink();
    final tile = compact ? _CompactSavedPostTile(post: post) : PostCard(post: post);
    if (topGap <= 0) return tile;
    return Padding(
      padding: EdgeInsets.only(top: topGap),
      child: tile,
    );
  }
}

class _SavedEmptyCard extends StatelessWidget {
  const _SavedEmptyCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.borderLight),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: colors.isDark
                      ? const Color.fromRGBO(59, 130, 246, 0.14)
                      : const Color.fromRGBO(37, 99, 235, 0.10),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(
                  MeetifyyIcons.bookmark,
                  size: 22,
                  color: colors.primary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Nothing saved yet',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 16,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Text(
                  'Tap the menu on any post and choose Save to keep it here for later.',
                  textAlign: TextAlign.center,
                  style: MeetifyyFonts.interStyle(
                    size: 13.6,
                    height: 1.45,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactSavedPostTile extends ConsumerWidget {
  const _CompactSavedPostTile({required this.post});

  final Post post;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final firstMedia = post.media.isNotEmpty ? post.media.first : null;
    final mediaRef = firstMedia == null
        ? null
        : (firstMedia.isVideo
            ? (firstMedia.thumbnailUrl ?? MediaRefs.thumbnailKey(firstMedia.url))
            : firstMedia.url);
    final sources = mediaRef != null
        ? loader.signedSources(mediaRef)
        : const <MediaSource>[];
    final snippet = post.content.trim().isNotEmpty
        ? post.content.trim()
        : (post.poll != null
            ? 'Poll · ${post.poll!.options.length} options'
            : (post.media.isNotEmpty
                ? '${post.media.length} media attachment(s)'
                : 'Saved post'));

    return Pressable(
      onTap: () => unawaited(
        context.openPage<void>(
          Routes.post(post.id),
          effect: PageEffect.centre,
        ),
      ),
      pressedScale: 0.99,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.borderLight),
        ),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              UserAvatar(
                avatar: post.author.avatar,
                size: 36,
                name: post.author.shownName,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            post.author.shownName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.8,
                              weight: FontWeight.w600,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '· ${formatTimeAgo(post.createdAt)}',
                          style: MeetifyyFonts.interStyle(
                            size: 12,
                            color: colors.textLight,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      snippet,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 13.2,
                        height: 1.38,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (sources.isNotEmpty) ...[
                const SizedBox(width: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 52,
                    height: 52,
                    child: Image(
                      image: MediaImage(
                        ref: mediaRef!,
                        variant: 'signed',
                        sources: sources,
                        loader: loader,
                      ),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => ColoredBox(color: colors.bgSoft),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Pressable(
                onTap: () => ref.read(postActionsProvider).toggleSave(post),
                semanticLabel: 'Remove from saved',
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Center(
                    child: MeetifyyIcon(
                      MeetifyyIcons.bookmark,
                      size: 18,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
