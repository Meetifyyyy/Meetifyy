import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../domain/crew_tabs.dart';
import 'saved_activities_controller.dart';

@immutable
class CrewFeedState {
  const CrewFeedState({
    this.items = const <CrewActivity>[],
    this.nextCursor,
    this.loading = false,
    this.loadingMore = false,
    this.loaded = false,
    this.error,
  });

  final List<CrewActivity> items;
  final String? nextCursor;
  final bool loading;
  final bool loadingMore;
  final bool loaded;
  final Object? error;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  CrewFeedState copyWith({
    List<CrewActivity>? items,
    Object? nextCursor = _sentinel,
    bool? loading,
    bool? loadingMore,
    bool? loaded,
    Object? error = _sentinel,
  }) =>
      CrewFeedState(
        items: items ?? this.items,
        nextCursor: identical(nextCursor, _sentinel)
            ? this.nextCursor
            : nextCursor as String?,
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        loaded: loaded ?? this.loaded,
        error: identical(error, _sentinel) ? this.error : error,
      );
}

@immutable
class CrewDiscoverState {
  const CrewDiscoverState({
    this.data = const ActivityDiscover(),
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  final ActivityDiscover data;
  final bool loading;
  final bool loaded;
  final Object? error;

  CrewDiscoverState copyWith({
    ActivityDiscover? data,
    bool? loading,
    bool? loaded,
    Object? error = _sentinel,
  }) =>
      CrewDiscoverState(
        data: data ?? this.data,
        loading: loading ?? this.loading,
        loaded: loaded ?? this.loaded,
        error: identical(error, _sentinel) ? this.error : error,
      );
}

final crewDiscoverProvider =
    NotifierProvider<CrewDiscoverController, CrewDiscoverState>(
  CrewDiscoverController.new,
);

class CrewDiscoverController extends Notifier<CrewDiscoverState> {
  StreamSubscription<SocketEvent>? _sub;
  int _gen = 0;

  @override
  CrewDiscoverState build() {
    final uid = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _gen++;
    unawaited(_sub?.cancel());
    _sub = null;
    if (uid == null || uid.isEmpty) return const CrewDiscoverState();
    _bindRealtime();
    ref.onDispose(() {
      unawaited(_sub?.cancel());
      _sub = null;
    });
    return const CrewDiscoverState();
  }

  void _bindRealtime() {
    final rt = ref.read(realtimeProvider);
    if (rt == null) return;
    _sub = rt.events.listen(_onSocketEvent);
  }

  void _onSocketEvent(SocketEvent event) {
    if (!ref.mounted) return;
    if (event.name == 'invitation:new' || event.name == 'invitation:updated') {
      unawaited(refresh(silent: true));
      return;
    }
    if (event.name != 'domainEvent') return;
    final raw = JsonReader.mapOrNull(event.data);
    if (raw == null) return;
    final type = raw['type']?.toString() ?? '';
    final data = JsonReader.mapOrNull(raw['data']) ?? const <String, Object?>{};
    switch (type) {
      case 'activity.created':
      case 'activity.deleted':
      case 'activity.started':
      case 'activity.updated':
        unawaited(refresh(silent: true));
        break;
      case 'activity.memberJoined':
      case 'activity.memberLeft':
        final aid = cleanActivityId(
          (data['activityId'] ?? data['id'] ?? '').toString(),
        );
        if (aid.isNotEmpty) {
          _patchMemberDelta(aid, type == 'activity.memberJoined' ? 1 : -1);
        }
        break;
    }
  }

  Future<void> ensureLoaded() async {
    if (state.loaded || state.loading) return;
    await refresh();
  }

  Future<void> refresh({bool silent = false}) async {
    if (!ref.read(onlineProvider) && state.loaded) return;
    final gen = ++_gen;
    // A failure on screen stays up while it is retried (no skeleton in between).
    if (!silent && (state.error == null || state.loaded)) {
      state = state.copyWith(loading: true, error: null);
    }
    try {
      final res = await ref.read(apiProvider).activities.discover();
      if (!ref.mounted || gen != _gen) return;
      state = CrewDiscoverState(data: res, loading: false, loaded: true);
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loading: false, error: state.loaded ? null : err);
    }
  }

  void insertOptimistic(CrewActivity optimistic) {
    final cur = state.data;
    final nextForYou = ActivityDiscoverSection(
      items: [optimistic, ...cur.forYou.items],
      hasMore: cur.forYou.hasMore,
    );
    final nextCollege = optimistic.shareToCampus ||
            optimistic.visibility == ActivityVisibility.collegeOnly
        ? ActivityDiscoverSection(
            items: [optimistic, ...cur.college.items],
            hasMore: cur.college.hasMore,
          )
        : cur.college;
    final nextOneOnOne = optimistic.maxMembers == 2
        ? ActivityDiscoverSection(
            items: [optimistic, ...cur.oneOnOne.items],
            hasMore: cur.oneOnOne.hasMore,
          )
        : cur.oneOnOne;
    state = state.copyWith(
      data: ActivityDiscover(
        collegeId: cur.collegeId,
        collegeName: cur.collegeName,
        forYou: nextForYou,
        college: nextCollege,
        oneOnOne: nextOneOnOne,
      ),
    );
  }

  void replaceActivity(String targetId, CrewActivity replacement) {
    final cleanTarget = cleanActivityId(targetId);
    List<CrewActivity> swap(List<CrewActivity> list) => [
          for (final a in list)
            if (a.id == cleanTarget || a.id == replacement.id) replacement else a,
        ];
    final cur = state.data;
    state = state.copyWith(
      data: ActivityDiscover(
        collegeId: cur.collegeId,
        collegeName: cur.collegeName,
        forYou: ActivityDiscoverSection(
          items: swap(cur.forYou.items),
          hasMore: cur.forYou.hasMore,
        ),
        college: ActivityDiscoverSection(
          items: swap(cur.college.items),
          hasMore: cur.college.hasMore,
        ),
        oneOnOne: ActivityDiscoverSection(
          items: swap(cur.oneOnOne.items),
          hasMore: cur.oneOnOne.hasMore,
        ),
      ),
    );
  }

  void removeActivity(String targetId) {
    final cleanTarget = cleanActivityId(targetId);
    List<CrewActivity> drop(List<CrewActivity> list) =>
        list.where((a) => a.id != cleanTarget).toList(growable: false);
    final cur = state.data;
    state = state.copyWith(
      data: ActivityDiscover(
        collegeId: cur.collegeId,
        collegeName: cur.collegeName,
        forYou: ActivityDiscoverSection(
          items: drop(cur.forYou.items),
          hasMore: cur.forYou.hasMore,
        ),
        college: ActivityDiscoverSection(
          items: drop(cur.college.items),
          hasMore: cur.college.hasMore,
        ),
        oneOnOne: ActivityDiscoverSection(
          items: drop(cur.oneOnOne.items),
          hasMore: cur.oneOnOne.hasMore,
        ),
      ),
    );
  }

  void _patchMemberDelta(String activityId, int delta) {
    List<CrewActivity> patch(List<CrewActivity> list) => [
          for (final a in list)
            if (a.id == activityId)
              a.copyWith(memberCount: (a.memberCount + delta).clamp(1, 999999))
            else
              a,
        ];
    final cur = state.data;
    state = state.copyWith(
      data: ActivityDiscover(
        collegeId: cur.collegeId,
        collegeName: cur.collegeName,
        forYou: ActivityDiscoverSection(
          items: patch(cur.forYou.items),
          hasMore: cur.forYou.hasMore,
        ),
        college: ActivityDiscoverSection(
          items: patch(cur.college.items),
          hasMore: cur.college.hasMore,
        ),
        oneOnOne: ActivityDiscoverSection(
          items: patch(cur.oneOnOne.items),
          hasMore: cur.oneOnOne.hasMore,
        ),
      ),
    );
  }
}

/// Scoped infinite feeds (`'for_you'`, `'college'`, `'one_on_one'`, `'campus'`, `'public'`).
final crewScopedFeedProvider =
    NotifierProvider.family<CrewScopedFeedController, CrewFeedState, String>(
  CrewScopedFeedController.new,
);

class CrewScopedFeedController extends Notifier<CrewFeedState> {
  CrewScopedFeedController(this.scope);

