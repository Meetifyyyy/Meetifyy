import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/query/guarded_mutation.dart';
import '../../../core/query/serial_toggle.dart';
import '../../../core/session/session_controller.dart';
import 'community_detail_controller.dart';
import 'explore_communities_controller.dart';
import 'my_communities.dart';

/// Optimistic serialized public join/leave + guarded private join request
/// controller (`useJoinCommunity.js`).
final communityJoinControllerProvider =
    NotifierProvider<CommunityJoinController, Set<String>>(
  CommunityJoinController.new,
);

class CommunityJoinController extends Notifier<Set<String>> {
  final SerialToggles _serial = SerialToggles();
  final Map<String, ({bool isJoined, int memberCount})> _burstOrigin =
      <String, ({bool isJoined, int memberCount})>{};

  MeetifyyApi get _api => ref.read(apiProvider);
  MutationRegistry get _registry => ref.read(mutationRegistryProvider);

  @override
  Set<String> build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _burstOrigin.clear();
    return const <String>{};
  }

  bool isRequesting(String communityId) => state.contains(communityId);

  bool _isOwner(CommunitySummary community) {
    final meId = ref.read(sessionControllerProvider).user?.id;
    return community.userRole == 'OWNER' ||
        (meId != null && community.ownerId == meId);
  }

  /// Optimistic public join/leave (`forceJoined` lets JoinAction explicitly join).
  void toggleJoin(CommunitySummary community, {bool? forceJoined}) {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }

    final currentlyJoined = community.isJoined;
    final desiredJoin = forceJoined ?? !currentlyJoined;
    if (!desiredJoin && _isOwner(community)) {
      ref.read(toastsProvider).error(
            'Make another member the owner first: Members, then ⋯, then Make owner',
          );
      return;
    }

    final key = 'joinCommunity:${community.id}';
    if (!_registry.isPending(key)) {
      _burstOrigin[community.id] = (
        isJoined: currentlyJoined,
        memberCount: community.memberCount,
      );
    }

    final mutationId = _registry.register(key, desiredJoin);
    final optimisticCount = math.max(
      0,
      community.memberCount + (desiredJoin ? 1 : -1),
    );
    _applyOptimistic(
      community,
      isJoined: desiredJoin,
      memberCount: optimisticCount,
    );

    _serial.request<Object?>(
      key,
      desiredJoin,
      ToggleIo<Object?>(
        send: (target) => target
            ? _api.communities.join(community.id)
            : _api.communities.leave(community.id),
        onConfirmed: (target, response, isFinal) {
          if (!isFinal || !ref.mounted) return;
          _burstOrigin.remove(community.id);
          _registry.clearIfLatest(key, mutationId);
          if (target && response is JoinCommunityResult && response.hasPendingRequest) {
            _applyOptimistic(
              community,
              isJoined: false,
              hasPendingRequest: true,
              memberCount: math.max(0, community.memberCount),
            );
            ref.read(toastsProvider).success(
                  response.message ?? 'Request sent to the moderators',
                );
            return;
          }
          unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
          ref.invalidate(communityRecommendationsProvider);
          if (ref.read(mountedCommunityDetailsProvider).contains(community.id)) {
            unawaited(
              ref
                  .read(communityDetailProvider(community.id).notifier)
                  .loadInitial(background: true),
            );
          }
        },
        onFailed: (error, info) {
          if (!ref.mounted) return;
          _registry.clearIfLatest(key, mutationId);
          final origin = _burstOrigin.remove(community.id);
          final rollbackJoined = info.confirmed;
          final fallbackCount = origin == null
              ? community.memberCount
              : math.max(
                  0,
                  origin.memberCount +
                      (rollbackJoined == origin.isJoined
                          ? 0
                          : (rollbackJoined ? 1 : -1)),
                );
          _applyOptimistic(
            community,
            isJoined: rollbackJoined,
            memberCount: fallbackCount,
          );
          final msg = error is ApiFailure && error.message.isNotEmpty
              ? error.message
              : 'Action failed';
          ref.read(toastsProvider).error(msg);
        },
      ),
    );
  }

  /// Non-optimistic private community join request.
  Future<void> requestToJoin(CommunitySummary community) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    if (state.contains(community.id)) return;
    state = {...state, community.id};
    try {
      final res = await _api.communities.join(community.id);
      if (!ref.mounted) return;
      if (res.isJoined || res.status == 'MEMBER') {
        _applyOptimistic(
          community,
          isJoined: true,
          hasPendingRequest: false,
          memberCount: community.memberCount + (community.isJoined ? 0 : 1),
          canViewPosts: true,
        );
        ref.read(toastsProvider).success('You are already a member');
        unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
      } else {
        _applyOptimistic(
          community,
          isJoined: false,
          hasPendingRequest: true,
          memberCount: community.memberCount,
        );
        ref.read(toastsProvider).success(
              res.message ?? 'Request sent to the moderators',
            );
      }
      if (ref.read(mountedCommunityDetailsProvider).contains(community.id)) {
        unawaited(
          ref
              .read(communityDetailProvider(community.id).notifier)
              .loadInitial(background: true),
        );
      }
    } on ApiFailure catch (f) {
      if (!ref.mounted) return;
      ref.read(toastsProvider).error(
            f.message.isNotEmpty ? f.message : 'Could not send the request',
          );
    } on Object {
      if (!ref.mounted) return;
      ref.read(toastsProvider).error('Could not send the request');
    } finally {
      if (ref.mounted) {
        state = {...state}..remove(community.id);
      }
    }
  }

  void _applyOptimistic(
    CommunitySummary seed, {
    required bool isJoined,
    bool? hasPendingRequest,
    required int memberCount,
    bool? canViewPosts,
  }) {
    final me = ref.read(sessionControllerProvider).user;
    ref.read(myCommunitiesProvider.notifier).applyJoinLeave(
          seed.id,
          joined: isJoined,
          memberCount: memberCount,
          seed: seed,
        );
    ref.read(exploreCommunitiesProvider.notifier).patchCommunity(seed.id, {
      'isJoined': isJoined,
      'hasPendingRequest': ?hasPendingRequest,
      'memberCount': memberCount,
    });
    if (ref.read(mountedCommunityDetailsProvider).contains(seed.id)) {
      ref
          .read(communityDetailProvider(seed.id).notifier)
          .applyMembershipPatch(
            isJoined: isJoined,
            hasPendingRequest: hasPendingRequest,
            memberCount: memberCount,
            canViewPosts: canViewPosts ?? (seed.isPrivate ? isJoined : true),
            currentUser: me,
          );
    }
  }
}
