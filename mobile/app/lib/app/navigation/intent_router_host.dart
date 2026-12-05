import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../core/config/app_config.dart';
import '../../core/navigation/app_intent.dart';
import '../../core/navigation/deep_link_platform.dart';
import '../../core/push/push_controller.dart';
import '../../core/push/push_platform.dart';
import '../../core/realtime/realtime_service.dart';
import '../../core/session/introduction_due.dart';
import '../../core/session/session_controller.dart';
import '../../features/feed/feed.dart';
import '../../features/instant_match/instant_match.dart';
import '../../features/messages/messages.dart';
import '../../features/notifications/notifications.dart';
import '../../features/posts/posts.dart';
import '../../shared/banner/banner_controller.dart';
import '../router/transitions/meetifyy_page.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// App-level coordinator wiring:
/// - Push notification taps (cold start + warm) and Android App Links (`app.meetifyy/deep_links`)
/// - Push permission prompt (`1500 ms`), token sync (`4000 ms`), token rotation, and lifecycle refresh
/// - Realtime `NotificationBanner` alerts & notifications list sync (`notification:new`,
///   `notification:updated`, `notification:cancelled`, `invitation:new`, `invitation:updated`,
///   `message:new`) with suppression for muted/active chats
/// - Auto-dismissing matching `NotificationBanner` rows when navigating to their target route
class IntentRouterHost extends ConsumerStatefulWidget {
  const IntentRouterHost({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<IntentRouterHost> createState() => _IntentRouterHostState();
}

class _IntentRouterHostState extends ConsumerState<IntentRouterHost> {
  StreamSubscription<Map<String, Object?>>? _tapSub;
  StreamSubscription<String>? _linkSub;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<SocketEvent>? _socketEventsSub;
  StreamSubscription<SocketLifecycle>? _socketLifecycleSub;
  AppLifecycleListener? _lifecycle;

  Timer? _firstPromptTimer;
  Timer? _idlePrefetchTimer;
  Timer? _syncTimer;
  RealtimeService? _boundRealtime;
  String? _activeUserId;
  bool _connectedBefore = false;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_onRouteChanged);
    _lifecycle = AppLifecycleListener(onResume: _onResume);

    final pushPlatform = ref.read(pushPlatformProvider);
    _tapSub = pushPlatform.notificationTaps.listen(_handlePushTap);
    _tokenSub = pushPlatform.tokenRefreshes.listen(_handleTokenRefresh);
    unawaited(_drainInitialPushTap(pushPlatform));

    final linkPlatform = ref.read(deepLinkPlatformProvider);
    _linkSub = linkPlatform.links.listen(_handleDeepLinkUrl);
    unawaited(_drainInitialDeepLink(linkPlatform));
  }