  final String scope;
  int _gen = 0;

  int get _pageLimit => scope == 'campus' ? 4 : 20;

  @override
  CrewFeedState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _gen++;
    return const CrewFeedState();
  }

  Future<void> ensureLoaded() async {
    if (state.loaded || state.loading) return;
    await refresh();
  }

  Future<void> refresh({bool silent = false}) async {
    if (!ref.read(onlineProvider) && state.loaded) return;
    final gen = ++_gen;
    // A failure on screen stays up while it is retried (no skeleton in between).
    if (!silent && (state.error == null || state.loaded)) {
      state = state.copyWith(loading: true, error: null);
    }
    try {
      final page = await ref.read(apiProvider).activities.list(
            limit: _pageLimit,
            scope: scope,
          );
      if (!ref.mounted || gen != _gen) return;
      state = CrewFeedState(
        items: List<CrewActivity>.unmodifiable(page.activities),
        nextCursor: page.nextCursor,
        loading: false,
        loaded: true,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loading: false, error: state.loaded ? null : err);
    }
  }

  Future<void> loadMore() async {
    if (state.loading || state.loadingMore || !state.hasMore) return;
    if (!ref.read(onlineProvider)) return;
    final gen = _gen;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await ref.read(apiProvider).activities.list(
            limit: _pageLimit,
            cursor: state.nextCursor,
            scope: scope,
          );
      if (!ref.mounted || gen != _gen) return;
      final existingIds = state.items.map((a) => a.id).toSet();
      final merged = <CrewActivity>[
        ...state.items,
        for (final a in page.activities)
          if (!existingIds.contains(a.id)) a,
      ];
      state = state.copyWith(
        items: List<CrewActivity>.unmodifiable(merged),
        nextCursor: page.nextCursor,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loadingMore: false);
    }
  }

  void insertOptimistic(CrewActivity activity) {
    state = state.copyWith(
      items: List<CrewActivity>.unmodifiable([
        activity,
        ...state.items.where((a) => a.id != activity.id),
      ]),
    );
  }

  void replaceActivity(String targetId, CrewActivity replacement) {
    final cleanTarget = cleanActivityId(targetId);
    state = state.copyWith(
      items: List<CrewActivity>.unmodifiable([
        for (final a in state.items)
          if (a.id == cleanTarget || a.id == replacement.id) replacement else a,
      ]),
    );
  }

  void removeActivity(String targetId) {
    final cleanTarget = cleanActivityId(targetId);
    state = state.copyWith(
      items: List<CrewActivity>.unmodifiable(
        state.items.where((a) => a.id != cleanTarget),
      ),
    );
  }
}

