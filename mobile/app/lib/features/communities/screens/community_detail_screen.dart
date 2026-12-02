import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/system_ui/system_bars.dart';
import '../../../shared/gates/verification_gate.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../posts/posts.dart';
import '../application/community_detail_controller.dart';
import '../application/join_controller.dart';
import '../domain/community_meta.dart';
import '../sheets/community_admin_sheet.dart';
import '../sheets/community_members_sheet.dart';
import '../sheets/moderation_sheets.dart';
import '../widgets/community_avatar.dart';
import '../widgets/community_skeletons.dart';
import 'community_about_page.dart';
import '../../../shared/icons/menu_lines_icon.dart';

/// `/communities/:id` (`CommunityView.jsx`):
/// Single collapsing cover header with smoothstep blur & pull-zoom, mobile
/// hero card linking to [CommunityAboutPage], Mute / Leave centered sheets,
/// Private & Ineligible gates, scoped [PostComposer], and community posts feed.
class CommunityDetailScreen extends ConsumerStatefulWidget {
  const CommunityDetailScreen({super.key, required this.communityId});

  final String communityId;

  @override
  ConsumerState<CommunityDetailScreen> createState() =>
      _CommunityDetailScreenState();
}

class _CommunityDetailScreenState extends ConsumerState<CommunityDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  final PullToRefreshController _pullController = PullToRefreshController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0);
  final PostComposerFocusController _composerFocus =
      PostComposerFocusController();

  bool _hasReported = false;
  bool _redirectedToCampus = false;
  String? _shownNoticeKey;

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
    _composerFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (_scrollOffset.value != pos.pixels) {
      _scrollOffset.value = pos.pixels;
    }
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      unawaited(
        ref
            .read(communityDetailProvider(widget.communityId).notifier)
            .loadMorePosts(),
      );
    }
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.communities);
    }
  }

  /// True while the About page is open, so a second tap (or a link on the page
  /// back to itself) cannot stack another copy: Back would be needed once per
  /// copy.
  bool _aboutOpen = false;

  Future<void> _openAbout(CommunityDetail comm) async {
    if (_aboutOpen) return;
    _aboutOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MeetifyyPage<void>(
          effect: PageEffect.slide,
          name: 'community_about_${comm.id}',
          child: CommunityAboutPage(
            communityId: comm.id,
            initialCommunity: comm,
          ),
        ).createRoute(context),
      );
    } finally {
      _aboutOpen = false;
    }
  }

  Future<void> _openMuteSheet(CommunityDetailController ctrl) async {
    await showDragSheet<void>(
      context: context,
      centered: true,
      handle: false,
      dismissible: true,
      semanticLabel: 'Mute this community',
      style: const DragSheetStyle(
        dialogWidth: 380,
        dialogPadding: EdgeInsets.fromLTRB(20, 20, 20, 20),
      ),
      builder: (sheetCtx) => Consumer(
        builder: (context, sheetRef, _) {
          final colors = context.colors;
          final muted = sheetRef
              .watch(communityDetailProvider(widget.communityId))
              .muted;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  MeetifyyIcon(
                    MeetifyyIcons.notificationOff,
                    size: 20,
                    color: colors.primaryInk,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Mute this community?',
                      style: MeetifyyFonts.interStyle(
                        size: 16.5,
                        weight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                  Pressable(
                    onTap: () => Navigator.of(sheetCtx).pop(),
                    semanticLabel: 'Close',
                    child: SizedBox.square(
                      dimension: 30,
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.x,
                          size: 18,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      "We'll stop showing posts from this community in your Home feed and recommendations.",
                      style: MeetifyyFonts.interStyle(
                        size: 13.8,
                        height: 1.45,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  _SwitchPill(
                    value: muted,
                    semanticLabel: 'Mute community notifications',
                    onChanged: () => unawaited(ctrl.toggleMute()),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openLeaveSheet(CommunityDetail comm) async {
    final confirmed = await showDragSheet<bool>(
      context: context,
      centered: true,
      handle: false,
      dismissible: true,
      semanticLabel: 'Leave this community',
      style: const DragSheetStyle(
        dialogWidth: 380,
        dialogPadding: EdgeInsets.fromLTRB(20, 20, 20, 20),
      ),
      builder: (sheetCtx) {
        final colors = sheetCtx.colors;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                MeetifyyIcon(
                  MeetifyyIcons.logOut,
                  size: 20,
                  color: colors.danger,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Leave this community?',
                    style: MeetifyyFonts.interStyle(
                      size: 16.5,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                ),
                Pressable(
                  onTap: () => Navigator.of(sheetCtx).pop(false),
                  semanticLabel: 'Close',
                  child: SizedBox.square(
                    dimension: 30,
                    child: Center(
                      child: MeetifyyIcon(
                        MeetifyyIcons.x,
                        size: 18,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              comm.isPrivate
                  ? 'You\'ll lose access to "${comm.name}" and its posts. You\'ll need to request to join again to come back.'
                  : 'You\'ll stop seeing posts from "${comm.name}" in your Home feed. You can rejoin any time.',
              style: MeetifyyFonts.interStyle(
                size: 13.8,
                height: 1.45,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: ActionButton(
                    tone: ActionButtonTone.secondary,
                    label: 'Stay',
                    semanticLabel: 'Stay',
                    onPressed: () => Navigator.of(sheetCtx).pop(false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ActionButton(
                    tone: ActionButtonTone.danger,
                    label: 'Leave',
                    semanticLabel: 'Leave',
                    onPressed: () => Navigator.of(sheetCtx).pop(true),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (confirmed == true && mounted) {
      ref
          .read(communityJoinControllerProvider.notifier)
          .toggleJoin(comm.toSummary());
    }
  }

  void _handleJoinAction(CommunityDetail comm) {
    final summary = comm.toSummary();
    if (comm.isJoined) {
      unawaited(_openLeaveSheet(comm));
      return;
    }
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    final joinCtrl = ref.read(communityJoinControllerProvider.notifier);
    if (comm.isPrivate) {
      unawaited(joinCtrl.requestToJoin(summary));
    } else {
      joinCtrl.toggleJoin(summary);
    }
  }

  Future<void> _openReport(CommunityDetail comm) async {
    final submitted = await showReportSheet(
      context: context,
      targetType: ReportTargetType.community,
      targetId: comm.id,
      targetTitle: comm.name,
      targetSnippet: comm.description,
    );
    if (submitted == true && mounted) {
      setState(() => _hasReported = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final online = ref.watch(onlineProvider);
    final authUser = ref.watch(sessionControllerProvider.select((s) => s.user));
    final state = ref.watch(communityDetailProvider(widget.communityId));
    final ctrl = ref.read(communityDetailProvider(widget.communityId).notifier);
    final pendingJoinIds = ref.watch(communityJoinControllerProvider);
    final comm = state.community;

    if (comm == null && !online && !state.notFound) {
      return SystemBarsRegion(
        child: ColoredBox(
          color: colors.bgMain,
          child: OfflineScreen(
            message: 'Connect to the internet to see this community.',
            onBack: _goBack,
          ),
        ),
      );
    }

    if (state.loadingCommunity && comm == null) {
      return const SystemBarsRegion(child: CommunityDetailSkeleton());
    }

    if (state.notFound || (comm == null && state.error == null)) {
      return SystemBarsRegion(
        child: ColoredBox(
          color: colors.bgMain,
          child: NotFoundState(
            kind: NotFoundKind.community,
            actionLabel: 'Go back',
            onAction: _goBack,
          ),
        ),
      );
    }

    if (comm == null && state.error != null) {
      return SystemBarsRegion(
        child: ColoredBox(
          color: colors.bgMain,
          child: Center(
            child: ErrorState(
              onRetry: () => unawaited(ctrl.loadInitial(background: false)),
            ),
          ),
        ),
      );
    }

    final activeComm = comm!;
    if (activeComm.isUniversity) {
      if (!_redirectedToCampus) {
        _redirectedToCampus = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) GoRouter.of(context).go(Routes.campus);
        });
      }
      return SystemBarsRegion(
        child: ColoredBox(color: colors.bgMain),
      );
    }

    final modNotice = activeComm.moderatorNotice;
    final noticeKey = modNotice == null
        ? null
        : '${activeComm.id}:${activeComm.userRole ?? 'MOD'}:${modNotice.permissions.join(',')}';
    if (modNotice != null &&
        noticeKey != null &&
        !state.noticeDismissed &&
        _shownNoticeKey != noticeKey) {
      _shownNoticeKey = noticeKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          showModeratorWelcomeSheet(
            context,
            communityName: activeComm.name,
            permissions: modNotice.permissions,
            onAcknowledge: () => unawaited(ctrl.acknowledgeModeratorNotice()),
          ),
        );
      });
    }

    final isOwner = (authUser != null && activeComm.ownerId == authUser.id) ||
        activeComm.userRole == 'OWNER';
    final isMod = !isOwner && activeComm.userRole == 'MODERATOR';
    final joined = isOwner || activeComm.isJoined;
    final requesting = pendingJoinIds.contains(activeComm.id);

    final screenW = MediaQuery.sizeOf(context).width;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final padding = MediaQuery.paddingOf(context);
    final topInset = viewPadding.top;
    const headerBarH = 56.0;
    final headerHeight = (topInset + headerBarH).roundToDouble();
    final coverHeight =
        ((screenW * 0.15).clamp(100.0, 155.0) + topInset).roundToDouble();
    final boxPinAt = math.max(1.0, coverHeight - headerHeight);
    final bottomClearance = math.max(padding.bottom, viewPadding.bottom) + 24.0;

    final loader = ref.watch(mediaLoaderProvider);
    final coverSources = loader.communityCoverSources(activeComm.coverImage);
    final hasCoverImage = coverSources.isNotEmpty;

    final sharpCover = _CommunityCoverSurface(
      colors: colors,
      coverRef: activeComm.coverImage,
      coverSources: coverSources,
      loader: loader,
    );
    final blurredCover = hasCoverImage
        ? RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 16,
                sigmaY: 16,
                tileMode: ui.TileMode.clamp,
              ),
              child: sharpCover,
            ),
          )
        : null;

    final onCoverColor =
        hasCoverImage ? const Color(0xFFFFFFFF) : colors.textMain;
    final onCoverSub = hasCoverImage
        ? const Color.fromRGBO(255, 255, 255, 0.88)
        : colors.textMuted;

    final rawDesc = activeComm.description;
    final summaryDesc = rawDesc == null ? '' : toSummaryText(rawDesc);

    return SystemBarsRegion(
      dark: hasCoverImage ? true : null,
      child: ColoredBox(
        color: colors.bgMain,
        child: ClipRect(
          child: AppPullToRefresh(
            controller: _pullController,
            surface: PullSurface.canvas,
            topOffset: topInset + 10,
            onRefresh: () => ctrl.loadInitial(background: false),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                CustomScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(height: math.max(0.0, coverHeight - 1.0)),
                          // Same as the profile's info box: rounded bottom
                          // corners and its soft shadow instead of a hairline.
                          Container(
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(24),
                              ),
                              boxShadow: Shadows.sm(colors),
                            ),
                            padding: EdgeInsets.fromLTRB(
                              12 + viewPadding.left,
                              8,
                              12 + viewPadding.right,
                              24,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                          Radii.communityAvatar(56) + 2,
                                        ),
                                        border: Border.all(
                                          color: colors.bgWhite,
                                          width: 2,
                                        ),
                                      ),
                                      child: CommunityAvatar(
                                        community: activeComm.toSummary(),
                                        size: 56,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                    child: Pressable(
                                      onTap: () => _openAbout(activeComm),
                                      semanticLabel:
                                          'About ${activeComm.name}',
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  activeComm.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: MeetifyyFonts
                                                      .interStyle(
                                                    size: 18.4,
                                                    weight: FontWeight.w800,
                                                    height: 1.2,
                                                    color: colors.textMain,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              MeetifyyIcon(
                                                MeetifyyIcons.chevronRight,
                                                size: 15,
                                                strokeWidth: 2.5,
                                                color: colors.textMuted,
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            formatMemberCount(
                                              activeComm.memberCount,
                                            ),
                                            style: MeetifyyFonts.interStyle(
                                              size: 11.5,
                                              color: colors.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (summaryDesc.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  summaryDesc,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeetifyyFonts.interStyle(
                                    size: 12.8,
                                    height: 1.4,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  if (joined) ...[
                                    Pressable(
                                      onTap: () =>
                                          unawaited(_openMuteSheet(ctrl)),
                                      semanticLabel: state.muted
                                          ? 'Unmute community'
                                          : 'Mute community',
                                      child: Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: colors.border,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: Center(
                                          child: MeetifyyIcon(
                                            state.muted
                                                ? MeetifyyIcons.notificationOff
                                                : MeetifyyIcons.notificationOn,
                                            size: 18,
                                            color: colors.textMain,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(
                                    child: _HeroJoinButton(
                                      isOwner: isOwner,
                                      joined: joined,
                                      isPrivate: activeComm.isPrivate,
                                      isEligible: activeComm.isEligibleToJoin,
                                      hasPendingRequest:
                                          activeComm.hasPendingRequest,
                                      requesting: requesting,
                                      onTap: () =>
                                          _handleJoinAction(activeComm),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            14 + viewPadding.left,
                            18,
                            14 + viewPadding.right,
                            10,
                          ),
                          child: Text(
                            'Posts',
                            style: MeetifyyFonts.interStyle(
                              size: 18,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                        if (!activeComm.canViewPosts)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              8 + viewPadding.left,
                              0,
                              8 + viewPadding.right,
                              bottomClearance,
                            ),
                            child: activeComm.isEligibleToJoin == false
                                ? _IneligibleCard(
                                    collegeName: activeComm.college?.name,
                                  )
                                : _PrivateGateCard(
                                    hasPending: activeComm.hasPendingRequest,
                                    busy: requesting,
                                    onRequest: () =>
                                        _handleJoinAction(activeComm),
                                  ),
                          )
                        else if (joined &&
                            (activeComm.allowMemberPosts || isOwner))
                          Padding(
                            // 8 px to the first post, the same gap the posts
                            // keep between them (as on the Home feed).
                            padding: EdgeInsets.fromLTRB(
                              8 + viewPadding.left,
                              0,
                              8 + viewPadding.right,
                              8,
                            ),
                            child: VerificationGate(
                              message:
                                  'Verify your account to post in communities.',
                              child: PostComposer(
                                communityId: widget.communityId,
                                focusController: _composerFocus,
                                onCreatedPost: ctrl.prependCreatedPost,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (activeComm.canViewPosts)
                    _buildPostsSliver(
                      colors,
                      online,
                      state,
                      ctrl,
                      joined,
                      joined && (activeComm.allowMemberPosts || isOwner),
                      activeComm,
                      viewPadding,
                      bottomClearance,
                    ),
                ],
              ),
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
                    final visibleH =
                        math.max(headerHeight, coverHeight - scroll);
                    final scale = pull > 0 && visibleH > 0
                        ? (visibleH + pull + 2.0) / visibleH
                        : 1.0;
                    final blurT = (scroll / boxPinAt).clamp(0.0, 1.0);
                    final scrollBlur = blurT * blurT * (3.0 - 2.0 * blurT);
                    final pullBlur =
                        (pull / PullMetrics.maxPull).clamp(0.0, 1.0);
                    final blurOpacity = math.max(scrollBlur, pullBlur);
                    final shiftY = -math.min(scroll, boxPinAt);

                    return SizedBox(
                      height: visibleH,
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
                                      top: shiftY,
                                      left: 0,
                                      right: 0,
                                      height: coverHeight,
                                      child: coverChild!,
                                    ),
                                    if (hasCoverImage &&
                                        blurredCover != null &&
                                        blurOpacity > 0.005)
                                      Opacity(
                                        opacity: blurOpacity,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            Positioned(
                                              top: shiftY,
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
                        ],
                      ),
                    );
                  },
                ),
              ),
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
                    final titleOpacity =
                        ((scroll - boxPinAt) / 40.0).clamp(0.0, 1.0);
                    final isPinned = scroll >= boxPinAt - 1.0;

                    final backButton = Pressable(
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
                    );
                    final menuAnchor = PopoverMenuAnchor(
                      semanticLabel: 'Community options',
                      menuChildren: [
                        PopoverMenuItem(
                          label: 'Share',
                          icon: MeetifyyIcons.share,
                          onSelected: () => unawaited(
                            showShareCommunitySheet(
                              context: context,
                              community: activeComm.toSummary(),
                            ),
                          ),
                        ),
                        PopoverMenuItem(
                          label: 'Members',
                          icon: MeetifyyIcons.users,
                          onSelected: () => unawaited(
                            showCommunityMembersSheet(
                              context,
                              communityId: activeComm.id,
                            ),
                          ),
                        ),
                        if (isOwner)
                          PopoverMenuItem(
                            label: 'Settings',
                            icon: MeetifyyIcons.settings,
                            onSelected: () => unawaited(
                              showCommunityAdminSheet(
                                context,
                                communityId: activeComm.id,
                              ),
                            ),
                          )
                        else if (isMod && activeComm.isPrivate)
                          PopoverMenuItem(
                            label: 'Join requests',
                            icon: MeetifyyIcons.userPlus,
                            onSelected: () => unawaited(
                              showCommunityAdminSheet(
                                context,
                                communityId: activeComm.id,
                                initialTab: CommunityAdminTab.requests,
                              ),
                            ),
                          ),
                        if (!isOwner)
                          PopoverMenuItem(
                            label: _hasReported ? 'Reported' : 'Report',
                            icon: MeetifyyIcons.flag,
                            enabled: !_hasReported,
                            onSelected: () => unawaited(_openReport(activeComm)),
                          ),
                      ],
                      builder: (context, menu) {
                        final menuButton = Pressable(
                          onTap: menu.toggle,
                          semanticLabel: 'Community options',
                          child: GlassSurface(
                            shape: GlassShape.circle,
                            tone: GlassTone.translucent,
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: Center(
                                child: MeetifyyIcon(
                                  menuLinesIcon,
                                  size: 20,
                                  color: onCoverColor,
                                ),
                              ),
                            ),
                          ),
                        );
                        return hasCoverImage
                            ? MeetifyyTheme(
                                data: MeetifyyThemeData.dark,
                                child: menuButton,
                              )
                            : menuButton;
                      },
                    );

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
                            if (hasCoverImage)
                              MeetifyyTheme(
                                data: MeetifyyThemeData.dark,
                                child: backButton,
                              )
                            else
                              backButton,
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
                                  child: Transform.translate(
                                    offset: Offset(
                                      0,
                                      6.0 * (1.0 - titleOpacity),
                                    ),
                                    child: Opacity(
                                      opacity: titleOpacity,
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            activeComm.name,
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
                                            formatMemberCount(
                                              activeComm.memberCount,
                                            ),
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
                            ),
                            const SizedBox(width: 10),
                            menuAnchor,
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
    ),
    );
  }

  Widget _buildPostsSliver(
    MeetifyyColors colors,
    bool online,
    CommunityDetailState state,
    CommunityDetailController ctrl,
    bool joined,
    bool canPost,
    CommunityDetail comm,
    EdgeInsets viewPadding,
    double bottomClearance,
  ) {
    if (state.posts.isEmpty && state.loadingPosts && !online) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(
          8 + viewPadding.left,
          0,
          8 + viewPadding.right,
          bottomClearance,
        ),
        sliver: const SliverToBoxAdapter(
          child: OfflineState(
            message: 'Connect to the internet to see the posts.',
          ),
        ),
      );
    }

    if (state.posts.isEmpty && state.loadingPosts) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(
          8 + viewPadding.left,
          0,
          8 + viewPadding.right,
          bottomClearance,
        ),
        sliver: const SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PostPreviewSkeleton(),
              SizedBox(height: 10),
              PostPreviewSkeleton(),
            ],
          ),
        ),
      );
    }

    if (state.posts.isEmpty && state.postsError != null) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(
          8 + viewPadding.left,
          0,
          8 + viewPadding.right,
          bottomClearance,
        ),
        sliver: SliverToBoxAdapter(
          child: ErrorState(
            message: 'Could not load posts.',
            onRetry: () => unawaited(ctrl.loadInitial(background: false)),
          ),
        ),
      );
    }

    if (state.posts.isEmpty) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(
          8 + viewPadding.left,
          0,
          8 + viewPadding.right,
          bottomClearance,
        ),
        sliver: SliverToBoxAdapter(
          child: CustomPaint(
            painter: _DashedRRectPainter(
              color: colors.border,
              radius: Radii.lg,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
              decoration: BoxDecoration(
                color: colors.bgWhite.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(Radii.lg),
              ),
              child: Column(
                children: [
                  Pressable(
                    enabled: canPost || !joined,
                    onTap: canPost
                        ? _composerFocus.requestFocus
                        : () => _handleJoinAction(comm),
                    semanticLabel: canPost ? 'Create Post' : 'Join to Post',
                    child: Text(
                      comm.trending ? '🚀' : '💭',
                      style: const TextStyle(fontSize: 51, height: 1.0),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'This community is waiting for its first post',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(
                      size: 16.5,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Share an update, photo, event, or question to get everyone talking.',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(
                      size: 13.8,
                      height: 1.45,
                      color: colors.textMuted,
                    ),
                  ),
                  if (canPost) ...[
                    const SizedBox(height: 16),
                    Pressable(
                      onTap: _composerFocus.requestFocus,
                      semanticLabel: 'Create Post',
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Create Post',
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ] else if (!joined) ...[
                    const SizedBox(height: 16),
                    Pressable(
                      onTap: () => _handleJoinAction(comm),
                      semanticLabel: 'Join to Post',
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Join to Post',
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        8 + viewPadding.left,
        0,
        8 + viewPadding.right,
        bottomClearance,
      ),
      sliver: SliverList.builder(
        itemCount: state.posts.length + (state.loadingMorePosts ? 1 : 0),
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
            hideCommunityTag: true,
            onDeleted: () => ctrl.removePost(post.id),
          );
          if (index == 0) return card;
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: card,
          );
        },
      ),
    );
  }
}

class _CommunityCoverSurface extends StatelessWidget {
  const _CommunityCoverSurface({
    required this.colors,
    required this.coverRef,
    required this.coverSources,
    required this.loader,
  });

  final MeetifyyColors colors;
  final String? coverRef;
  final List<MediaSource> coverSources;
  final MediaLoader loader;

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors.isDark
              ? const [Color(0xFF1F2433), Color(0xFF141824)]
              : const [
                  Color(0xFFEEF2FF),
                  Color(0xFFE0E7FF),
                  Color(0xFFF1F5F9),
                ],
        ),
      ),
    );
    if (coverRef == null || coverSources.isEmpty) return fallback;
    return Stack(
      fit: StackFit.expand,
      children: [
        fallback,
        Image(
          image: MediaImage(
            ref: coverRef!,
            variant: 'communityCover',
            sources: coverSources,
            loader: loader,
          ),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          frameBuilder: (_, child, frame, wasSync) {
            if (wasSync || frame != null) return child;
            return Stack(
              fit: StackFit.expand,
              children: [
                const Skeleton(
                  width: double.infinity,
                  height: double.infinity,
                  radius: 0,
                ),
                child,
              ],
            );
          },
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _HeroJoinButton extends StatelessWidget {
  const _HeroJoinButton({
    required this.isOwner,
    required this.joined,
    required this.isPrivate,
    required this.isEligible,
    required this.hasPendingRequest,
    required this.requesting,
    required this.onTap,
  });

  final bool isOwner;
  final bool joined;
  final bool isPrivate;
  final bool isEligible;
  final bool hasPendingRequest;
  final bool requesting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final String label;
    if (isOwner) {
      label = 'Owner';
    } else if (joined) {
      label = 'Joined';
    } else if (!isEligible) {
      label = 'Ineligible';
    } else if (hasPendingRequest) {
      label = 'Requested';
    } else if (isPrivate) {
      label = requesting ? 'Sending…' : 'Request to Join';
    } else {
      label = 'Join';
    }

    final outlined = isOwner || joined || !isEligible || hasPendingRequest;
    final enabled = !isOwner && isEligible && !hasPendingRequest && !requesting;

    return Pressable(
      enabled: enabled,
      onTap: onTap,
      semanticLabel: label,
      child: Opacity(
        opacity: (!isEligible || hasPendingRequest || requesting) ? 0.78 : 1.0,
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            color: outlined ? const Color(0x00000000) : colors.textMain,
            borderRadius: BorderRadius.circular(100),
            border: outlined
                ? Border.all(color: colors.border, width: 1.5)
                : null,
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (requesting) ...[
                MeetifyySpinner(
                  size: 14,
                  color: outlined ? colors.textMain : colors.bgMain,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: MeetifyyFonts.interStyle(
                  size: 14.4,
                  weight: FontWeight.w600,
                  color: outlined ? colors.textMain : colors.bgMain,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IneligibleCard extends StatelessWidget {
  const _IneligibleCard({this.collegeName});

  final String? collegeName;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.danger.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: MeetifyyIcon(
                MeetifyyIcons.ban,
                size: 26,
                color: colors.danger,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            "You're not eligible to join this community.",
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 17,
              weight: FontWeight.w700,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'This community is limited to people with a verified ${collegeName?.isNotEmpty == true ? collegeName : 'college'} email.',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 14,
              height: 1.5,
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _PrivateGateCard extends StatelessWidget {
  const _PrivateGateCard({
    required this.hasPending,
    required this.busy,
    required this.onRequest,
  });

  final bool hasPending;
  final bool busy;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: MeetifyyIcon(
                MeetifyyIcons.lock,
                size: 26,
                color: colors.primaryInk,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'This Community is Private',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 17.5,
              weight: FontWeight.w700,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Only approved members can view posts and join this community. Send a request to get access.',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 14,
              height: 1.5,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 18),
          Pressable(
            enabled: !hasPending && !busy,
            onTap: onRequest,
            semanticLabel: hasPending ? 'Requested' : 'Request to Join',
            child: Opacity(
              opacity: hasPending || busy ? 0.72 : 1.0,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy) ...[
                      const MeetifyySpinner(
                        size: 14,
                        color: Color(0xFFFFFFFF),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      hasPending
                          ? 'Requested'
                          : (busy ? 'Sending…' : 'Request to Join'),
                      style: MeetifyyFonts.interStyle(
                        size: 14.2,
                        weight: FontWeight.w600,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.radius,
  });

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashLen = 6.0;
    const gapLen = 4.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      color != oldDelegate.color || radius != oldDelegate.radius;
}

class _SwitchPill extends StatelessWidget {
  const _SwitchPill({
    required this.value,
    required this.semanticLabel,
    required this.onChanged,
  });

  final bool value;
  final String semanticLabel;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onChanged,
      semanticLabel: semanticLabel,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        width: 46,
        height: 26,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? colors.primary : colors.border,
          borderRadius: BorderRadius.circular(999),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 20,
            height: 20,
            decoration: const BoxDecoration(
              color: Color(0xFFFFFFFF),
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}
