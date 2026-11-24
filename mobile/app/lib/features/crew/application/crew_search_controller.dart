import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../domain/crew_tabs.dart';
import 'crew_controller.dart';

@immutable
class CrewSearchState {
  const CrewSearchState({
    this.query = '',
    this.tab = CrewTab.all,
    this.remoteResults = const <CrewActivity>[],
    this.nextCursor,
    this.loading = false,
    this.updating = false,
    this.loadingMore = false,
    this.error,
  });

  final String query;
  final CrewTab tab;
  final List<CrewActivity> remoteResults;
  final String? nextCursor;
  final bool loading;
  final bool updating;
  final bool loadingMore;
  final Object? error;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  CrewSearchState copyWith({
    String? query,
    CrewTab? tab,
    List<CrewActivity>? remoteResults,
    Object? nextCursor = _sentinel,
    bool? loading,
    bool? updating,
    bool? loadingMore,
    Object? error = _sentinel,
  }) =>
      CrewSearchState(
        query: query ?? this.query,
        tab: tab ?? this.tab,
        remoteResults: remoteResults ?? this.remoteResults,
        nextCursor: identical(nextCursor, _sentinel)
            ? this.nextCursor
            : nextCursor as String?,
        loading: loading ?? this.loading,
        updating: updating ?? this.updating,
        loadingMore: loadingMore ?? this.loadingMore,
        error: identical(error, _sentinel) ? this.error : error,
      );
}

final crewSearchProvider =
    NotifierProvider.autoDispose<CrewSearchController, CrewSearchState>(
  CrewSearchController.new,
);

/// Debounced activity search (`CrewSearchRoute.jsx`):
/// - `All` + query -> `GET /api/search?type=activities&limit=30`
/// - `All` + empty -> `for_you` feed
/// - Other tabs -> client-side filtering over that tab's feed
class CrewSearchController extends Notifier<CrewSearchState> {
  Timer? _debounce;
  Timer? _spinnerDelay;
  int _gen = 0;