/// Caller's own hosted + joined activities (`GET /api/activities/me`).
final myActivitiesProvider =
    NotifierProvider<MyActivitiesController, CrewFeedState>(
  MyActivitiesController.new,
);

class MyActivitiesController extends Notifier<CrewFeedState> {
  int _gen = 0;

  @override
  CrewFeedState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _gen++;
    return const CrewFeedState();
  }

  Future<void> refresh({bool silent = false}) async {
    if (!ref.read(onlineProvider) && state.loaded) return;
    final gen = ++_gen;
    if (!silent && (state.error == null || state.loaded)) state = state.copyWith(loading: true, error: null);
    try {
      final list = await ref.read(apiProvider).activities.mine();
      if (!ref.mounted || gen != _gen) return;
      state = CrewFeedState(
        items: List<CrewActivity>.unmodifiable(list),
        loading: false,
        loaded: true,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loading: false, error: state.loaded ? null : err);
    }
  }

  void upsertLocal(CrewActivity activity) {
    state = state.copyWith(
      items: List<CrewActivity>.unmodifiable([
        activity,
        ...state.items.where((a) => a.id != activity.id),
      ]),
    );
  }

  void replaceActivity(String targetId, CrewActivity replacement) {
    final cleanTarget = cleanActivityId(targetId);
    state = state.copyWith(
      items: List<CrewActivity>.unmodifiable([
        for (final a in state.items)
          if (a.id == cleanTarget || a.id == replacement.id) replacement else a,
      ]),
    );
  }

  void removeActivity(String targetId) {
    final cleanTarget = cleanActivityId(targetId);
    state = state.copyWith(
      items: List<CrewActivity>.unmodifiable(
        state.items.where((a) => a.id != cleanTarget),
      ),
    );
  }
}

/// Bookmarked activities feed (`GET /api/activities/bookmarks`).
final savedActivitiesFeedProvider =
    NotifierProvider<SavedActivitiesFeedController, CrewFeedState>(
  SavedActivitiesFeedController.new,
);

class SavedActivitiesFeedController extends Notifier<CrewFeedState> {
  int _gen = 0;

