import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../../posts/posts.dart';
import 'explore_communities_controller.dart';
import 'my_communities.dart';

const String _mutedCommunitiesKey = 'meetify_muted_communities';
const int communityPostsPageSize = 15;

/// Container-scoped registry of actively mounted `communityDetailProvider` IDs
/// so `CommunityJoinController` avoids instantiating unmounted detail providers
/// without calling Riverpod 3's deprecated `Ref.exists`.
final mountedCommunityDetailsProvider = Provider<Set<String>>((_) => <String>{});

final moderatorPermissionsProvider =
    FutureProvider<List<ModeratorPermission>>((ref) async {
  return ref.read(apiProvider).communities.getModeratorPermissions();
});

@immutable
class CommunityDetailState {
  const CommunityDetailState({
    this.community,
    this.posts = const <Post>[],
    this.postsNextCursor,
    this.loadingCommunity = false,
    this.loadingPosts = false,
    this.loadingMorePosts = false,
    this.hasFetchedPosts = false,
    this.notFound = false,
    this.error,
    this.postsError,
    this.muted = false,
    this.noticeDismissed = false,
    this.joinRequests = const <CommunityJoinRequest>[],
    this.loadingRequests = false,
    this.hasLoadedRequests = false,
    this.requestsError,
    this.busyRequestIds = const <String>{},
    this.removingMemberIds = const <String>{},
    this.promotingMemberIds = const <String>{},
    this.updatingDetails = false,
    this.deletingCommunity = false,
  });

  final CommunityDetail? community;
  final List<Post> posts;
  final String? postsNextCursor;
  final bool loadingCommunity;
  final bool loadingPosts;
  final bool loadingMorePosts;
  final bool hasFetchedPosts;
  final bool notFound;
  final Object? error;
  final Object? postsError;
  final bool muted;
  final bool noticeDismissed;
  final List<CommunityJoinRequest> joinRequests;
  final bool loadingRequests;
  final bool hasLoadedRequests;
  final Object? requestsError;
  final Set<String> busyRequestIds;
  final Set<String> removingMemberIds;
  final Set<String> promotingMemberIds;
  final bool updatingDetails;
  final bool deletingCommunity;

  bool get hasMorePosts =>
      postsNextCursor != null && postsNextCursor!.isNotEmpty;

  CommunityDetailState copyWith({
    CommunityDetail? community,
    bool clearCommunity = false,
    List<Post>? posts,
    String? postsNextCursor,
    bool clearPostsNextCursor = false,
    bool? loadingCommunity,
    bool? loadingPosts,
    bool? loadingMorePosts,
    bool? hasFetchedPosts,
    bool? notFound,
    Object? error,
    bool clearError = false,
    Object? postsError,
    bool clearPostsError = false,
    bool? muted,
    bool? noticeDismissed,
    List<CommunityJoinRequest>? joinRequests,
    bool? loadingRequests,
    bool? hasLoadedRequests,
    Object? requestsError,
    bool clearRequestsError = false,
    Set<String>? busyRequestIds,
    Set<String>? removingMemberIds,
    Set<String>? promotingMemberIds,
    bool? updatingDetails,
    bool? deletingCommunity,
  }) =>
      CommunityDetailState(
        community: clearCommunity ? null : (community ?? this.community),
        posts: posts ?? this.posts,
        postsNextCursor: clearPostsNextCursor
            ? null
            : (postsNextCursor ?? this.postsNextCursor),
        loadingCommunity: loadingCommunity ?? this.loadingCommunity,
        loadingPosts: loadingPosts ?? this.loadingPosts,
        loadingMorePosts: loadingMorePosts ?? this.loadingMorePosts,
        hasFetchedPosts: hasFetchedPosts ?? this.hasFetchedPosts,
        notFound: notFound ?? this.notFound,
        error: clearError ? null : (error ?? this.error),
        postsError: clearPostsError ? null : (postsError ?? this.postsError),
        muted: muted ?? this.muted,
        noticeDismissed: noticeDismissed ?? this.noticeDismissed,
        joinRequests: joinRequests ?? this.joinRequests,
        loadingRequests: loadingRequests ?? this.loadingRequests,
        hasLoadedRequests: hasLoadedRequests ?? this.hasLoadedRequests,
        requestsError:
            clearRequestsError ? null : (requestsError ?? this.requestsError),
        busyRequestIds: busyRequestIds ?? this.busyRequestIds,
        removingMemberIds: removingMemberIds ?? this.removingMemberIds,
        promotingMemberIds: promotingMemberIds ?? this.promotingMemberIds,
        updatingDetails: updatingDetails ?? this.updatingDetails,
        deletingCommunity: deletingCommunity ?? this.deletingCommunity,
      );
}