  @override
  CrewSearchState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    ref.onDispose(() {
      _debounce?.cancel();
      _spinnerDelay?.cancel();
    });
    return const CrewSearchState();
  }

  void init({String? initialQuery, CrewTab? initialTab}) {
    final q = (initialQuery ?? '').trim();
    final t = initialTab ?? CrewTab.all;
    state = state.copyWith(query: q, tab: t);
    _ensureTabData(t);
    if (t == CrewTab.all && q.isNotEmpty) {
      unawaited(_runRemoteSearch(q));
    }
  }

  void setQuery(String value) {
    state = state.copyWith(query: value);
    _debounce?.cancel();
    final trimmed = value.trim();
    if (state.tab != CrewTab.all) return;
    if (trimmed.isEmpty) {
      _gen++;
      _spinnerDelay?.cancel();
      state = state.copyWith(
        remoteResults: const <CrewActivity>[],
        nextCursor: null,
        loading: false,
        updating: false,
        error: null,
      );
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (ref.mounted) unawaited(_runRemoteSearch(trimmed));
    });
  }

  void setTab(CrewTab tab) {
    if (state.tab == tab) return;
    state = state.copyWith(tab: tab, error: null);
    _ensureTabData(tab);
    if (tab == CrewTab.all && state.query.trim().isNotEmpty) {
      unawaited(_runRemoteSearch(state.query.trim()));
    }
  }

  void retry() {
    if (state.tab == CrewTab.all && state.query.trim().isNotEmpty) {
      unawaited(_runRemoteSearch(state.query.trim()));
    } else {
      _ensureTabData(state.tab, force: true);
    }
  }

  void _ensureTabData(CrewTab tab, {bool force = false}) {
    switch (tab) {
      case CrewTab.all:
        if (force) {
          unawaited(ref.read(crewScopedFeedProvider('for_you').notifier).refresh());
        } else {
          unawaited(ref.read(crewScopedFeedProvider('for_you').notifier).ensureLoaded());
        }
        break;
      case CrewTab.college:
        if (force) {
          unawaited(ref.read(crewScopedFeedProvider('college').notifier).refresh());
        } else {
          unawaited(ref.read(crewScopedFeedProvider('college').notifier).ensureLoaded());
        }
        break;
      case CrewTab.oneOnOne:
        if (force) {
          unawaited(ref.read(crewScopedFeedProvider('one_on_one').notifier).refresh());
        } else {
          unawaited(ref.read(crewScopedFeedProvider('one_on_one').notifier).ensureLoaded());
        }
        break;
      case CrewTab.myActivities:
        unawaited(ref.read(myActivitiesProvider.notifier).refresh());
        break;
      case CrewTab.saved:
        unawaited(ref.read(savedActivitiesFeedProvider.notifier).refresh());
        break;
    }
  }

  Future<void> _runRemoteSearch(String query) async {
    if (!ref.read(onlineProvider)) {
      state = state.copyWith(
        loading: false,
        updating: false,
        error: offlineMessage,
      );
      return;
    }
    final gen = ++_gen;
    final hadResults = state.remoteResults.isNotEmpty;
    state = state.copyWith(loading: !hadResults, error: null);
    _spinnerDelay?.cancel();
    if (hadResults) {
      _spinnerDelay = Timer(const Duration(milliseconds: 300), () {
        if (ref.mounted && gen == _gen) {
          state = state.copyWith(updating: true);
        }
      });
    }
    try {
      final res = await ref.read(apiProvider).search.globalSearch(
            query: query,
            type: 'activities',
            limit: 30,
          );
      if (!ref.mounted || gen != _gen) return;
      _spinnerDelay?.cancel();
      state = state.copyWith(
        remoteResults: List<CrewActivity>.unmodifiable([
          for (final item in res.activities) _fromSearchResult(item),
        ]),
        nextCursor: res.nextCursor,
        loading: false,
        updating: false,
        error: null,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      _spinnerDelay?.cancel();
      state = state.copyWith(
        loading: false,
        updating: false,
        error: err,
      );
    }
  }

  Future<void> loadMoreRemote() async {
    if (state.loadingMore || !state.hasMore || state.query.trim().isEmpty) {
      return;
    }
    if (!ref.read(onlineProvider)) return;
    final gen = _gen;
    state = state.copyWith(loadingMore: true);
    try {
      final res = await ref.read(apiProvider).search.globalSearch(
            query: state.query.trim(),
            type: 'activities',
            limit: 30,
            cursor: state.nextCursor,
          );
      if (!ref.mounted || gen != _gen) return;
      final existing = state.remoteResults.map((a) => a.id).toSet();
      state = state.copyWith(
        remoteResults: List<CrewActivity>.unmodifiable([
          ...state.remoteResults,
          for (final item in res.activities)
            if (!existing.contains(cleanActivityId(item.id)))
              _fromSearchResult(item),
        ]),
        nextCursor: res.nextCursor,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loadingMore: false);
    }
  }

  static CrewActivity _fromSearchResult(SearchActivityResult r) => CrewActivity(
        id: cleanActivityId(r.id),
        creatorId: r.hostId,
        title: r.title,
        description: r.description,
        location: r.location,
        coverImage: r.coverImage,
        coverColor: r.coverColor,
        startDate: DateTime.tryParse(r.startDate ?? ''),
        endDate: DateTime.tryParse(r.endDate ?? ''),
        maxMembers: r.maxMembers > 0 ? r.maxMembers : null,
        memberCount: r.slotsFilled,
        members: [
          for (final m in r.members)
            ActivityMember(
              userId: m.userId,
              status: CrewMemberStatus.member,
              user: ActivityUserSummary(
                id: m.userId,
                username: '',
                displayName: m.displayName,
                avatar: m.avatar,
              ),
            ),
        ],
      );
}

const Object _sentinel = Object();