  @override
  CrewFeedState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _gen++;
    return const CrewFeedState();
  }

  Future<void> refresh({bool silent = false}) async {
    if (!ref.read(onlineProvider) && state.loaded) return;
    final gen = ++_gen;
    if (!silent && (state.error == null || state.loaded)) state = state.copyWith(loading: true, error: null);
    try {
      final page = await ref.read(apiProvider).activities.bookmarks(limit: 20);
      if (!ref.mounted || gen != _gen) return;
      state = CrewFeedState(
        items: List<CrewActivity>.unmodifiable(page.activities),
        nextCursor: page.nextCursor,
        loading: false,
        loaded: true,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loading: false, error: state.loaded ? null : err);
    }
  }

  Future<void> loadMore() async {
    if (state.loading || state.loadingMore || !state.hasMore) return;
    if (!ref.read(onlineProvider)) return;
    final gen = _gen;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await ref
          .read(apiProvider)
          .activities
          .bookmarks(limit: 20, cursor: state.nextCursor);
      if (!ref.mounted || gen != _gen) return;
      final ids = state.items.map((a) => a.id).toSet();
      state = state.copyWith(
        items: List<CrewActivity>.unmodifiable([
          ...state.items,
          for (final a in page.activities)
            if (!ids.contains(a.id)) a,
        ]),
        nextCursor: page.nextCursor,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loadingMore: false);
    }
  }

  List<CrewActivity> mergedWithLocalSaved() {
    final savedIds = ref.read(savedActivitiesProvider);
    final byId = <String, CrewActivity>{
      for (final a in state.items)
        if (savedIds.isEmpty || savedIds.contains(a.id)) a.id: a,
    };
    if (savedIds.isNotEmpty) {
      for (final a in lookupAllCachedCrewActivities(ref, includeSaved: false)) {
        if (savedIds.contains(a.id) && !byId.containsKey(a.id)) {
          byId[a.id] = a;
        }
      }
    }
    return byId.values.toList(growable: false);
  }
}

/// Scans warm Crew caches to hydrate detail screens instantly without waiting
/// for network (`useCachedActivity`).
CrewActivity? lookupCachedCrewActivity(Ref ref, String rawId) {
  final id = cleanActivityId(rawId);
  for (final a in lookupAllCachedCrewActivities(ref)) {
    if (a.id == id) return a;
  }
  return null;
}

Iterable<CrewActivity> lookupAllCachedCrewActivities(
  Ref ref, {
  bool includeSaved = true,
}) sync* {
  final disc = ref.read(crewDiscoverProvider).data;
  yield* disc.forYou.items;
  yield* disc.college.items;
  yield* disc.oneOnOne.items;
  for (final scope in const ['for_you', 'college', 'one_on_one', 'campus']) {
    yield* ref.read(crewScopedFeedProvider(scope)).items;
  }
  yield* ref.read(myActivitiesProvider).items;
  if (includeSaved) {
    yield* ref.read(savedActivitiesFeedProvider).items;
  }
}

/// Broadcasts an optimistic or updated activity across all loaded Crew caches.
void syncActivityAcrossCrewCaches(
  Ref ref,
  CrewActivity activity, {
  String? replaceId,
}) {
  final target = replaceId ?? activity.id;
  ref.read(crewDiscoverProvider.notifier).replaceActivity(target, activity);
  for (final scope in const ['for_you', 'college', 'one_on_one', 'campus']) {
    ref
        .read(crewScopedFeedProvider(scope).notifier)
        .replaceActivity(target, activity);
  }
  ref.read(myActivitiesProvider.notifier).replaceActivity(target, activity);
  if (replaceId != null) {
    ref.read(myActivitiesProvider.notifier).upsertLocal(activity);
  }
}

void refreshAllLoadedCrewFeeds(Ref ref) {
  unawaited(ref.read(crewDiscoverProvider.notifier).refresh(silent: true));
  for (final scope in const ['for_you', 'college', 'one_on_one', 'campus']) {
    if (ref.read(crewScopedFeedProvider(scope)).loaded) {
      unawaited(
        ref.read(crewScopedFeedProvider(scope).notifier).refresh(silent: true),
      );
    }
  }
  if (ref.read(myActivitiesProvider).loaded) {
    unawaited(ref.read(myActivitiesProvider.notifier).refresh(silent: true));
  }
  if (ref.read(savedActivitiesFeedProvider).loaded) {
    unawaited(
      ref.read(savedActivitiesFeedProvider.notifier).refresh(silent: true),
    );
  }
}

void refreshAllLoadedCrewFeedsWidget(WidgetRef ref) {
  unawaited(ref.read(crewDiscoverProvider.notifier).refresh(silent: true));
  for (final scope in const ['for_you', 'college', 'one_on_one', 'campus']) {
    if (ref.read(crewScopedFeedProvider(scope)).loaded) {
      unawaited(
        ref.read(crewScopedFeedProvider(scope).notifier).refresh(silent: true),
      );
    }
  }
  if (ref.read(myActivitiesProvider).loaded) {
    unawaited(ref.read(myActivitiesProvider.notifier).refresh(silent: true));
  }
  if (ref.read(savedActivitiesFeedProvider).loaded) {
    unawaited(
      ref.read(savedActivitiesFeedProvider.notifier).refresh(silent: true),
    );
  }
}

({
  List<CrewActivity> ongoing,
  List<CrewActivity> upcoming,
  List<CrewActivity> past,
}) partitionCrewMyActivities(List<CrewActivity> items) =>
    partitionMyActivities(items);

const Object _sentinel = Object();
