import 'dart:async';
import 'dart:math' as math;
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
import '../../messages/messages.dart';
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
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final usernameChanged = oldWidget.username != widget.username;
    final tabChanged = oldWidget.initialListTab != widget.initialListTab;
    if (usernameChanged || tabChanged) {
      _openedInitialList = false;
    }
    if (usernameChanged) {
      _scrollOffset.value = 0;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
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
      unawaited(_openInitialListAndClearQuery(profile, tab));
    });
  }

  Future<void> _openInitialListAndClearQuery(
    UserProfile profile,
    UserListTab tab,
  ) async {
    await showUserListSheet(
      context: context,
      profileUsername: profile.username,
      initialTab: tab,
      profileUser: profile,
    );
    if (!mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final currentUri = router.routeInformationProvider.value.uri;
    if (!currentUri.queryParameters.containsKey('tab')) return;
    final nextParams = Map<String, String>.of(currentUri.queryParameters)
      ..remove('tab');
    final cleanUri = nextParams.isEmpty
        ? Uri(
            path: currentUri.path,
            fragment: currentUri.fragment.isEmpty ? null : currentUri.fragment,
          )
        : currentUri.replace(queryParameters: nextParams);
    unawaited(router.replace<void>(cleanUri.toString()));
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

    // A failure that is not the server's 4xx (a 5xx, a timeout, a bad answer)
    // is not "this user does not exist": say it failed and offer Try Again.
    // The website shows "not found" for both.
    if (!state.notFound && fetchedProfile == null && state.error != null) {
      return ColoredBox(
        color: colors.bgMain,
        child: Center(
          child: ErrorState(
            message: "We couldn't load this profile.",
            onRetry: () => unawaited(notifier.refresh()),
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
            // The web merges the signed-in user under the profile
            // (`{...authUser, ...profileUser}`): an affiliation in the
            // profile decides, else the session's (the profile endpoint
            // sends none), else a collegeId on either.
            hasVerifiedCollege: fetchedProfile.hasAffiliationField
                ? fetchedProfile.hasVerifiedCollege
                : authUser.hasCampusAffiliationField
                    ? authUser.campusAffiliation?.isActive == true
                    : (fetchedProfile.collegeId ?? authUser.collegeId) != null,
            collegeName: fetchedProfile.collegeName ?? authUser.collegeName,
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

    final padding = MediaQuery.paddingOf(context);
    final topInset = viewPadding.top;
    const headerBarH = 56.0;
    final headerHeight = (topInset + headerBarH).roundToDouble();
    final coverHeight = ((screenW / 3) + topInset).roundToDouble();
    final avatarSize = screenW <= 480 ? 80.0 : 96.0;
    final avatarOuterSize = avatarSize + 8;
    final avatarOverlap = avatarOuterSize / 2;
    final boxPinAt = math.max(1.0, coverHeight - headerHeight);
    // NavChrome injects `MediaQuery.padding.bottom = BottomNav.heightFor(inset)`
    // on both `/profile` (tab root) and `/profile/:username` (`PageChrome`), so
    // deriving clearance from `max(padding.bottom, viewPadding.bottom) + 24`
    // ensures posts NEVER sit behind the bottom navbar on any profile route.
    final bottomClearance = math.max(padding.bottom, viewPadding.bottom) + 24.0;

    final postsCount = effectiveProfile.stats?.posts ?? state.posts.length;
    final followersCount = effectiveProfile.stats?.followers ?? 0;
    final followingCount = effectiveProfile.stats?.following ?? 0;

    final onCoverColor =
        coverIsVisual ? const Color(0xFFFFFFFF) : colors.textMain;
    final onCoverSub = coverIsVisual
        ? const Color.fromRGBO(255, 255, 255, 0.80)
        : colors.textMuted;

    // Single cover artwork (and its hoisted blurred twin for visual covers)
    // reused inside the collapsing cover layer so scrolling never rebuilds
    // `CoverImage` or re-runs `ImageFilter.blur` per frame.
    final sharpCover = CoverImage(
      cover: shownCover,
      previewBytes: state.pendingCoverBytes,
    );
    final blurredCover = coverIsVisual
        ? RepaintBoundary(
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
          )
        : null;

    return ColoredBox(
      color: colors.bgMain,
      child: ClipRect(
        child: AppPullToRefresh(
          controller: _pullController,
          surface: PullSurface.canvas,
          topOffset: topInset + 10,
          onRefresh: () => notifier.refresh(initial: false),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // ── Scrollable Profile Card & Lazy Posts ──
              CustomScrollView(
                controller: _scrollController,
                clipBehavior: Clip.none,
                physics: const AlwaysScrollableScrollPhysics(),
                scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 1 logical px shorter than `coverHeight` so the info
                        // card's `bgWhite` top edge always sits underneath the
                        // cover's bottom edge — eliminating any fractional-DPR
                        // or pull-to-refresh black seam line.
                        SizedBox(height: math.max(0.0, coverHeight - 1.0)),

                        // ── Profile Info Card ──
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.bgWhite,
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(24),
                            ),
                            boxShadow: Shadows.sm(colors),
                          ),
                          child: Padding(
                            padding: EdgeInsets.only(
                              top: avatarOverlap + 9,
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
                                // Display Name + Rep Badge + @username fade out
                                // 1:1 as the pinned cover header title fades in.
                                ValueListenableBuilder<double>(
                                  valueListenable: _scrollOffset,
                                  builder: (context, offset, child) {
                                    final scroll = math.max(0.0, offset);
                                    final nameProgress = ((scroll - boxPinAt) /
                                            math.max(1.0, avatarOverlap + 16))
                                        .clamp(0.0, 1.0);
                                    return Opacity(
                                      key: const ValueKey('profile-card-identity'),
                                      opacity: (1.0 - nameProgress).clamp(0.0, 1.0),
                                      child: child,
                                    );
                                  },
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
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
                                    ],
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
                                            openDirectMessage(
                                              context,
                                              ref,
                                              targetUserId: effectiveProfile.id,
                                              targetProfile: effectiveProfile,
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
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),

                  // ── Posts Section (lazily built via SliverList.builder) ──
                  if (isHidden)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        8 + viewPadding.left,
                        0,
                        8 + viewPadding.right,
                        bottomClearance,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _ProfileNoticeCard(
                          icon: MeetifyyIcons.lock,
                          title: 'This Account is Private',
                          subtitle: effectiveProfile.followRequested
                              ? 'Your follow request is pending.'
                              : 'Follow this account to see their posts and updates.',
                        ),
                      ),
                    )
                  else if (state.loadingPosts && online)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        8 + viewPadding.left,
                        0,
                        8 + viewPadding.right,
                        bottomClearance,
                      ),
                      sliver: const SliverToBoxAdapter(
                        child: Column(
                          children: [
                            _ProfilePostSkeletonCard(),
                            SizedBox(height: 8),
                            _ProfilePostSkeletonCard(),
                          ],
                        ),
                      ),
                    )
                  else if (state.posts.isEmpty && !online)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        8 + viewPadding.left,
                        0,
                        8 + viewPadding.right,
                        bottomClearance,
                      ),
                      sliver: const SliverToBoxAdapter(
                        child: OfflineState(
                          title: "You're offline",
                          message:
                              'Posts will load when you are back online.',
                        ),
                      ),
                    )
                  else if (state.posts.isEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        8 + viewPadding.left,
                        0,
                        8 + viewPadding.right,
                        bottomClearance,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _ProfileNoticeCard(
                          icon: MeetifyyIcons.pencil,
                          title: 'No posts yet',
                          subtitle: isOwnProfile
                              ? "You haven't posted anything yet."
                              : "This user hasn't shared anything yet.",
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        8 + viewPadding.left,
                        0,
                        8 + viewPadding.right,
                        bottomClearance,
                      ),
                      sliver: SliverList.builder(
                        itemCount: state.posts.length +
                            (state.loadingMorePosts ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index >= state.posts.length) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Center(child: MeetifyySpinner(size: 18)),
                            );
                          }
                          final post = state.posts[index];
                          final card = PostCard(
                            key: ValueKey(post.id),
                            post: post,
                            onDeleted: () => notifier.removePost(post.id),
                          );
                          if (index == 0) return card;
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: card,
                          );
                        },
                      ),
                    ),
                ],
              ),

              // ── Single Collapsing Cover (becomes the pinned header on scroll) ──
              // There is intentionally NO separate header background layer:
              // - At rest (`scroll == 0`), this cover fills [0, coverHeight].
              // - Pulling down zooms it upward about its bottom edge so the top
              //   edge stays locked to y = 0 while RefreshRing floats above it.
              // - Scrolling down shrinks it 1:1 to [headerHeight] while
              //   smoothly blurring visual covers (or keeping the clean default
              //   cover surface with a subtle bottom hairline on pin).
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _scrollOffset,
                    _pullController.pullDistance,
                  ]),
                  child: sharpCover,
                  builder: (context, coverChild) {
                    final scroll = math.max(0.0, _scrollOffset.value);
                    final pull = _pullController.pullDistance.value
                        .clamp(0.0, PullMetrics.maxPull);
                    final visibleCoverHeight =
                        math.max(headerHeight, coverHeight - scroll);
                    // +2 px headroom prevents any sub-pixel gap above y = 0 at
                    // fractional DPRs while stretching during pull-to-refresh.
                    final scale = pull > 0 && visibleCoverHeight > 0
                        ? (visibleCoverHeight + pull + 2.0) / visibleCoverHeight
                        : 1.0;

                    // Smoothstep blur over [0, boxPinAt]: crisp at rest,
                    // progressively blurred during scroll, fully blurred once
                    // pinned as the header (or blurred proportionally on pull).
                    final blurT = (scroll / boxPinAt).clamp(0.0, 1.0);
                    final scrollBlur = blurT * blurT * (3.0 - 2.0 * blurT);
                    final pullBlur =
                        (pull / PullMetrics.maxPull).clamp(0.0, 1.0);
                    final blurOpacity = math.max(scrollBlur, pullBlur);

                    // Cover artwork pans up 1:1 while unpinned, then stays pinned.
                    final artworkShiftY = -math.min(scroll, boxPinAt);

                    // Edit-cover pencil fades out well before reaching the header.
                    final editCoverExit =
                        (scroll / math.max(1.0, boxPinAt * 0.65))
                            .clamp(0.0, 1.0);

                    return SizedBox(
                      key: const ValueKey('profile-cover-container'),
                      height: visibleCoverHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        children: [
                          IgnorePointer(
                            child: Transform.scale(
                              scale: scale,
                              alignment: Alignment.bottomCenter,
                              child: ClipRect(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Positioned(
                                      top: artworkShiftY,
                                      left: 0,
                                      right: 0,
                                      height: coverHeight,
                                      child: coverChild!,
                                    ),
                                    if (coverIsVisual &&
                                        blurredCover != null &&
                                        blurOpacity > 0.005)
                                      Opacity(
                                        key: const ValueKey(
                                          'profile-cover-blur',
                                        ),
                                        opacity: blurOpacity,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            Positioned(
                                              top: artworkShiftY,
                                              left: 0,
                                              right: 0,
                                              height: coverHeight,
                                              child: blurredCover,
                                            ),
                                            if (scrollBlur > 0.005)
                                              ColoredBox(
                                                color: Color.fromRGBO(
                                                  0,
                                                  0,
                                                  0,
                                                  0.24 * scrollBlur,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (state.coverUploadProgress != null)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 3,
                              child: IgnorePointer(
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
                            ),
                          if (isOwnProfile)
                            Positioned(
                              right: 12 + viewPadding.right,
                              bottom: 10,
                              child: IgnorePointer(
                                ignoring: editCoverExit >= 0.4,
                                child: Opacity(
                                  opacity:
                                      (1.0 - editCoverExit).clamp(0.0, 1.0),
                                  child: MeetifyyTheme(
                                    data: MeetifyyThemeData.dark,
                                    child: Pressable(
                                      onTap: () => unawaited(
                                        _openCoverEditor(
                                          notifier,
                                          state,
                                          effectiveProfile,
                                        ),
                                      ),
                                      semanticLabel: 'Edit cover',
                                      child: const GlassSurface(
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
                                              color: Color(0xFFFFFFFF),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),

              // ── Overlapping Profile Avatar (shrinks & smoothly hides right before cover pins) ──
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _scrollOffset,
                  builder: (context, offset, child) {
                    final scroll = math.max(0.0, offset);
                    final avatarStart = boxPinAt * 0.12;
                    final avatarEnd =
                        math.max(avatarStart + 1.0, boxPinAt * 0.96);
                    final t =
                        ((scroll - avatarStart) / (avatarEnd - avatarStart))
                            .clamp(0.0, 1.0);
                    // Scale shrinks toward bottomCenter so the avatar's top edge
                    // never crosses into the pinned header bar before vanishing.
                    final avatarScale =
                        1.0 - 0.45 * Curves.easeInOut.transform(t);
                    final avatarOpacity =
                        (1.0 - Curves.easeIn.transform(t)).clamp(0.0, 1.0);
                    final currentTop = (coverHeight - avatarOverlap) - scroll;

                    return Transform.translate(
                      offset: Offset(0, currentTop),
                      child: IgnorePointer(
                        ignoring: avatarOpacity < 0.15,
                        child: Opacity(
                          key: const ValueKey('profile-avatar-collapse'),
                          opacity: avatarOpacity,
                          child: Transform.scale(
                            scale: avatarScale,
                            alignment: Alignment.bottomCenter,
                            child: child,
                          ),
                        ),
                      ),
                    );
                  },
                  child: Center(
                  child: SizedBox(
                    width: avatarOuterSize,
                    height: avatarOuterSize,
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        IgnorePointer(
                          child: DecoratedBox(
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
                        ),
                        if (isOwnProfile)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: MeetifyyTheme(
                              data: MeetifyyThemeData.dark,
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
                                          : const MeetifyyIcon(
                                              MeetifyyIcons.pencil,
                                              size: 13.5,
                                              strokeWidth: 2.3,
                                              color: Color(0xFFFFFFFF),
                                            ),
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
              ),

              // ── Header Controls & Handover Title (sits directly over the single cover) ──
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: headerHeight,
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _scrollOffset,
                    _pullController.pullDistance,
                  ]),
                  builder: (context, _) {
                    final scroll = math.max(0.0, _scrollOffset.value);
                    final pull = _pullController.pullDistance.value
                        .clamp(0.0, PullMetrics.maxPull);
                    final titleOpacity = ((scroll - boxPinAt) /
                            math.max(1.0, avatarOverlap + 16))
                        .clamp(0.0, 1.0);
                    final isPinned = scroll >= boxPinAt - 1.0;

                    return Transform.translate(
                      offset: Offset(0, -pull),
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: topInset,
                          left: 12 + viewPadding.left,
                          right: 12 + viewPadding.right,
                        ),
                        child: Row(
                          children: [
                            MeetifyyTheme(
                              data: MeetifyyThemeData.dark,
                              child: Pressable(
                                onTap: _goBack,
                                semanticLabel: 'Go back',
                                child: const GlassSurface(
                                  shape: GlassShape.circle,
                                  tone: GlassTone.translucent,
                                  child: SizedBox(
                                    width: 36,
                                    height: 36,
                                    child: Center(
                                      child: MeetifyyIcon(
                                        MeetifyyIcons.chevronLeft,
                                        size: 20,
                                        color: Color(0xFFFFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: GestureDetector(
                                behavior: isPinned
                                    ? HitTestBehavior.opaque
                                    : HitTestBehavior.translucent,
                                onTap: isPinned
                                    ? () {
                                        if (_scrollController.hasClients) {
                                          unawaited(
                                            _scrollController.animateTo(
                                              0,
                                              duration: const Duration(
                                                milliseconds: 300,
                                              ),
                                              curve: Curves.easeOutCubic,
                                            ),
                                          );
                                        }
                                      }
                                    : null,
                                child: IgnorePointer(
                                  ignoring: !isPinned,
                                  child: Opacity(
                                    key: const ValueKey('profile-header-title'),
                                    opacity: titleOpacity,
                                    child: Transform.translate(
                                      offset: Offset(0, (1 - titleOpacity) * 6),
                                      // The pinned bar's title is capped at
                                      // 1.5x, as Android caps app-bar titles:
                                      // the bar's height is fixed, and the
                                      // full name is on the page (D-099).
                                      child: MediaQuery.withClampedTextScaling(
                                        maxScaleFactor: 1.5,
                                        child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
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
                                      )),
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
                              builder: (context, menu) => MeetifyyTheme(
                                data: MeetifyyThemeData.dark,
                                child: Pressable(
                                  onTap: menu.toggle,
                                  semanticLabel: 'More options',
                                  child: const GlassSurface(
                                    shape: GlassShape.circle,
                                    tone: GlassTone.translucent,
                                    child: SizedBox(
                                      width: 36,
                                      height: 36,
                                      child: Center(
                                        child: MeetifyyIcon(
                                          MeetifyyIcons.moreVertical,
                                          size: 19,
                                          color: Color(0xFFFFFFFF),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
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
