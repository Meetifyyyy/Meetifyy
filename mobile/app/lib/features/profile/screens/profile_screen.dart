import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/academics/academic_catalog.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/covers/profile_covers.dart';
import '../../../shared/interests/interests_catalog.dart';
import '../../../shared/media/media_cropper.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/social/follow_button.dart';
import '../../../shared/social/user_list_sheet.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../auth/auth.dart';
import '../../posts/posts.dart';
import '../application/profile_controller.dart';
import '../sheets/cover_editor_sheet.dart';
import '../widgets/profile_skeleton.dart';

/// User profile screen for both `/profile` (tab root) and `/profile/:username`
/// (`features/profile/pages/ProfilePage.jsx` + `ProfilePage.module.css` +
/// `CollapsingHeader.jsx`).
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({
    super.key,
    this.username,
    this.initialListTab,
    this.isTabRoot = false,
  });

  /// Null or empty resolves to the signed-in user's own profile.
  final String? username;

  /// Optional `?tab=followers` or `?tab=following` deep-link / drawer jump.
  final String? initialListTab;

  /// True when mounted as the bottom-nav Profile tab root.
  final bool isTabRoot;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final ScrollController _scrollController = ScrollController();
  final PullToRefreshController _pullController = PullToRefreshController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0);
  bool _openedInitialList = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _scrollOffset.dispose();
    super.dispose();
  }

  String _resolvedUsername() {
    final explicit = widget.username?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return ref.read(sessionControllerProvider).user?.username ?? '';
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    _scrollOffset.value = pos.pixels;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      final target = _resolvedUsername();
      if (target.isNotEmpty) {
        unawaited(ref.read(profileControllerProvider(target).notifier).loadMorePosts());
      }
    }
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.home);
    }
  }

  void _maybeOpenInitialList(UserProfile profile) {
    if (_openedInitialList) return;
    final rawTab = widget.initialListTab?.trim().toLowerCase();
    if (rawTab != 'followers' && rawTab != 'following') return;
    _openedInitialList = true;
    final tab = rawTab == 'following' ? UserListTab.following : UserListTab.followers;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        showUserListSheet(
          context: context,
          profileUsername: profile.username,
          initialTab: tab,
          profileUser: profile,
        ),
      );
    });
  }

  Future<void> _openCoverEditor(
    ProfileController notifier,
    ProfileViewState state,
    UserProfile profile,
  ) async {
    final result = await showCoverEditorSheet(
      context: context,
      currentCover: state.pendingCoverCss ?? profile.cover,
      avatar: profile.avatar,
      name: profile.shownName,
      uploadProgress: state.coverUploadProgress,
    );
    if (result == null || !mounted) return;
    switch (result) {
      case CoverCssResult(:final css):
        unawaited(notifier.saveCoverCss(css));
      case CoverPhotoResult(:final image):
        unawaited(notifier.uploadCoverPhoto(image));
    }
  }

  Future<void> _openAvatarEditor(
    ProfileController notifier,
    UserProfile profile,
  ) async {
    var handoffToUpload = false;
    final selected = await showAvatarPickerSheet(
      context: context,
      selectedUrl: profile.avatar,
      onUpload: () => handoffToUpload = true,
    );
    if (!mounted) return;
    if (handoffToUpload) {
      await _pickAndCropAvatar(notifier);
      return;
    }
    if (selected != null && selected.isNotEmpty) {
      unawaited(notifier.saveDicebearAvatar(selected));
    }
  }

  Future<void> _pickAndCropAvatar(ProfileController notifier) async {
    try {
      final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
      if (picked == null || !mounted) return;
      final cropped = await showMediaCropper(
        context: context,
        imageBytes: picked.bytes,
        aspect: 1.0,
        cropShape: CropShape.round,
        maxOutputEdge: 512,
        onError: (msg) => ref.read(toastsProvider).error(msg),
      );
      if (cropped == null || !mounted) return;
      unawaited(notifier.uploadAvatarPhoto(cropped));
    } on ImageUploadException catch (e) {
      if (mounted) ref.read(toastsProvider).error(e.message);
    } on Object {
      if (mounted) {
        ref.read(toastsProvider).error('Could not open image picker.');
      }
    }
  }

  Future<void> _confirmBlock(
    ProfileController notifier,
    UserProfile profile,
  ) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Block @${profile.username}?',
      description:
          "They won't be able to see your profile, posts, or message you. You can unblock them later from Settings.",
      confirmText: 'Block',
      cancelText: 'Cancel',
      destructive: true,
      icon: MeetifyyIcons.ban,
    );
    if (!confirmed || !mounted) return;
    final blocked = await notifier.blockUser();
    if (blocked && mounted) {
      _goBack();
    }
  }

  void _openReport(UserProfile profile) {
    unawaited(
      showReportSheet(
        context: context,
        targetType: ReportTargetType.user,
        targetId: profile.id,
        targetTitle: profile.shownName,
        targetSubtitle: '@${profile.username}',
        targetSnippet: profile.bio,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authUser = ref.watch(sessionControllerProvider.select((s) => s.user));
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final screenW = MediaQuery.sizeOf(context).width;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final courses =
        ref.watch(profileAcademicCoursesProvider).value ?? const <Course>[];

    final targetUsername = (widget.username?.trim().isNotEmpty ?? false)
        ? widget.username!.trim()
        : (authUser?.username ?? '');
    final isOwnUrl = (widget.username?.trim().isEmpty ?? true) ||
        (authUser != null &&
            targetUsername.toLowerCase() == authUser.username.toLowerCase());

    if (targetUsername.isEmpty) {
      return ColoredBox(
        color: colors.bgMain,
        child: ProfilePageSkeleton(seedUser: authUser),
      );
    }

    final state = ref.watch(profileControllerProvider(targetUsername));
    final notifier = ref.read(profileControllerProvider(targetUsername).notifier);
    final fetchedProfile = state.profile;

    // Show skeleton on cold load (using signed-in user's real identity for own).
    if (fetchedProfile == null && state.loadingProfile) {
      return ColoredBox(
        color: colors.bgMain,
        child: ProfilePageSkeleton(seedUser: isOwnUrl ? authUser : null),
      );
    }

    // Offline with no cached profile.
    if (fetchedProfile == null && !online) {
      return ColoredBox(
        color: colors.bgMain,
        child: const Center(
          child: OfflineState(
            message: 'This profile will load when you are back online.',
          ),
        ),
      );
    }

    // 404 / user refused.
    if (state.notFound || fetchedProfile == null) {
      return NotFoundState(
        kind: NotFoundKind.user,
        onAction: _goBack,
      );
    }

    final isOwnProfile = isOwnUrl ||
        (authUser != null &&
            (fetchedProfile.id == authUser.id ||
                fetchedProfile.username.toLowerCase() ==
                    authUser.username.toLowerCase()));

    // On own profile, prefer SessionController's freshest avatar & cover.
    final effectiveProfile = isOwnProfile && authUser != null
        ? fetchedProfile.copyWith(
            avatar: authUser.avatar ?? fetchedProfile.avatar,
            cover: authUser.cover ?? fetchedProfile.cover,
            isCampusRep: fetchedProfile.isCampusRep || authUser.isCampusRep,
          )
        : fetchedProfile;

    _maybeOpenInitialList(effectiveProfile);

    final shownCover = state.pendingCoverCss ?? effectiveProfile.cover;
    final coverIsVisual = hasVisibleCover(
      shownCover,
      previewBytes: state.pendingCoverBytes,
    );

    final tags = _buildProfileTags(effectiveProfile, courses);
    final (row1Tags, row2Tags) = balanceTagsIntoTwoRows(tags);
    final isHidden =
        effectiveProfile.isHiddenFromViewer(isOwnProfile: isOwnProfile);

    final topInset = viewPadding.top;
    const headerBarH = 56.0;
    final coverHeight = (screenW / 3) + topInset;
    final avatarSize = screenW <= 480 ? 80.0 : 96.0;
    final avatarOverlap = avatarSize / 2 + 4;
    final collapseRange = (coverHeight - (topInset + headerBarH)).clamp(48.0, 220.0);
    final bottomClearance = (widget.isTabRoot ? 92.0 : 28.0) + viewPadding.bottom;

    final postsCount = effectiveProfile.stats?.posts ?? state.posts.length;
    final followersCount = effectiveProfile.stats?.followers ?? 0;
    final followingCount = effectiveProfile.stats?.following ?? 0;

    return ColoredBox(
      color: colors.bgMain,
      child: Stack(
        children: [
          ClipRect(
            child: AppPullToRefresh(
              controller: _pullController,
              surface: PullSurface.canvas,
              topOffset: topInset + 10,
              onRefresh: () => notifier.refresh(initial: false),
              child: ListView(
                controller: _scrollController,
                clipBehavior: Clip.none,
                padding: EdgeInsets.only(bottom: bottomClearance),
                children: [
                  // ── Profile Header Card (Cover + Info) ──
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.bgWhite,
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(24),
                      ),
                      boxShadow: Shadows.sm(colors),
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Edge-to-edge 3:1 cover under the transparent status bar.
                            // Pulling down zooms the cover about its bottom edge by
                            // `(h + pull) / h` and fades in a blurred overlay
                            // (`ProfilePage.module.css` `--ptr-offset`), keeping the
                            // top edge locked to the screen top with no gap.
                            SizedBox(
                              height: coverHeight,
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  ValueListenableBuilder<double>(
                                    valueListenable: _pullController.pullDistance,
                                    builder: (context, pullDistance, child) {
                                      final pull = pullDistance.clamp(0.0, PullMetrics.maxPull);
                                      final scale = coverHeight > 0
                                          ? (coverHeight + pull) / coverHeight
                                          : 1.0;
                                      final pullBlurOpacity =
                                          (pull / PullMetrics.maxPull).clamp(0.0, 1.0);
                                      return Transform.scale(
                                        scale: scale,
                                        alignment: Alignment.bottomCenter,
                                        child: ClipRect(
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              child!,
                                              if (pullBlurOpacity > 0.005)
                                                IgnorePointer(
                                                  child: Opacity(
                                                    opacity: pullBlurOpacity,
                                                    child: ImageFiltered(
                                                      imageFilter: ui.ImageFilter.blur(
                                                        sigmaX: 16,
                                                        sigmaY: 16,
                                                        tileMode: TileMode.clamp,
                                                      ),
                                                      child: CoverImage(
                                                        cover: shownCover,
                                                        previewBytes: state.pendingCoverBytes,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                    child: CoverImage(
                                      cover: shownCover,
                                      previewBytes: state.pendingCoverBytes,
                                    ),
                                  ),
                                if (state.coverUploadProgress != null)
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    height: 3,
                                    child: DecoratedBox(
                                      decoration: const BoxDecoration(
                                        color: Color.fromRGBO(0, 0, 0, 0.22),
                                      ),
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: FractionallySizedBox(
                                          widthFactor: state.coverUploadProgress!
                                              .clamp(0.05, 1.0),
                                          child: const ColoredBox(
                                            color: Color(0xFFFFFFFF),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (isOwnProfile)
                                  Positioned(
                                    right: 12,
                                    bottom: 10,
                                    child: Pressable(
                                      onTap: () => unawaited(
                                        _openCoverEditor(
                                          notifier,
                                          state,
                                          effectiveProfile,
                                        ),
                                      ),
                                      semanticLabel: 'Edit cover',
                                      child: GlassSurface(
                                        shape: GlassShape.circle,
                                        tone: GlassTone.translucent,
                                        child: SizedBox(
                                          width: 34,
                                          height: 34,
                                          child: Center(
                                            child: MeetifyyIcon(
                                              MeetifyyIcons.pencil,
                                              size: 15.5,
                                              strokeWidth: 2.2,
                                              color: coverIsVisual
                                                  ? const Color(0xFFFFFFFF)
                                                  : colors.textMain,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),

                          // Profile Info body (top padding clears lower half of overlapping avatar)
                          Padding(
                            padding: EdgeInsets.only(
                              top: avatarOverlap + 8,
                              bottom: 20,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      // Display Name + Rep Badge
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              effectiveProfile.shownName,
                                              textAlign: TextAlign.center,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: MeetifyyFonts.changaStyle(
                                                size: screenW <= 480 ? 26 : 28,
                                                weight: FontWeight.w800,
                                                height: 1.15,
                                                color: colors.textMain,
                                              ),
                                            ),
                                          ),
                                          if (effectiveProfile.isCampusRep) ...[
                                            const SizedBox(width: 6),
                                            CollegeRepresentativeBadge(
                                              collegeName:
                                                  effectiveProfile.collegeName,
                                              size: 20,
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '@${effectiveProfile.username}',
                                        textAlign: TextAlign.center,
                                        style: MeetifyyFonts.interStyle(
                                          size: 14,
                                          color: colors.textMuted,
                                        ),
                                      ),

                                      if (effectiveProfile.bio != null &&
                                          effectiveProfile.bio!.isNotEmpty) ...[
                                        const SizedBox(height: 10),
                                        ConstrainedBox(
                                          constraints:
                                              const BoxConstraints(maxWidth: 440),
                                          child: Text(
                                            effectiveProfile.bio!,
                                            textAlign: TextAlign.center,
                                            style: MeetifyyFonts.interStyle(
                                              size: 14.4,
                                              height: 1.48,
                                              color: colors.textLight,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),

                                // Balanced 1-or-2-row scrollable chips (full card width
                                // so horizontal scrolling glides edge-to-edge without
                                // awkward inner clipping or staggered row indentation)
                                if (row1Tags.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  _ProfileTagsStrip(
                                    row1Tags: row1Tags,
                                    row2Tags: row2Tags,
                                  ),
                                ],

                                // Stats + Action Buttons
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      // Stats: Posts / Followers / Following
                                      const SizedBox(height: 18),
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 340),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      Expanded(
                                        child: _StatCounter(
                                          value: postsCount,
                                          label: 'Posts',
                                          compact: screenW <= 480,
                                        ),
                                      ),
                                      Expanded(
                                        child: _StatCounter(
                                          value: followersCount,
                                          label: 'Followers',
                                          compact: screenW <= 480,
                                          onTap: () => unawaited(
                                            showUserListSheet(
                                              context: context,
                                              profileUsername:
                                                  effectiveProfile.username,
                                              initialTab: UserListTab.followers,
                                              profileUser: effectiveProfile,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: _StatCounter(
                                          value: followingCount,
                                          label: 'Following',
                                          compact: screenW <= 480,
                                          onTap: () => unawaited(
                                            showUserListSheet(
                                              context: context,
                                              profileUsername:
                                                  effectiveProfile.username,
                                              initialTab: UserListTab.following,
                                              profileUser: effectiveProfile,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                // Action buttons
                                const SizedBox(height: 18),
                                if (isOwnProfile)
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Pressable(
                                          onTap: () => unawaited(
                                            context.openPage<void>(
                                              '${Routes.settings}/profile',
                                            ),
                                          ),
                                          semanticLabel: 'Edit Profile',
                                          child: GlassSurface(
                                            shape: GlassShape.pill,
                                            tone: GlassTone.primary,
                                            child: SizedBox(
                                              height: 42,
                                              child: Center(
                                                child: Text(
                                                  'Edit Profile',
                                                  style: MeetifyyFonts.interStyle(
                                                    size: 14,
                                                    weight: FontWeight.w700,
                                                    color: const Color(0xFFFFFFFF),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Pressable(
                                          onTap: () => unawaited(
                                            showShareProfileSheet(
                                              context: context,
                                              profile: effectiveProfile,
                                            ),
                                          ),
                                          semanticLabel: 'Share Profile',
                                          child: GlassSurface(
                                            shape: GlassShape.pill,
                                            tone: GlassTone.neutral,
                                            child: SizedBox(
                                              height: 42,
                                              child: Center(
                                                child: Text(
                                                  'Share Profile',
                                                  style: MeetifyyFonts.interStyle(
                                                    size: 14,
                                                    weight: FontWeight.w700,
                                                    color: colors.textMain,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Row(
                                    children: [
                                      Expanded(
                                        child: FollowButton(
                                          targetUsername:
                                              effectiveProfile.username,
                                          initialFollowing:
                                              effectiveProfile.isFollowing,
                                          initialRequested:
                                              effectiveProfile.followRequested,
                                          glass: true,
                                          expand: true,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Pressable(
                                          onTap: () => unawaited(
                                            context.openPage<void>(
                                              '${Routes.messages}/${effectiveProfile.id}',
                                            ),
                                          ),
                                          semanticLabel: 'Message',
                                          child: GlassSurface(
                                            shape: GlassShape.pill,
                                            tone: GlassTone.neutral,
                                            child: SizedBox(
                                              height: 42,
                                              child: Center(
                                                child: Text(
                                                  'Message',
                                                  style: MeetifyyFonts.interStyle(
                                                    size: 14,
                                                    weight: FontWeight.w700,
                                                    color: colors.textMain,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

                      // Centered Avatar overlapping the cover's bottom seam
                      Positioned(
                        top: coverHeight - avatarOverlap,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: SizedBox(
                            width: avatarSize + 8,
                            height: avatarSize + 8,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.bgWhite,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: UserAvatar(
                                      avatar: effectiveProfile.avatar,
                                      size: avatarSize,
                                      name: effectiveProfile.shownName,
                                    ),
                                  ),
                                ),
                                if (isOwnProfile)
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Pressable(
                                      enabled: !state.savingAvatar,
                                      onTap: () => unawaited(
                                        _openAvatarEditor(
                                          notifier,
                                          effectiveProfile,
                                        ),
                                      ),
                                      semanticLabel: 'Edit avatar',
                                      child: GlassSurface(
                                        shape: GlassShape.circle,
                                        tone: GlassTone.neutral,
                                        child: SizedBox(
                                          width: 30,
                                          height: 30,
                                          child: Center(
                                            child: state.savingAvatar
                                                ? const MeetifyySpinner(size: 13)
                                                : MeetifyyIcon(
                                                    MeetifyyIcons.pencil,
                                                    size: 13.5,
                                                    strokeWidth: 2.3,
                                                    color: colors.textMain,
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 8),

                // ── Posts Section ──
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: isHidden
                      ? _ProfileNoticeCard(
                          icon: MeetifyyIcons.lock,
                          title: 'This Account is Private',
                          subtitle: effectiveProfile.followRequested
                              ? 'Your follow request is pending.'
                              : 'Follow this account to see their posts and updates.',
                        )
                      : state.loadingPosts && online
                          ? const Column(
                              children: [
                                _ProfilePostSkeletonCard(),
                                SizedBox(height: 8),
                                _ProfilePostSkeletonCard(),
                              ],
                            )
                          : state.posts.isEmpty && !online
                              ? const OfflineState(
                                  title: "You're offline",
                                  message:
                                      'Posts will load when you are back online.',
                                )
                              : state.posts.isEmpty
                                  ? _ProfileNoticeCard(
                                      icon: MeetifyyIcons.pencil,
                                      title: 'No posts yet',
                                      subtitle: isOwnProfile
                                          ? "You haven't posted anything yet."
                                          : "This user hasn't shared anything yet.",
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (var i = 0;
                                            i < state.posts.length;
                                            i++) ...[
                                          if (i > 0) const SizedBox(height: 8),
                                          PostCard(
                                            key: ValueKey(state.posts[i].id),
                                            post: state.posts[i],
                                            onDeleted: () => notifier
                                                .removePost(state.posts[i].id),
                                          ),
                                        ],
                                        if (state.loadingMorePosts)
                                          const Padding(
                                            padding: EdgeInsets.symmetric(
                                              vertical: 16,
                                            ),
                                            child: Center(
                                              child: MeetifyySpinner(size: 18),
                                            ),
                                          ),
                                      ],
                                    ),
                ),
              ],
            ),
          ),
          ),

          // ── Collapsing Pinned Header Overlay ──
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topInset + headerBarH,
            child: ValueListenableBuilder<double>(
              valueListenable: _scrollOffset,
              builder: (context, offset, child) {
                final progress = (offset / collapseRange).clamp(0.0, 1.0);
                final titleOpacity =
                    ((offset - collapseRange * 0.72) / (collapseRange * 0.55))
                        .clamp(0.0, 1.0);
                final onCoverColor =
                    coverIsVisual ? const Color(0xFFFFFFFF) : colors.textMain;
                final onCoverSub = coverIsVisual
                    ? const Color.fromRGBO(255, 255, 255, 0.80)
                    : colors.textMuted;

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // Blurred cover background fading in smoothly on scroll
                    if (progress > 0.01)
                      IgnorePointer(
                        child: Opacity(
                          opacity: progress,
                          child: coverIsVisual
                              ? ClipRect(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ImageFiltered(
                                        imageFilter: ui.ImageFilter.blur(
                                          sigmaX: 16,
                                          sigmaY: 16,
                                          tileMode: TileMode.clamp,
                                        ),
                                        child: CoverImage(
                                          cover: shownCover,
                                          previewBytes: state.pendingCoverBytes,
                                        ),
                                      ),
                                      const ColoredBox(
                                        color: Color.fromRGBO(0, 0, 0, 0.28),
                                      ),
                                    ],
                                  ),
                                )
                              : DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.surfaceScreen(screenW),
                                    border: Border(
                                      bottom: BorderSide(
                                        color: colors.borderLight,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),

                    // Bar controls + collapsing title
                    Padding(
                      padding: EdgeInsets.only(
                        top: topInset,
                        left: 12,
                        right: 12,
                      ),
                      child: Row(
                        children: [
                          Pressable(
                            onTap: _goBack,
                            semanticLabel: 'Go back',
                            child: GlassSurface(
                              shape: GlassShape.circle,
                              tone: GlassTone.translucent,
                              child: SizedBox(
                                width: 36,
                                height: 36,
                                child: Center(
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.chevronLeft,
                                    size: 20,
                                    color: onCoverColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: titleOpacity,
                                child: Transform.translate(
                                  offset: Offset(0, (1 - titleOpacity) * 6),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        effectiveProfile.shownName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeetifyyFonts.interStyle(
                                          size: 16,
                                          weight: FontWeight.w700,
                                          height: 1.15,
                                          color: onCoverColor,
                                        ),
                                      ),
                                      Text(
                                        '@${effectiveProfile.username}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeetifyyFonts.interStyle(
                                          size: 12.2,
                                          height: 1.15,
                                          color: onCoverSub,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          PopoverMenuAnchor(
                            semanticLabel: 'Profile options',
                            menuChildren: [
                              PopoverMenuItem(
                                label: 'Settings',
                                icon: MeetifyyIcons.settings,
                                onSelected: () => unawaited(
                                  context.openPage<void>(Routes.settings),
                                ),
                              ),
                              PopoverMenuItem(
                                label: 'Share profile',
                                icon: MeetifyyIcons.share,
                                onSelected: () => unawaited(
                                  showShareProfileSheet(
                                    context: context,
                                    profile: effectiveProfile,
                                  ),
                                ),
                              ),
                              PopoverMenuItem(
                                label: 'Saved',
                                icon: MeetifyyIcons.bookmark,
                                onSelected: () => unawaited(
                                  context.openPage<void>(Routes.saved),
                                ),
                              ),
                              if (!isOwnProfile) ...[
                                const PopoverMenuSeparator(),
                                PopoverMenuItem(
                                  label: 'Report',
                                  icon: MeetifyyIcons.flag,
                                  danger: true,
                                  onSelected: () =>
                                      _openReport(effectiveProfile),
                                ),
                                PopoverMenuItem(
                                  label: 'Block',
                                  icon: MeetifyyIcons.ban,
                                  danger: true,
                                  onSelected: () => unawaited(
                                    _confirmBlock(notifier, effectiveProfile),
                                  ),
                                ),
                              ],
                            ],
                            builder: (context, menu) => Pressable(
                              onTap: menu.toggle,
                              semanticLabel: 'More options',
                              child: GlassSurface(
                                shape: GlassShape.circle,
                                tone: GlassTone.translucent,
                                child: SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: Center(
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.moreVertical,
                                      size: 19,
                                      color: onCoverColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<ProfileTag> _buildProfileTags(
    UserProfile profile,
    List<Course> courses,
  ) {
    final out = <ProfileTag>[];
    if (profile.showCollegeOnProfile &&
        profile.hasVerifiedCollege &&
        profile.collegeName != null) {
      out.add(ProfileTag(icon: '🏫', label: profile.collegeName!));
    }
    if (profile.showCollegeOnProfile && profile.course != null) {
      final courseLabel =
          findCourse(courses, profile.course!)?.name ?? profile.course!;
      if (courseLabel.isNotEmpty) {
        out.add(ProfileTag(icon: '🎓', label: courseLabel));
      }
    }
    for (final interest in profile.interests) {
      out.add(ProfileTag(icon: emojiForInterest(interest), label: interest));
    }
    return out;
  }
}

class _ProfileTagsStrip extends StatelessWidget {
  const _ProfileTagsStrip({
    required this.row1Tags,
    required this.row2Tags,
  });

  final List<ProfileTag> row1Tags;
  final List<ProfileTag> row2Tags;

  static double _measureRowWidth(
    List<ProfileTag> tags,
    TextScaler textScaler,
    TextDirection textDirection,
  ) {
    if (tags.isEmpty) return 0;
    final labelStyle = MeetifyyFonts.interStyle(
      size: 13,
      height: 1.1,
      weight: FontWeight.w500,
    );
    final iconStyle = MeetifyyFonts.interStyle(size: 13.5, height: 1.1);
    var total = 0.0;
    for (var i = 0; i < tags.length; i++) {
      if (i > 0) total += 7;
      final iconPainter = TextPainter(
        text: TextSpan(text: tags[i].icon, style: iconStyle),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      final labelPainter = TextPainter(
        text: TextSpan(text: tags[i].label, style: labelStyle),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout(maxWidth: 260);
      // Horizontal padding (12 * 2) + border (1 * 2) + icon-label gap (6)
      total += 26 + iconPainter.width + labelPainter.width;
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth;
        final available = (viewportWidth - 32).clamp(0.0, double.infinity);
        final w1 = _measureRowWidth(row1Tags, textScaler, textDirection);
        final w2 = _measureRowWidth(row2Tags, textScaler, textDirection);
        final widest = w1 > w2 ? w1 : w2;
        final overflows = widest > available;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: available),
            child: Column(
              crossAxisAlignment: overflows
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                _ProfileTagRow(tags: row1Tags),
                if (row2Tags.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  _ProfileTagRow(tags: row2Tags),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ProfileTagRow extends StatelessWidget {
  const _ProfileTagRow({required this.tags});

  final List<ProfileTag> tags;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tags.length; i++) ...[
          if (i > 0) const SizedBox(width: 7),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: BorderRadius.circular(Radii.full),
              border: Border.all(color: colors.border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tags[i].icon,
                    style: MeetifyyFonts.interStyle(size: 13.5, height: 1.1),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      tags[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 13,
                        height: 1.1,
                        weight: FontWeight.w500,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _StatCounter extends StatelessWidget {
  const _StatCounter({
    required this.value,
    required this.label,
    required this.compact,
    this.onTap,
  });

  final int value;
  final String label;
  final bool compact;
  final VoidCallback? onTap;

  static String _grouped(int n) {
    final digits = n.abs().toString();
    final buf = StringBuffer(n < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _grouped(value),
            style: MeetifyyFonts.changaStyle(
              size: compact ? 25 : 27,
              weight: FontWeight.w800,
              height: 1.0,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: MeetifyyFonts.interStyle(
              size: compact ? 13 : 13.8,
              weight: FontWeight.w600,
              height: 1.1,
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return content;
    return Pressable(
      onTap: onTap,
      semanticLabel: '$value $label',
      child: content,
    );
  }
}

class _ProfileNoticeCard extends StatelessWidget {
  const _ProfileNoticeCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconPathData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.borderLight),
        boxShadow: Shadows.sm(colors),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeetifyyIcon(
              icon,
              size: 40,
              strokeWidth: 1.6,
              color: colors.textMuted,
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 16,
                weight: FontWeight.w600,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14,
                height: 1.4,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfilePostSkeletonCard extends StatelessWidget {
  const _ProfilePostSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Skeleton.circle(size: 38),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Skeleton.text(width: constraints.maxWidth * 0.36, height: 13),
                      const SizedBox(height: 6),
                      Skeleton.text(width: constraints.maxWidth * 0.24, height: 10),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Skeleton.text(width: constraints.maxWidth * 0.92, height: 13),
              const SizedBox(height: 8),
              Skeleton.text(width: constraints.maxWidth * 0.65, height: 13),
              const SizedBox(height: 14),
              const Skeleton(height: 120, radius: 14),
            ],
          ),
        ),
      ),
    );
  }
}