final communityDetailProvider = NotifierProvider.autoDispose
    .family<CommunityDetailController, CommunityDetailState, String>(
  CommunityDetailController.new,
);

class CommunityDetailController extends Notifier<CommunityDetailState> {
  CommunityDetailController(this.communityId);

  final String communityId;
  StreamSubscription<SocketEvent>? _eventSub;
  StreamSubscription<SocketLifecycle>? _lifecycleSub;
  int _detailReq = 0;

  MeetifyyApi get _api => ref.read(apiProvider);
  RealtimeService? _realtime;

  @override
  CommunityDetailState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final cachedSummary = _findCachedSummary();
    final initialCommunity =
        cachedSummary == null ? null : CommunityDetail(cachedSummary.toJson());

    _realtime = ref.read(realtimeProvider);
    _attachRealtime();
    final mountedIds = ref.read(mountedCommunityDetailsProvider);
    mountedIds.add(communityId);

    ref.listen<Set<String>>(deletedPostIdsProvider, (_, deleted) {
      if (deleted.isEmpty || state.posts.isEmpty) return;
      final next = [
        for (final p in state.posts)
          if (!deleted.contains(p.id)) p,
      ];
      if (next.length != state.posts.length) {
        state = state.copyWith(posts: List.unmodifiable(next));
      }
    });

    ref.onDispose(() {
      mountedIds.remove(communityId);
      unawaited(_eventSub?.cancel());
      unawaited(_lifecycleSub?.cancel());
      if (_realtime?.connected == true) {
        _realtime?.emit('community:leave_room', [
          {'communityId': communityId},
        ]);
      }
    });

    unawaited(Future.microtask(_loadMuteFlag));
    unawaited(Future.microtask(() => loadInitial(background: false)));