  @override
  void didUpdateWidget(IntentRouterHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.router, widget.router)) {
      oldWidget.router.routerDelegate.removeListener(_onRouteChanged);
      widget.router.routerDelegate.addListener(_onRouteChanged);
    }
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRouteChanged);
    _lifecycle?.dispose();
    _cancelTimers();
    unawaited(_tapSub?.cancel() ?? Future<void>.value());
    unawaited(_linkSub?.cancel() ?? Future<void>.value());
    unawaited(_tokenSub?.cancel() ?? Future<void>.value());
    unawaited(_socketEventsSub?.cancel() ?? Future<void>.value());
    unawaited(_socketLifecycleSub?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  void _cancelTimers() {
    _firstPromptTimer?.cancel();
    _firstPromptTimer = null;
    _idlePrefetchTimer?.cancel();
    _idlePrefetchTimer = null;
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Set<String> _allowedHosts() {
    try {
      final host = ref.read(appConfigProvider).siteUrl.host.trim().toLowerCase();
      if (host.isNotEmpty) return {host};
    } on Object {
      // Fallback when appConfigProvider is unmounted in isolated tests.
    }
    return const {'dev.meetifyy.app', 'meetifyy.app'};
  }

  Future<void> _drainInitialPushTap(PushPlatform platform) async {
    final initial = await platform.takeInitialTap();
    if (mounted && initial != null) _handlePushTap(initial);
  }

  Future<void> _drainInitialDeepLink(DeepLinkPlatform platform) async {
    final initial = await platform.takeInitialLink();
    if (mounted && initial != null) _handleDeepLinkUrl(initial);
  }

  void _handlePushTap(Map<String, Object?> payload) {
    final intent = parseIntent(payload);
    if (intent == null || !mounted) return;
    widget.router.go(intentToRoute(intent));
    if (intent is InstantMatchIntent) _openInstantMatchSoon();
  }

  /// After the route change lands, so the sheet opens over Home.
  void _openInstantMatchSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(instantMatchProvider.notifier).openSheet();
    });
  }

  void _handleDeepLinkUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !mounted) return;
    final intent = parseDeepLinkUri(uri, allowedHosts: _allowedHosts());
    if (intent == null) return;
    widget.router.go(intentToRoute(intent));
  }

  void _handleTokenRefresh(String token) {
    if (!mounted || _activeUserId == null) return;
    unawaited(
      ref.read(pushControllerProvider.notifier).syncIfEnabled(forcedToken: token),
    );
  }

  void _onResume() {
    if (!mounted || _activeUserId == null) return;
    // Refreshes the status itself.
    unawaited(ref.read(pushControllerProvider.notifier).syncIfEnabled());
  }

  void _onRouteChanged() {
    if (!mounted) return;
    final path = widget.router.routerDelegate.currentConfiguration.uri.path;
    if (path.isEmpty) return;
    ref.read(bannerControllerProvider.notifier).dismissForPath(path);
  }

  void _onUserChanged(String? nextUserId) {
    if (nextUserId == _activeUserId) return;
    _activeUserId = nextUserId;
    _cancelTimers();
    if (nextUserId == null || nextUserId.isEmpty) {
      if (ref.read(bannerControllerProvider.exists)) {
        ref.read(bannerControllerProvider.notifier).clear();
      }
      return;
    }

    _firstPromptTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || _activeUserId != nextUserId) return;
      unawaited(ref.read(pushControllerProvider.notifier).maybePromptFirstSignIn());
    });
    _idlePrefetchTimer = Timer(const Duration(milliseconds: 3000), () {
      if (!mounted || _activeUserId != nextUserId) return;
      unawaited(ref.read(notificationsControllerProvider.notifier).loadInitial());
    });
    _syncTimer = Timer(const Duration(milliseconds: 4000), () {
      if (!mounted || _activeUserId != nextUserId) return;
      unawaited(ref.read(pushControllerProvider.notifier).syncIfEnabled());
    });
  }

  void _bindRealtime(RealtimeService? realtime) {
    if (identical(realtime, _boundRealtime)) return;
    _boundRealtime = realtime;
    unawaited(_socketEventsSub?.cancel() ?? Future<void>.value());
    unawaited(_socketLifecycleSub?.cancel() ?? Future<void>.value());
    _connectedBefore = realtime?.connected ?? false;
    if (realtime == null) return;

    _socketEventsSub = realtime.events.listen(_onSocketEvent);
    _socketLifecycleSub = realtime.lifecycle
        .where((e) => e is SocketConnected)
        .listen((_) {
      if (_connectedBefore && mounted) {
        unawaited(ref.read(notificationsControllerProvider.notifier).refreshAll());
      }
      _connectedBefore = true;
    });
  }

  void _onSocketEvent(SocketEvent event) {
    if (!mounted) return;
    final notifCtrl = ref.read(notificationsControllerProvider.notifier);
    switch (event.name) {
      case 'notification:new':
        notifCtrl.onNotificationNew(event.data);
        _maybeShowNotificationBanner(event.data);
      case 'notification:updated':
        notifCtrl.onNotificationUpdated(event.data);
      case 'notification:cancelled':
        notifCtrl.onNotificationCancelled(event.data);
      case 'invitation:new' || 'invitation:updated':
        notifCtrl.onInvitationChanged();
      case 'domainEvent':
        final evMap = JsonReader.mapOrNull(event.data);
        final evName = evMap?['type']?.toString();
        if (evName == 'invitation:new' || evName == 'invitation:updated') {
          notifCtrl.onInvitationChanged();
        }
        _removeDeletedPosts(evName, JsonReader.mapOrNull(evMap?['data']));
      case 'message:new':
        _maybeShowMessageBanner(event.data);
      case 'instant_match:alert':
        _maybeShowInstantMatchAlert(event.data);
    }
  }

  /// A post deleted elsewhere leaves every open list and the saved feed, and so
  /// do the posts of a deleted community.
  void _removeDeletedPosts(String? type, Map<String, Object?>? data) {
    final posts = ref.read(postCacheControllerProvider);
    final postId = data?['postId']?.toString() ?? '';
    final communityId = data?['communityId']?.toString() ?? '';
    if (type == 'post.deleted' && postId.isNotEmpty) {
      unawaited(posts.markDeleted(postId));
    } else if (type == 'community.deleted' && communityId.isNotEmpty) {
      for (final id in ref.read(homeFeedProvider).postIds) {
        if (ref.read(postEntityProvider(id))?.communityId == communityId) {
          unawaited(posts.markDeleted(id));
        }
      }
    }
  }

  /// "Aarav is looking for an Instant Match!" while the app is open. The
  /// server already checked preferences, blocks and that this person is not
  /// searching; this only skips it when Instant Match is already on screen
  /// or they are searching or answering a match themselves.
  void _maybeShowInstantMatchAlert(Object? payload) {
    final map = JsonReader.mapOrNull(payload);
    if (map == null) return;
    final text = JsonReader.stringOrNull(map, 'text')?.trim();
    if (text == null || text.isEmpty) return;
    final im = ref.read(instantMatchProvider);
    if (im.sheetOpen || im.isSearching || im.isResponding) return;
    final searcher = JsonReader.mapOrNull(map['searcher']);
    final who = searcher == null ? 'college' : (JsonReader.stringOrNull(searcher, 'username') ?? 'someone');
    final id = 'im-alert:$who:${map['searchStartedAt']}';
    ref.read(bannerControllerProvider.notifier).notify(
          BannerItem(
            id: id,
            key: id,
            groupKey: 'im-alert',
            variant: BannerVariant.person,
            avatar: searcher == null ? null : JsonReader.stringOrNull(searcher, 'avatar'),
            title: 'Instant Match',
            body: text,
            priority: BannerPriority.important,
            onOpen: () => ref.read(instantMatchProvider.notifier).openSheet(),
          ),
        );
  }

  void _maybeShowNotificationBanner(Object? payload) {
    final map = JsonReader.mapOrNull(payload);
    if (map == null) return;
    final AppNotification notif;
    try {
      notif = AppNotification.fromJson(map);
    } on FormatException {
      return;
    }
    if (notif.type == 'MESSAGE') return;

    final meta = notif.metadata;
    final selfId = _activeUserId;
    final actorId = (notif.actorId ??
            notif.actor?.id ??
            meta['actorId']?.toString() ??
            '')
        .trim();
    if (selfId != null && selfId.isNotEmpty && actorId == selfId) return;
    if (selfId != null &&
        selfId.isNotEmpty &&
        notif.recipientId.isNotEmpty &&
        notif.recipientId != selfId) {
      return;
    }

    final convId =
        (meta['conversationId'] ?? (notif.entityType == 'MESSAGE' ? notif.entityId : null))
            ?.toString()
            .trim();
    if (convId != null && convId.isNotEmpty) {
      final alertState =
          lookupConversationAlertState(ref.read(conversationsProvider), convId);
      if (alertState.summary?.muted == true) return;
    }

    String? metaStr(String key) {
      final v = meta[key]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final moderation = isModerationNotification(notif);
    final rawActorUsername = notif.actor?.username.trim();
    final actorName = moderation
        ? (metaStr('communityName') ?? 'Moderation')
        : ((rawActorUsername != null && rawActorUsername.isNotEmpty)
            ? rawActorUsername
            : (notif.actor?.shownName ??
                metaStr('actorUsername') ??
                metaStr('actorDisplayName') ??
                metaStr('actorName') ??
                'Someone'));
    final isJoinOrInvite =
        isActivityJoinNotification(notif) || notif.type == 'ACTIVITY_INVITE';
    final target = notificationTargetPath(notif);
    void openTarget() {
      unawaited(widget.router.openPage<void>(target ?? '/notifications', effect: PageEffect.none));
    }

    if (isJoinOrInvite) {
      final rawTitle = notif.title?.trim();
      final genericTitle = rawTitle == null ||
          rawTitle.isEmpty ||
          rawTitle.toLowerCase() == 'activity invitation' ||
          rawTitle.toLowerCase() == 'activity invite';
      final actTitle = metaStr('activityName') ??
          metaStr('activityTitle') ??
          metaStr('title') ??
          (genericTitle ? 'Activity' : rawTitle);
      final body = notif.type == 'ACTIVITY_INVITE'
          ? '$actorName invited you to join.'
          : '$actorName joined the activity.';
      ref.read(bannerControllerProvider.notifier).notify(
            BannerItem(
              id: 'notification:${notif.id}',
              key: 'notification:${notif.id}',
              variant: BannerVariant.activity,
              avatar: metaStr('coverImage') ?? metaStr('activityImage'),
              title: actTitle,
              body: body,
              activityDate: metaStr('activityDate') ?? metaStr('startDate'),
              priority: notif.type == 'ACTIVITY_INVITE'
                  ? BannerPriority.important
                  : BannerPriority.normal,
              relevantPath: target,
              onOpen: openTarget,
            ),
          );
      return;
    }

    final actionBody = notificationActionText(notif, actorName: actorName);
    ref.read(bannerControllerProvider.notifier).notify(
          BannerItem(
            id: 'notification:${notif.id}',
            key: 'notification:${notif.id}',
            variant: BannerVariant.person,
            avatar: moderation
                ? metaStr('communityAvatar')
                : (notif.actor?.avatar ?? metaStr('actorAvatar')),
            title: moderation ? actorName : (notif.actor?.shownName ?? actorName),
            body: actionBody,
            priority: BannerPriority.normal,
            relevantPath: target,
            onOpen: openTarget,
          ),
        );
  }

  void _maybeShowMessageBanner(Object? payload) {
    final map = JsonReader.mapOrNull(payload);
    if (map == null) return;
    final msgRaw = JsonReader.mapOrNull(map['message']) ?? map;
    final isInstant = JsonReader.boolOr(msgRaw, 'isInstantMatch', false) ||
        JsonReader.boolOr(map, 'isInstantMatch', false) ||
        JsonReader.stringOrNull(msgRaw, 'chatType')?.toLowerCase() == 'instant' ||
        JsonReader.stringOrNull(map, 'chatType')?.toLowerCase() == 'instant';
    if (isInstant) {
      final senderId = (JsonReader.stringOrNull(msgRaw, 'senderId') ?? '').trim();
      final selfId = _activeUserId;
      final isSelf = (selfId != null && selfId.isNotEmpty && senderId == selfId) ||
          JsonReader.stringOrNull(msgRaw, 'from') == 'me';
      final alertFlag = map['alert'] ?? msgRaw['alert'];
      if (!isSelf &&
          alertFlag != false &&
          !ref.read(instantMatchProvider).chatOverlayOpen) {
        final senderObj = JsonReader.mapOrNull(msgRaw['sender']);
        final actorName = (JsonReader.stringOrNull(msgRaw, 'senderName') ??
                (senderObj == null
                    ? null
                    : JsonReader.stringOrNull(senderObj, 'displayName') ??
                        JsonReader.stringOrNull(senderObj, 'username')) ??
                'Your match')
            .trim();
        final avatar = JsonReader.stringOrNull(msgRaw, 'senderAvatar') ??
            (senderObj == null ? null : JsonReader.stringOrNull(senderObj, 'avatar'));
        final text = (JsonReader.stringOrNull(msgRaw, 'text') ?? '').trim();
        final convId = (JsonReader.stringOrNull(msgRaw, 'conversationId') ??
                JsonReader.stringOrNull(map, 'conversationId') ??
                '')
            .trim();
        final msgId = JsonReader.stringOrNull(msgRaw, 'id');
        final itemId = msgId != null && msgId.isNotEmpty
            ? 'message:$msgId'
            : 'instant:${DateTime.now().millisecondsSinceEpoch}';
        final groupKey = convId.isNotEmpty ? 'instant:$convId' : 'instant:chat';
        ref.read(bannerControllerProvider.notifier).notify(
              BannerItem(
                id: itemId,
                key: itemId,
                groupKey: groupKey,
                variant: BannerVariant.person,
                title: actorName.isNotEmpty ? actorName : 'Your match',
                body: text.isNotEmpty ? text : 'New message',
                avatar: avatar,
                priority: BannerPriority.message,
                onOpen: () =>
                    ref.read(instantMatchProvider.notifier).openMatchChat(),
              ),
            );
      }
      return;
    }

    final convId = (JsonReader.stringOrNull(msgRaw, 'conversationId') ??
            JsonReader.stringOrNull(map, 'conversationId') ??
            JsonReader.stringOrNull(msgRaw, 'publicId') ??
            JsonReader.stringOrNull(msgRaw, 'internalId') ??
            JsonReader.stringOrNull(map, 'publicId') ??
            JsonReader.stringOrNull(map, 'internalId') ??
            '')
        .trim();
    if (convId.isEmpty) return;

    final senderId = (JsonReader.stringOrNull(msgRaw, 'senderId') ?? '').trim();
    final selfId = _activeUserId;
    if ((selfId != null && selfId.isNotEmpty && senderId == selfId) ||
        JsonReader.stringOrNull(msgRaw, 'from') == 'me') {
      return;
    }

    final currentPath = widget.router.routerDelegate.currentConfiguration.uri.path;
    final alertState =
        lookupConversationAlertState(ref.read(conversationsProvider), convId);
    final summary = alertState.summary;

    final matchesRoute = (currentPath.startsWith('/messages/') ||
            currentPath.startsWith('/inbox/')) &&
        (currentPath.contains(convId) ||
            (summary != null &&
                (currentPath.contains(summary.id) ||
                    (summary.publicId.isNotEmpty &&
                        currentPath.contains(summary.publicId)) ||
                    (summary.internalId.isNotEmpty &&
                        currentPath.contains(summary.internalId)))));
    if (alertState.isOpen || matchesRoute) return;

    final alertFlag = map['alert'] ?? msgRaw['alert'];
    if (alertFlag == false || (alertFlag == null && summary?.muted == true)) {
      return;
    }

    final isGroup = summary?.isGroup ??
        (JsonReader.boolOr(msgRaw, 'isGroup', false) ||
            JsonReader.boolOr(map, 'isGroup', false));
    final senderObj = JsonReader.mapOrNull(msgRaw['sender']);
    final actorName = (JsonReader.stringOrNull(msgRaw, 'senderName') ??
            JsonReader.stringOrNull(senderObj ?? const {}, 'displayName') ??
            JsonReader.stringOrNull(senderObj ?? const {}, 'username') ??
            summary?.targetUser?.shownName ??
            'Message')
        .trim();
    final actorAvatar = JsonReader.stringOrNull(msgRaw, 'senderAvatar') ??
        JsonReader.stringOrNull(senderObj ?? const {}, 'avatar') ??
        summary?.targetUser?.avatar;
    final groupName = (JsonReader.stringOrNull(msgRaw, 'groupName') ??
            (summary != null && summary.name.isNotEmpty ? summary.name : null) ??
            'Group')
        .trim();
    final groupAvatar =
        JsonReader.stringOrNull(msgRaw, 'groupAvatar') ?? summary?.avatar;
    final isSystem = JsonReader.boolOr(msgRaw, 'isSystem', false) ||
        JsonReader.stringOrNull(msgRaw, 'type') == 'SYSTEM';

    final rawText = (JsonReader.stringOrNull(msgRaw, 'text') ?? '').trim();
    final mediaType =
        (JsonReader.stringOrNull(msgRaw, 'mediaType') ?? '').toLowerCase();
    final snippet = rawText.isNotEmpty
        ? rawText
        : (mediaType == 'video'
            ? 'Sent a video'
            : (mediaType == 'voice' || mediaType == 'audio'
                ? 'Voice message'
                : (JsonReader.stringOrNull(msgRaw, 'mediaUrl') != null
                    ? 'Sent a photo'
                    : (msgRaw['inviteData'] != null
                        ? 'Shared an attachment'
                        : 'Sent a message'))));

    final msgId = (JsonReader.stringOrNull(msgRaw, 'id') ??
            JsonReader.stringOrNull(msgRaw, 'clientId') ??
            '${convId}_${DateTime.now().microsecondsSinceEpoch}')
        .trim();
    final targetPath = '/messages/${Uri.encodeComponent(convId)}';

    ref.read(bannerControllerProvider.notifier).notify(
          BannerItem(
            id: 'message:$msgId',
            key: 'message:$msgId',
            groupKey: 'conversation:$convId',
            variant: BannerVariant.person,
            isGroup: isGroup,
            avatar: isGroup ? (groupAvatar ?? actorAvatar) : actorAvatar,
            title: isGroup ? groupName : actorName,
            actor: (isGroup && !isSystem) ? actorName : null,
            body: snippet,
            priority: BannerPriority.message,
            relevantPath: targetPath,
            onOpen: () => unawaited(widget.router.openPage<void>(targetPath, effect: PageEffect.none)),
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    // Nothing asks for notifications or shows one during the introduction.
    final introducing = ref.watch(introductionDueProvider.select((due) => due > 0));
    final userId = introducing ? null : ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final realtime = userId != null ? ref.watch(realtimeProvider) : null;
    if (userId != _activeUserId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onUserChanged(userId);
      });
    }
    _bindRealtime(realtime);
    return widget.child;
  }
}
