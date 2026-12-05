import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/social/profile_cache.dart';
import '../../../core/network/offline_guard.dart';

@immutable
class FollowRequestsState {
  const FollowRequestsState({
    this.requests = const <FollowRequestItem>[],
    this.nextCursor,
    this.total = 0,
    this.loading = false,
    this.loadingMore = false,
    this.error,
  });

  final List<FollowRequestItem> requests;
  final String? nextCursor;
  final int total;
  final bool loading;
  final bool loadingMore;
  final Object? error;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  FollowRequestsState copyWith({
    List<FollowRequestItem>? requests,
    String? nextCursor,
    bool clearNextCursor = false,
    int? total,
    bool? loading,
    bool? loadingMore,
    Object? error,
    bool clearError = false,
  }) =>
      FollowRequestsState(
        requests: requests ?? this.requests,
        nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
        total: total ?? this.total,
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Pending requests to follow the signed-in user's private account
/// (`shared/hooks/useFollowRequests.js`).
final followRequestsProvider =
    NotifierProvider<FollowRequestsController, FollowRequestsState>(
  FollowRequestsController.new,
);

class FollowRequestsController extends Notifier<FollowRequestsState> {
  static const int _pageSize = 20;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  FollowRequestsState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    if (userId != null && userId.isNotEmpty) {
      unawaited(Future.microtask(() => refresh(initial: true)));
      return const FollowRequestsState(loading: true);
    }
    return const FollowRequestsState();
  }

  Future<void> refresh({bool initial = false}) async {
    if (!ref.mounted) return;
    // A failure on screen stays up while it is retried: no skeleton between.
    if (initial && state.requests.isEmpty && state.error == null) {
      state = state.copyWith(loading: true, clearError: true);
    }
    try {
      final page = await _api.users.getFollowRequests(limit: _pageSize);
      if (!ref.mounted) return;
      state = state.copyWith(
        requests: page.requests,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        total: page.total,
        loading: false,
        clearError: true,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false, error: error);
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore) return;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await _api.users.getFollowRequests(
        cursor: state.nextCursor,
        limit: _pageSize,
      );
      if (!ref.mounted) return;
      final seen = {for (final r in state.requests) r.user.id};
      final merged = [
        ...state.requests,
        for (final r in page.requests)
          if (!seen.contains(r.user.id)) r,
      ];
      state = state.copyWith(
        requests: merged,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        total: page.total,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMore: false);
    }
  }

  /// Accepts a follow request optimistically (`useAnswerFollowRequest`).
  /// A 404 means the request was already answered or withdrawn, so the row
  /// stays removed without showing an error.
  Future<void> accept(String requesterUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return;
    }
    final previous = state;
    _removeOptimistically(requesterUserId);
    try {
      final res = await _api.users.acceptFollowRequest(requesterUserId);
      if (!ref.mounted) return;
      if (res.followersCount != null) {
        final self = ref.read(sessionControllerProvider).user;
        final nextCount = math.max(0, res.followersCount!);
        if (self != null && self.username.isNotEmpty) {
          ref.read(userProfileCacheProvider.notifier).patch(
                self.username,
                (p) => p.copyWith(
                  stats: (p.stats ?? const UserProfileStats())
                      .copyWith(followers: nextCount),
                ),
              );
          unawaited(
            ref.read(sessionControllerProvider.notifier).patchProfile({
              'followersCount': nextCount,
            }),
          );
        }
      }
    } on HttpFailure catch (failure) {
      if (!ref.mounted || failure.isNotFound) return;
      state = previous;
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
    } on Object {
      if (!ref.mounted) return;
      state = previous;
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
    }
  }

  /// Declines a follow request optimistically (`useAnswerFollowRequest`).
  Future<void> decline(String requesterUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return;
    }
    final previous = state;
    _removeOptimistically(requesterUserId);
    try {
      await _api.users.declineFollowRequest(requesterUserId);
    } on HttpFailure catch (failure) {
      if (!ref.mounted || failure.isNotFound) return;
      state = previous;
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
    } on Object {
      if (!ref.mounted) return;
      state = previous;
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
    }
  }

  void _removeOptimistically(String userId) {
    final next = [
      for (final item in state.requests)
        if (item.user.id != userId) item,
    ];
    if (next.length == state.requests.length) return;
    state = state.copyWith(
      requests: next,
      total: math.max(0, state.total - 1),
    );
  }
}