    return CommunityDetailState(
      community: initialCommunity,
      loadingCommunity: initialCommunity == null,
      loadingPosts: true,
    );
  }

  final List<String> _seenEventKeys = <String>[];

  bool _markEventSeen(String? key) {
    if (key == null || key.isEmpty) return true;
    if (_seenEventKeys.contains(key)) return false;
    _seenEventKeys.add(key);
    if (_seenEventKeys.length > 100) {
      _seenEventKeys.removeAt(0);
    }
    return true;
  }

  CommunitySummary? _findCachedSummary() {
    // Seed from list caches only when offline so online private/ineligible
    // communities wait for getById instead of flashing stale `canViewPosts`.
    if (ref.read(onlineProvider)) return null;
    for (final c in ref.read(myCommunitiesProvider).communities) {
      if (c.id == communityId) return c;
    }
    for (final c in ref.read(exploreCommunitiesProvider).communities) {
      if (c.id == communityId) return c;
    }
    return null;
  }

  void _attachRealtime() {
    final rt = _realtime;
    if (rt == null) return;
    if (rt.connected) {
      rt.emit('community:join_room', [
        {'communityId': communityId},
      ]);
    }
    _lifecycleSub = rt.lifecycle.listen((event) {
      if (!ref.mounted) return;
      if (event is SocketConnected) {
        rt.emit('community:join_room', [
          {'communityId': communityId},
        ]);
      }
    });
    _eventSub = rt.events.listen(_onSocketEvent);
  }

  void _onSocketEvent(SocketEvent event) {
    if (!ref.mounted) return;
    final raw =
        event.data is Map ? event.data as Map : const <Object?, Object?>{};

    // Direct legacy event targeted only to the promoted user: never handle it
    // via `domainEvent`, which broadcasts to every member in the room.
    if (event.name == 'community:moderator_promoted') {
      final eventCid = (raw['communityId'] ?? raw['id'])?.toString();
      if (eventCid != null && eventCid != communityId) return;
      state = state.copyWith(noticeDismissed: false);
      unawaited(loadInitial(background: true));
      unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
      return;
    }

    if (event.name != 'domainEvent') return;
    final type = raw['type']?.toString();
    if (type == null || type.isEmpty || type == 'community:moderator_promoted') {
      return;
    }
    final data =
        raw['data'] is Map ? raw['data'] as Map : const <Object?, Object?>{};
    final eventCid = (data['communityId'] ?? data['id'])?.toString();
    if (eventCid != null && eventCid != communityId) return;

    final dedupeKey = '$type:${raw['timestamp'] ?? ''}:${eventCid ?? ''}:'
        '${data['postId'] ?? data['userId'] ?? data['newOwnerId'] ?? ''}';
    final meId = ref.read(sessionControllerProvider).user?.id;

    switch (type) {
      case 'community.deleted':
        if (!_markEventSeen(dedupeKey)) return;
        ref.read(myCommunitiesProvider.notifier).removeCommunity(communityId);
        ref
            .read(exploreCommunitiesProvider.notifier)
            .removeCommunity(communityId);
        state = state.copyWith(notFound: true, clearCommunity: true);
      case 'community.updated':
        final nested = data['community'] is Map ? data['community'] as Map : data;
        final patch = <String, Object?>{};
        for (final key in const [
          'name',
          'description',
          'avatarKey',
          'coverKey',
          'isPrivate',
        ]) {
          if (nested.containsKey(key)) patch[key] = nested[key];
        }
        if (patch.isNotEmpty) {
          if (patch.containsKey('avatarKey')) patch['avatar'] = patch['avatarKey'];
          if (patch.containsKey('coverKey')) {
            patch['coverImage'] = patch['coverKey'];
          }
          if (state.community != null) {
            state = state.copyWith(
              community: state.community!.mergePatch(patch),
            );
          }
          ref
              .read(myCommunitiesProvider.notifier)
              .patchCommunity(communityId, patch);
          ref
              .read(exploreCommunitiesProvider.notifier)
              .patchCommunity(communityId, patch);
        } else {
          unawaited(loadInitial(background: true));
        }
      case 'community.memberJoined' || 'community.memberLeft':
        final joinedEvent = type == 'community.memberJoined';
        final rawCount = data['memberCount'];
        final eventUserId = data['userId']?.toString();
        final nextCount =
            rawCount is num ? rawCount.toInt() : state.community?.memberCount;
        if (nextCount != null) {
          if (eventUserId != null && meId != null && eventUserId == meId) {
            final me = ref.read(sessionControllerProvider).user;
            applyMembershipPatch(
              isJoined: joinedEvent,
              memberCount: nextCount,
              canViewPosts:
                  (state.community?.isPrivate ?? false) ? joinedEvent : true,
              currentUser: me,
            );
            ref.read(myCommunitiesProvider.notifier).applyJoinLeave(
                  communityId,
                  joined: joinedEvent,
                  memberCount: nextCount,
                  seed: state.community?.toSummary(),
                );
            ref.read(exploreCommunitiesProvider.notifier).patchCommunity(
              communityId,
              {'isJoined': joinedEvent, 'memberCount': nextCount},
            );
          } else {
            if (state.community != null) {
              state = state.copyWith(
                community: state.community!.mergePatch({'memberCount': nextCount}),
              );
            }
            ref.read(myCommunitiesProvider.notifier).patchCommunity(
              communityId,
              {'memberCount': nextCount},
            );
            ref.read(exploreCommunitiesProvider.notifier).patchCommunity(
              communityId,
              {'memberCount': nextCount},
            );
          }
        }
      case 'community.roleUpdated':
        final targetId = (data['memberId'] ?? data['userId'])?.toString();
        final newRole = (data['newRole'] ?? data['role'])?.toString().toUpperCase();
        if (targetId != null && newRole != null) {
          _patchMemberRoleLocal(targetId, newRole);
        } else {
          unawaited(loadInitial(background: true));
        }
      case 'community.ownershipTransferred':
        if (!_markEventSeen(dedupeKey)) return;
        final newOwnerId = data['newOwnerId']?.toString();
        final cName = data['communityName']?.toString() ??
            state.community?.name ??
            'this community';
        if (newOwnerId != null && meId == newOwnerId) {
          ref.read(toastsProvider).success("You're now the owner of $cName");
        }
        unawaited(loadInitial(background: true));
        unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
        unawaited(ref.read(exploreCommunitiesProvider.notifier).refresh());
      case 'community.requestAccepted':
        final targetUserId = data['userId']?.toString();
        if (targetUserId != null && meId != null && targetUserId != meId) return;
        if (!_markEventSeen(dedupeKey)) return;
        final cName = data['communityName']?.toString() ??
            state.community?.name ??
            'this community';
        ref
            .read(toastsProvider)
            .success("You're in! Your request to join $cName was accepted");
        ref.read(exploreCommunitiesProvider.notifier).patchCommunity(
          communityId,
          {'isJoined': true, 'hasPendingRequest': false},
        );
        unawaited(loadInitial(background: true));
        unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
      case 'community.requestDeclined':
        final targetUserId = data['userId']?.toString();
        if (targetUserId != null && meId != null && targetUserId != meId) return;
        if (!_markEventSeen(dedupeKey)) return;
        final cName = data['communityName']?.toString() ??
            state.community?.name ??
            'this community';
        ref
            .read(toastsProvider)
            .notice('Your request to join $cName was declined');
        if (state.community != null) {
          state = state.copyWith(
            community: state.community!.mergePatch({'hasPendingRequest': false}),
          );
        }
        ref.read(exploreCommunitiesProvider.notifier).patchCommunity(
          communityId,
          {'hasPendingRequest': false},
        );
      case 'post.deleted':
        final postId = data['postId']?.toString();
        if (postId != null && postId.isNotEmpty) {
          removePost(postId);
        }
      case 'post.created':
        // Only the count moves (as on the web): the post itself is not
        // inserted from the event, which would skip the server's audience
        // rules (a blocked author). The list catches up on the next refresh.
        // This device's own posts were counted when they were published.
        final postId = data['postId']?.toString();
        final authorId = data['authorId']?.toString();
        final current = state.community;
        if (postId == null ||
            postId.isEmpty ||
            current == null ||
            (authorId != null && authorId == meId) ||
            state.posts.any((p) => p.id == postId) ||
            !_markEventSeen('post.created:$postId')) {
          return;
        }
        state = state.copyWith(
          community: current.mergePatch({
            '_count': {
              'members': current.memberCount,
              'posts': current.postsCount + 1,
            },
          }),
        );
    }
  }

  Future<void> _loadMuteFlag() async {
    try {
      final raw = await ref.read(localFlagsProvider).readString(_mutedCommunitiesKey);
      if (!ref.mounted || raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final isMuted = decoded.map((e) => e.toString()).contains(communityId);
        state = state.copyWith(muted: isMuted);
      }
    } on Object {
      // Non-fatal: mute falls back to unmuted.
    }
  }

  Future<void> toggleMute() async {
    final nextMuted = !state.muted;
    state = state.copyWith(muted: nextMuted);
    try {
      final flags = ref.read(localFlagsProvider);
      final raw = await flags.readString(_mutedCommunitiesKey);
      final list = <String>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          list.addAll(decoded.map((e) => e.toString()));
        }
      }
      if (nextMuted) {
        if (!list.contains(communityId)) list.add(communityId);
      } else {
        list.removeWhere((id) => id == communityId);
      }
      await flags.writeString(_mutedCommunitiesKey, jsonEncode(list));
    } on Object {
      // Keep in-memory mute toggle even if disk write fails.
    }
    ref
        .read(toastsProvider)
        .success(nextMuted ? 'Community muted' : 'Community unmuted');
  }

  Future<void> loadInitial({bool background = false}) async {
    final req = ++_detailReq;
    if (!background) {
      state = state.copyWith(
        loadingCommunity: state.community == null,
        loadingPosts: state.posts.isEmpty,
        clearError: true,
      );
    }

    try {
      final detail = await _api.communities.getById(communityId);
      if (!ref.mounted || req != _detailReq) return;
      state = state.copyWith(
        community: detail,
        loadingCommunity: false,
        notFound: false,
        clearError: true,
      );

      if (detail.canViewPosts) {
        await _fetchFirstPostsPage(req);
      } else {
        state = state.copyWith(
          posts: const <Post>[],
          clearPostsNextCursor: true,
          loadingPosts: false,
          hasFetchedPosts: true,
          clearPostsError: true,
        );
      }
    } on Object catch (error) {
      if (!ref.mounted || req != _detailReq) return;
      final status = error is HttpFailure ? error.status : null;
      final isClientError = status != null && status >= 400 && status < 500;
      if (isClientError ||
          (error is HttpFailure &&
              (error.isNotFound ||
                  error.code == 'COMMUNITY_NOT_FOUND' ||
                  error.code == 'COMMUNITY_DELETED'))) {
        ref.read(myCommunitiesProvider.notifier).removeCommunity(communityId);
        ref
            .read(exploreCommunitiesProvider.notifier)
            .removeCommunity(communityId);
        state = state.copyWith(
          loadingCommunity: false,
          loadingPosts: false,
          notFound: true,
          clearCommunity: true,
        );
        return;
      }
      state = state.copyWith(
        loadingCommunity: false,
        loadingPosts: false,
        error: state.community == null ? error : null,
        postsError:
            state.community != null && state.posts.isEmpty ? error : null,
      );
    }
  }

  Future<void> _fetchFirstPostsPage(int req) async {
    try {
      final page = await _api.posts.getFeed(
        limit: communityPostsPageSize,
        communityId: communityId,
      );
      if (!ref.mounted || req != _detailReq) return;
      ref.read(postCacheControllerProvider).putAll(page.posts);
      final deleted = ref.read(deletedPostIdsProvider);
      final visible = [
        for (final p in page.posts)
          if (!deleted.contains(p.id)) p,
      ];
      state = state.copyWith(
        posts: List.unmodifiable(visible),
        postsNextCursor: page.nextCursor,
        clearPostsNextCursor: page.nextCursor == null,
        loadingPosts: false,
        hasFetchedPosts: true,
        clearPostsError: true,
      );
    } on Object catch (error) {
      if (!ref.mounted || req != _detailReq) return;
      state = state.copyWith(
        loadingPosts: false,
        postsError: error,
      );
    }
  }

  Future<void> refresh() => loadInitial(background: false);

  Future<void> loadMorePosts() async {
    if (!ref.mounted ||
        state.loadingMorePosts ||
        !state.hasMorePosts ||
        state.loadingPosts ||
        state.community?.canViewPosts == false) {
      return;
    }
    state = state.copyWith(loadingMorePosts: true);
    try {
      final page = await _api.posts.getFeed(
        limit: communityPostsPageSize,
        cursor: state.postsNextCursor,
        communityId: communityId,
      );
      if (!ref.mounted) return;
      ref.read(postCacheControllerProvider).putAll(page.posts);
      final deleted = ref.read(deletedPostIdsProvider);
      final seen = <String>{for (final p in state.posts) p.id};
      final merged = <Post>[
        ...state.posts,
        for (final p in page.posts)
          if (!deleted.contains(p.id) && seen.add(p.id)) p,
      ];
      state = state.copyWith(
        posts: List.unmodifiable(merged),
        postsNextCursor: page.nextCursor,
        clearPostsNextCursor: page.nextCursor == null,
        loadingMorePosts: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMorePosts: false);
    }
  }

  void prependCreatedPost(Post created) {
    ref.read(postCacheControllerProvider).put(created);
    final nextPosts = <Post>[
      created,
      for (final p in state.posts)
        if (p.id != created.id) p,
    ];
    final current = state.community;
    state = state.copyWith(
      posts: List.unmodifiable(nextPosts),
      community: current?.mergePatch({
        '_count': {
          'members': current.memberCount,
          'posts': current.postsCount + 1,
        },
      }),
    );
  }

  void removePost(String postId) {
    if (!state.posts.any((p) => p.id == postId)) return;
    final nextPosts = <Post>[
      for (final p in state.posts)
        if (p.id != postId) p,
    ];
    final current = state.community;
    state = state.copyWith(
      posts: List.unmodifiable(nextPosts),
      community: current?.mergePatch({
        '_count': {
          'members': current.memberCount,
          'posts': math.max(0, current.postsCount - 1),
        },
      }),
    );
  }

  /// Applies optimistic membership state immediately (called by JoinController).
  void applyMembershipPatch({
    required bool isJoined,
    bool? hasPendingRequest,
    int? memberCount,
    bool? canViewPosts,
    CurrentUser? currentUser,
  }) {
    final current = state.community;
    if (current == null) return;

    final nextMembers = [...current.members];
    if (currentUser != null) {
      final existingIdx =
          nextMembers.indexWhere((m) => m.userId == currentUser.id);
      if (isJoined && existingIdx < 0) {
        nextMembers.add(
          CommunityMember(
            userId: currentUser.id,
            communityId: communityId,
            role: 'MEMBER',
            joinedAt: DateTime.now().toUtc().toIso8601String(),
            user: CommunityUserRef(
              id: currentUser.id,
              username: currentUser.username,
              displayName: currentUser.displayName ?? currentUser.username,
              avatar: currentUser.avatar,
              isCampusRep: currentUser.isCampusRep,
            ),
          ),
        );
      } else if (!isJoined && existingIdx >= 0) {
        nextMembers.removeAt(existingIdx);
      }
    }

    final nextCount = math.max(0, memberCount ?? current.memberCount);
    final updated = CommunityDetail(
      Map.unmodifiable(<String, Object?>{
        ...current.json,
        'isJoined': isJoined,
        'hasPendingRequest': ?hasPendingRequest,
        'memberCount': nextCount,
        'canViewPosts': ?canViewPosts,
        if (!isJoined) 'userRole': null,
      }),
    );
    // Rebuild retaining typed updated members list by replacing raw members json
    final rawMembers = <Map<String, Object?>>[
      for (final m in nextMembers)
        {
          'userId': m.userId,
          'communityId': m.communityId,
          'role': m.role,
          'joinedAt': ?m.joinedAt,
          'user': {
            'id': m.user.id,
            'username': m.user.username,
            'displayName': m.user.displayName,
            'avatar': ?m.user.avatar,
            'isCampusRep': m.user.isCampusRep,
          },
        },
    ];
    state = state.copyWith(
      community: CommunityDetail(
        Map.unmodifiable(<String, Object?>{
          ...updated.json,
          'members': rawMembers,
        }),
      ),
    );
  }

  Future<bool> updateMedia({String? avatarUrl, String? coverUrl}) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    state = state.copyWith(updatingDetails: true);
    try {
      final patch = await _api.communities.update(
        communityId,
        avatarKey: avatarUrl,
        coverKey: coverUrl,
      );
      if (!ref.mounted) return true;
      final merged = state.community?.mergePatch(patch);
      state = state.copyWith(community: merged, updatingDetails: false);
      ref
          .read(myCommunitiesProvider.notifier)
          .patchCommunity(communityId, patch);
      ref
          .read(exploreCommunitiesProvider.notifier)
          .patchCommunity(communityId, patch);
      ref
          .read(toastsProvider)
          .success(avatarUrl != null ? 'Icon updated' : 'Cover updated');
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      state = state.copyWith(updatingDetails: false);
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : 'Upload failed',
          );
      return false;
    }
  }

  Future<bool> updateDetails({
    required String name,
    required String description,
    String? avatarKey,
    String? coverKey,
  }) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    state = state.copyWith(updatingDetails: true);
    try {
      final patch = await _api.communities.update(
        communityId,
        name: name.trim(),
        description: description,
        avatarKey: avatarKey,
        coverKey: coverKey,
      );
      if (!ref.mounted) return true;
      final merged = state.community?.mergePatch(patch);
      state = state.copyWith(
        community: merged,
        updatingDetails: false,
      );
      ref.read(myCommunitiesProvider.notifier).patchCommunity(communityId, patch);
      ref
          .read(exploreCommunitiesProvider.notifier)
          .patchCommunity(communityId, patch);
      ref.read(toastsProvider).success('Community updated');
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      state = state.copyWith(updatingDetails: false);
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't update community",
          );
      return false;
    }
  }

  Future<bool> deleteCommunity() async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    state = state.copyWith(deletingCommunity: true);
    try {
      await _api.communities.delete(communityId);
      if (!ref.mounted) return true;
      ref.read(myCommunitiesProvider.notifier).removeCommunity(communityId);
      ref
          .read(exploreCommunitiesProvider.notifier)
          .removeCommunity(communityId);
      state = state.copyWith(deletingCommunity: false);
      ref.read(toastsProvider).success('Community deleted');
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      state = state.copyWith(deletingCommunity: false);
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't delete community",
          );
      return false;
    }
  }

  Future<void> loadJoinRequests() async {
    if (state.loadingRequests) return;
    state = state.copyWith(loadingRequests: true, clearRequestsError: true);
    try {
      final list = await _api.communities.getPendingRequests(communityId);
      if (!ref.mounted) return;
      state = state.copyWith(
        joinRequests: list,
        loadingRequests: false,
        hasLoadedRequests: true,
        clearRequestsError: true,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loadingRequests: false,
        requestsError: error,
      );
    }
  }

  Future<void> acceptJoinRequest(CommunityJoinRequest req) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    if (state.busyRequestIds.contains(req.id)) return;
    state = state.copyWith(busyRequestIds: {...state.busyRequestIds, req.id});
    try {
      await _api.communities.acceptJoinRequest(communityId, req.id);
      if (!ref.mounted) return;
      final remaining = [
        for (final r in state.joinRequests)
          if (r.id != req.id) r,
      ];
      final current = state.community;
      state = state.copyWith(
        joinRequests: List.unmodifiable(remaining),
        busyRequestIds: {...state.busyRequestIds}..remove(req.id),
        community: current?.mergePatch({'memberCount': current.memberCount + 1}),
      );
      ref.read(toastsProvider).success('Request approved');
      unawaited(loadInitial(background: true));
    } on ApiFailure catch (f) {
      if (!ref.mounted) return;
      state = state.copyWith(
        busyRequestIds: {...state.busyRequestIds}..remove(req.id),
      );
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't approve request",
          );
    }
  }

  Future<void> declineJoinRequest(CommunityJoinRequest req) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    if (state.busyRequestIds.contains(req.id)) return;
    state = state.copyWith(busyRequestIds: {...state.busyRequestIds, req.id});
    try {
      await _api.communities.declineJoinRequest(communityId, req.id);
      if (!ref.mounted) return;
      final remaining = [
        for (final r in state.joinRequests)
          if (r.id != req.id) r,
      ];
      state = state.copyWith(
        joinRequests: List.unmodifiable(remaining),
        busyRequestIds: {...state.busyRequestIds}..remove(req.id),
      );
      ref.read(toastsProvider).success('Request declined');
    } on ApiFailure catch (f) {
      if (!ref.mounted) return;
      state = state.copyWith(
        busyRequestIds: {...state.busyRequestIds}..remove(req.id),
      );
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't decline request",
          );
    }
  }

  void _patchMemberRoleLocal(String userId, String role) {
    final current = state.community;
    if (current == null) return;
    final rawMembers = current.json['members'];
    if (rawMembers is! List) return;
    final nextRaw = [
      for (final item in rawMembers)
        if (item is Map)
          (item['userId']?.toString() == userId ||
                  (item['user'] is Map &&
                      (item['user'] as Map)['id']?.toString() == userId))
              ? <String, Object?>{...item.cast<String, Object?>(), 'role': role}
              : item,
    ];
    final meId = ref.read(sessionControllerProvider).user?.id;
    final patch = <String, Object?>{'members': nextRaw};
    if (meId == userId) patch['userRole'] = role;
    state = state.copyWith(community: current.mergePatch(patch));
  }

  Future<bool> setMemberRole(CommunityMember member, String role) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    final previousRole = member.role;
    state = state.copyWith(
      promotingMemberIds: {...state.promotingMemberIds, member.userId},
    );
    _patchMemberRoleLocal(member.userId, role);
    try {
      await _api.communities.updateMemberRole(
        communityId,
        member.userId,
        role,
      );
      if (!ref.mounted) return true;
      state = state.copyWith(
        promotingMemberIds: {...state.promotingMemberIds}
          ..remove(member.userId),
      );
      final name = member.shownName;
      ref.read(toastsProvider).success(
            role == 'MODERATOR'
                ? '$name is now a moderator'
                : '$name is no longer a moderator',
          );
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      _patchMemberRoleLocal(member.userId, previousRole);
      state = state.copyWith(
        promotingMemberIds: {...state.promotingMemberIds}
          ..remove(member.userId),
      );
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't update this member's role",
          );
      return false;
    }
  }

  Future<bool> transferOwnership(CommunityMember member) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    try {
      await _api.communities.transferOwnership(communityId, member.userId);
      if (!ref.mounted) return true;
      ref.read(toastsProvider).success('${member.shownName} is now the owner');
      unawaited(loadInitial(background: true));
      unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't transfer ownership",
          );
      return false;
    }
  }

  Future<bool> removeMember(CommunityMember member) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    state = state.copyWith(
      removingMemberIds: {...state.removingMemberIds, member.userId},
    );
    try {
      await _api.communities.removeMember(communityId, member.userId);
      if (!ref.mounted) return true;
      _removeMemberLocally(member.userId, decrementCount: true);
      state = state.copyWith(
        removingMemberIds: {...state.removingMemberIds}..remove(member.userId),
      );
      ref.read(toastsProvider).success('${member.shownName} removed');
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        removingMemberIds: {...state.removingMemberIds}..remove(member.userId),
      );
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't remove member",
          );
      return false;
    }
  }

  Future<bool> blockMember(CommunityMember member) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    try {
      await _api.users.blockUser(member.userId);
      if (!ref.mounted) return true;
      _removeMemberLocally(member.userId, decrementCount: false);
      ref.read(toastsProvider).success('${member.shownName} blocked');
      return true;
    } on ApiFailure catch (f) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : "Couldn't block user",
          );
      return false;
    }
  }

  void _removeMemberLocally(String userId, {required bool decrementCount}) {
    final current = state.community;
    if (current == null) return;
    final rawMembers = current.json['members'];
    final nextMembers = rawMembers is List
        ? [
            for (final item in rawMembers)
              if (item is Map &&
                  item['userId']?.toString() != userId &&
                  (item['user'] is! Map ||
                      (item['user'] as Map)['id']?.toString() != userId))
                item,
          ]
        : const <Object?>[];
    final nextCount =
        decrementCount ? math.max(0, current.memberCount - 1) : current.memberCount;
    state = state.copyWith(
      community: current.mergePatch({
        'members': nextMembers,
        'memberCount': nextCount,
      }),
    );
    if (decrementCount) {
      ref
          .read(myCommunitiesProvider.notifier)
          .patchCommunity(communityId, {'memberCount': nextCount});
      ref
          .read(exploreCommunitiesProvider.notifier)
          .patchCommunity(communityId, {'memberCount': nextCount});
    }
  }

  Future<void> acknowledgeModeratorNotice() async {
    state = state.copyWith(noticeDismissed: true);
    if (state.community != null) {
      state = state.copyWith(
        community: state.community!.mergePatch({'moderatorNotice': null}),
      );
    }
    try {
      await _api.communities.acknowledgeModeratorNotice(communityId);
    } on Object {
      // Idempotent acknowledgement best-effort.
    }
  }
}
