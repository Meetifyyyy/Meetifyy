import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../../campus/campus.dart';
import '../domain/confession_rules.dart';
import 'confession_reactions_controller.dart';

const int _confessionsPageSize = 20;
const Duration _syncThrottle = Duration(seconds: 10);
const Duration _backgroundSyncThreshold = Duration(seconds: 15);
const Duration _loadMoreRetryGap = Duration(seconds: 3);

/// Most ids a sync may carry: the server refuses more (`SYNC_MAX_IDS`).
const int _syncMaxIds = 100;

enum OnboardingStep { deck, handle }

@immutable
class ConfessionsState {
  const ConfessionsState({
    this.profile,
    this.hintHasProfile = false,
    this.confirmedNone = false,
    this.profileLoading = true,
    this.profileError,
    this.step = OnboardingStep.deck,
    this.items = const <Confession>[],
    this.nextCursor,
    this.feedLoading = false,
    this.loadingMore = false,
    this.feedLoaded = false,
    this.feedError,
    this.focusedId,
    this.focused,
    this.focusedLoading = false,
    this.focusedMissing = false,
    this.composerDraft = '',
  });

  final ConfessionProfile? profile;
  final bool hintHasProfile;
  final bool confirmedNone;
  final bool profileLoading;
  final Object? profileError;
  final OnboardingStep step;

  final List<Confession> items;
  final String? nextCursor;
  final bool feedLoading;
  final bool loadingMore;
  final bool feedLoaded;
  final Object? feedError;

  final String? focusedId;
  final Confession? focused;
  final bool focusedLoading;
  final bool focusedMissing;

  final String composerDraft;

  bool get showHome => profile != null || (!confirmedNone && hintHasProfile);
  bool get hasNextPage => nextCursor != null && nextCursor!.isNotEmpty;

  ConfessionsState copyWith({
    Object? profile = _sentinel,
    bool? hintHasProfile,
    bool? confirmedNone,
    bool? profileLoading,
    Object? profileError = _sentinel,
    OnboardingStep? step,
    List<Confession>? items,
    Object? nextCursor = _sentinel,
    bool? feedLoading,
    bool? loadingMore,
    bool? feedLoaded,
    Object? feedError = _sentinel,
    Object? focusedId = _sentinel,
    Object? focused = _sentinel,
    bool? focusedLoading,
    bool? focusedMissing,
    String? composerDraft,
  }) =>
      ConfessionsState(
        profile: identical(profile, _sentinel)
            ? this.profile
            : profile as ConfessionProfile?,
        hintHasProfile: hintHasProfile ?? this.hintHasProfile,
        confirmedNone: confirmedNone ?? this.confirmedNone,
        profileLoading: profileLoading ?? this.profileLoading,
        profileError: identical(profileError, _sentinel)
            ? this.profileError
            : profileError,
        step: step ?? this.step,
        items: items ?? this.items,
        nextCursor: identical(nextCursor, _sentinel)
            ? this.nextCursor
            : nextCursor as String?,
        feedLoading: feedLoading ?? this.feedLoading,
        loadingMore: loadingMore ?? this.loadingMore,
        feedLoaded: feedLoaded ?? this.feedLoaded,
        feedError:
            identical(feedError, _sentinel) ? this.feedError : feedError,
        focusedId: identical(focusedId, _sentinel)
            ? this.focusedId
            : focusedId as String?,
        focused: identical(focused, _sentinel)
            ? this.focused
            : focused as Confession?,
        focusedLoading: focusedLoading ?? this.focusedLoading,
        focusedMissing: focusedMissing ?? this.focusedMissing,
        composerDraft: composerDraft ?? this.composerDraft,
      );
}

const Object _sentinel = Object();

final confessionsProvider =
    NotifierProvider<ConfessionsController, ConfessionsState>(
  ConfessionsController.new,
);

/// Owns anonymous profile state, onboarding progress (boolean hints only),
/// vertical feed pagination, focused confession lookup, live socket room
/// `confessions:join`/`leave` + `confession.reactions` updates, and
/// `POST /api/confessions/sync` catch-up.
class ConfessionsController extends Notifier<ConfessionsState> {
  StreamSubscription<SocketEvent>? _socketEvents;
  StreamSubscription<SocketLifecycle>? _socketLifecycle;
  AppLifecycleListener? _lifecycle;
  bool _roomJoined = false;
  DateTime? _hiddenAt;
  DateTime? _lastSyncAt;
  DateTime? _loadMoreFailedAt;
  Future<void>? _bootstrapFlight;
  Future<void>? _feedFlight;
  RealtimeService? _rt;

  /// Confessions pages on screen. Live updates and catch-ups run only while
  /// there is one; the state itself is kept, so coming back is instant.
  int _openScreens = 0;

  /// The newest confession the server has told us about: where a sync starts.
  /// Not simply the top of the list, which may be the user's own new post
  /// with other people's, still unseen, just beneath it.
  Confession? _newest;

  /// Moves on when the account or campus changes. An answer to a question
  /// asked before that is dropped: it may hold another account's anonymous
  /// handle.
  int _epoch = 0;
  bool _hasCampus = false;

  bool _stale(int epoch) => !ref.mounted || epoch != _epoch;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  ConfessionsState build() {
    ref.watch(
      sessionControllerProvider.select(
        (s) => (s.user?.id, s.user?.collegeId, s.user?.hasActiveCampusAffiliation),
      ),
    );
    final user = ref.read(sessionControllerProvider).user;
    // The same rule as the page's gate, so an affiliation that merely finishes
    // loading does not start everything again.
    _hasCampus = ref.watch(
      campusAffiliationProvider.select((s) => s.isActiveFor(user)),
    );
    _epoch++;
    ref.listen<RealtimeService?>(realtimeProvider, (_, next) {
      _bindSocket(next);
    });
    ref.listen<bool>(onlineProvider, (prev, next) {
      if (prev == false && next == true && _openScreens > 0 && state.showHome) {
        unawaited(syncFeed(force: true));
      }
    });

    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(
      onHide: () => _hiddenAt = DateTime.now(),
      onShow: _onAppShow,
    );

    ref.onDispose(() {
      _leaveRoom();
      unawaited(_socketEvents?.cancel() ?? Future<void>.value());
      unawaited(_socketLifecycle?.cancel() ?? Future<void>.value());
      _lifecycle?.dispose();
      _lifecycle = null;
    });

    _bootstrapFlight = null;
    _feedFlight = null;
    _newest = null;
    _lastSyncAt = null;
    _loadMoreFailedAt = null;
    _bindSocket(ref.read(realtimeProvider), canJoinNow: false);
    if (_openScreens > 0) {
      // Changed under an open page: load it for who they are now.
      final epoch = _epoch;
      final focusedId = _focusedId;
      scheduleMicrotask(() {
        if (!_stale(epoch)) unawaited(enterScreen(focusedConfessionId: focusedId));
      });
    }
    return const ConfessionsState();
  }

  void _onAppShow() {
    final hidden = _hiddenAt;
    _hiddenAt = null;
    if (!ref.mounted || _openScreens == 0 || !state.showHome) return;
    if (hidden != null &&
        DateTime.now().difference(hidden) >= _backgroundSyncThreshold) {
      unawaited(syncFeed(force: true));
    }
  }

  /// A Confessions page was opened; paired with [leaveScreen].
  void openScreen() => _openScreens++;

  void leaveScreen() {
    if (_openScreens > 0) _openScreens--;
    if (_openScreens == 0) _leaveRoom();
  }

  /// Loads the feed ahead of a likely visit (the Campus hub), for people who
  /// already use Confessions. Nothing to do once it is loaded.
  Future<void> prime() async {
    final epoch = _epoch;
    final uid = ref.read(sessionControllerProvider).user?.id;
    if (uid == null || !_hasCampus || state.feedLoaded) return;
    final known = await ref.read(localFlagsProvider).readString(hasProfileFlagKey(uid)) == '1';
    if (!known || _stale(epoch)) return;
    await _bootstrapOnce();
  }

  void _bindSocket(RealtimeService? rt, {bool canJoinNow = true}) {
    unawaited(_socketEvents?.cancel() ?? Future<void>.value());
    unawaited(_socketLifecycle?.cancel() ?? Future<void>.value());
    _roomJoined = false;
    _rt = rt;
    if (rt == null) return;
    _socketEvents = rt.events.listen(_onSocketEvent);
    _socketLifecycle =
        rt.lifecycle.where((e) => e is SocketConnected).listen((_) {
      // A new connection is in no rooms.
      _roomJoined = false;
      if (!ref.mounted || _openScreens == 0 || !state.showHome) return;
      _joinRoomIfNeeded();
      unawaited(syncFeed(force: true));
    });
    if (canJoinNow && rt.connected && state.showHome) {
      _joinRoomIfNeeded();
    }
  }

  void _joinRoomIfNeeded() {
    final rt = _rt;
    if (rt == null || !rt.connected || _roomJoined || _openScreens == 0 || !state.showHome) return;
    rt.emit('confessions:join');
    _roomJoined = true;
  }

  void _leaveRoom() {
    if (!_roomJoined) return;
    _roomJoined = false;
    _rt?.emit('confessions:leave');
  }

  void _onSocketEvent(SocketEvent event) {
    if (!ref.mounted || event.name != 'domainEvent') return;
    final map = JsonReader.mapOrNull(event.data);
    if (map == null || map['type']?.toString() != 'confession.reactions') {
      return;
    }
    final payload = JsonReader.mapOrNull(map['data']) ?? map;
    final confessionId = JsonReader.stringOrNull(payload, 'confessionId') ??
        JsonReader.stringOrNull(payload, 'id');
    if (confessionId == null || confessionId.isEmpty) return;

    // Never overwrite a card whose reaction mutation is still queued locally.
    if (ref.read(confessionReactionsProvider.notifier).isPending(confessionId)) {
      return;
    }
    final at = JsonReader.intOr(payload, 'at', 0);
    final counts = ConfessionReactionCounts.fromJson(payload['reactions']);
    _applySocketCounts(confessionId, counts: counts, at: at);
  }

  void _applySocketCounts(
    String confessionId, {
    required ConfessionReactionCounts counts,
    required int at,
  }) {
    _patch(id: confessionId, (c) {
      if (at > 0 && c.reactionsAt > 0 && at < c.reactionsAt) return c;
      final mine = c.myReaction;
      return c.copyWith(
        reactions: counts,
        // Nobody holds that reaction now: the user took it back elsewhere.
        myReaction: mine != null && counts.countFor(mine) == 0 ? null : mine,
        reactionsAt: at > 0 ? at : c.reactionsAt,
      );
    });
  }

  /// Changes one confession wherever it is shown. Every other one keeps its
  /// identity (so its card does not rebuild), and nothing at all is notified
  /// for a confession that is not loaded.
  void _patch(Confession Function(Confession c) change, {required String id}) {
    final focused = state.focused;
    final nextFocused = focused != null && focused.id == id ? change(focused) : focused;
    final index = state.items.indexWhere((c) => c.id == id);
    final nextItem = index < 0 ? null : change(state.items[index]);
    final itemChanged = nextItem != null && !identical(nextItem, state.items[index]);
    if (!itemChanged && identical(nextFocused, focused)) return;
    state = state.copyWith(
      focused: nextFocused,
      items: itemChanged ? List<Confession>.unmodifiable([...state.items]..[index] = nextItem) : null,
    );
  }

  String? _focusedId;

  Future<void> enterScreen({String? focusedConfessionId}) async {
    if (!ref.mounted) return;
    _focusedId = focusedConfessionId;
    if (focusedConfessionId != state.focusedId) {
      state = state.copyWith(
        focusedId: focusedConfessionId,
        focused: null,
        focusedMissing: false,
      );
    }
    // Without a campus the page shows the join flow; build() calls this again
    // when there is one.
    if (!_hasCampus) return;
    final epoch = _epoch;
    final hadFeed = state.feedLoaded;
    final focusing = focusedConfessionId == null || focusedConfessionId.isEmpty
        ? null
        : _loadFocused(focusedConfessionId);
    await _bootstrapOnce();
    if (_stale(epoch)) return;
    if (state.showHome) {
      _joinRoomIfNeeded();
      if (hadFeed) unawaited(syncFeed());
    }
    await focusing;
  }

  Future<void> _bootstrapOnce() {
    final running = _bootstrapFlight;
    if (running != null) return running;
    late final Future<void> flight;
    flight = _bootstrap().whenComplete(() {
      if (identical(_bootstrapFlight, flight)) _bootstrapFlight = null;
    });
    return _bootstrapFlight = flight;
  }

  Future<void> retryProfile() async {
    _bootstrapFlight = null;
    await enterScreen(focusedConfessionId: state.focusedId);
  }

  /// The profile and the first page, asked for together: neither waits for
  /// the other. For someone still choosing a name, the feed is then ready
  /// when they finish.
  Future<void> _bootstrap() async {
    final epoch = _epoch;
    final user = ref.read(sessionControllerProvider).user;
    if (user == null) return;
    final feed = state.feedLoaded ? null : _loadInitialFeed();
    // A chosen name never changes, so it is asked for once.
    if (state.profile == null) await _loadProfile(user.id, epoch);
    await feed;
  }

  Future<void> _loadProfile(String userId, int epoch) async {
    final flags = ref.read(localFlagsProvider);
    final asked = _api.confessions.getProfile();
    // Handled below; this only stops an early failure counting as unhandled.
    asked.ignore();
    final hasProfileHint = await flags.readString(hasProfileFlagKey(userId)) == '1';
    final deckSeen = await flags.readString(deckSeenFlagKey(userId)) == '1';
    if (_stale(epoch)) return;

    state = state.copyWith(
      hintHasProfile: hasProfileHint,
      step: deckSeen ? OnboardingStep.handle : OnboardingStep.deck,
      // An error on screen stays up while it is retried (no loading shell between).
      profileLoading: true,
    );

    try {
      final profile = await asked;
      if (_stale(epoch)) return;
      if (profile != null) {
        unawaited(flags.writeString(hasProfileFlagKey(userId), '1'));
        state = state.copyWith(
          profile: profile,
          hintHasProfile: true,
          confirmedNone: false,
          profileLoading: false,
          profileError: null,
        );
        _joinRoomIfNeeded();
      } else {
        unawaited(flags.remove(hasProfileFlagKey(userId)));
        state = state.copyWith(
          profile: null,
          hintHasProfile: false,
          confirmedNone: true,
          profileLoading: false,
          profileError: null,
        );
      }
    } on Object catch (err) {
      if (_stale(epoch)) return;
      state = state.copyWith(
        profileLoading: false,
        profileError: err,
      );
    }
  }

  Future<void> finishDeck() async {
    final uid = ref.read(sessionControllerProvider).user?.id;
    if (uid != null && uid.isNotEmpty) {
      unawaited(ref.read(localFlagsProvider).writeString(deckSeenFlagKey(uid), '1'));
    }
    state = state.copyWith(step: OnboardingStep.handle);
  }

  void backToDeck() {
    state = state.copyWith(step: OnboardingStep.deck);
  }

  void onProfileCreated(ConfessionProfile? profile) {
    if (profile != null) {
      state = state.copyWith(
        profile: profile,
        hintHasProfile: true,
        confirmedNone: false,
        profileLoading: false,
      );
      _joinRoomIfNeeded();
      unawaited(state.feedLoaded ? syncFeed(force: true) : _loadInitialFeed());
      if (state.focusedId != null && state.focusedId!.isNotEmpty) {
        unawaited(_loadFocused(state.focusedId!));
      }
    } else {
      unawaited(retryProfile());
    }
  }

  Future<void> _loadInitialFeed() {
    final running = _feedFlight;
    if (running != null) return running;
    late final Future<void> flight;
    flight = _fetchFirstPage().whenComplete(() {
      if (identical(_feedFlight, flight)) _feedFlight = null;
    });
    return _feedFlight = flight;
  }

  Future<void> _fetchFirstPage() async {
    final epoch = _epoch;
    // An error on screen stays up while it is retried (no skeleton between).
    state = state.copyWith(feedLoading: true);
    try {
      final page = await _api.confessions.list(limit: _confessionsPageSize);
      if (_stale(epoch)) return;
      _newest = page.confessions.isEmpty ? null : page.confessions.first;
      _lastSyncAt = DateTime.now();
      state = state.copyWith(
        items: page.confessions,
        nextCursor: page.nextCursor,
        feedLoading: false,
        feedLoaded: true,
        feedError: null,
      );
    } on Object catch (err) {
      if (_stale(epoch)) return;
      state = state.copyWith(feedLoading: false, feedError: err);
    }
  }

  /// Pull to refresh, and the retry after a failed first load.
  Future<void> refreshFeed() async {
    if (!ref.mounted) return;
    final epoch = _epoch;
    await _loadInitialFeed();
    if (_stale(epoch)) return;
    if (state.focusedId != null && state.focusedId!.isNotEmpty) {
      await _loadFocused(state.focusedId!);
    }
  }

  Future<void> loadMore() async {
    if (!ref.mounted ||
        state.feedLoading ||
        state.loadingMore ||
        !state.hasNextPage) {
      return;
    }
    // The list asks on every scrolled pixel near its end: after a failure,
    // not again at once.
    final failed = _loadMoreFailedAt;
    if (failed != null && DateTime.now().difference(failed) < _loadMoreRetryGap) return;
    final epoch = _epoch;
    final cursor = state.nextCursor;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await _api.confessions.list(
        limit: _confessionsPageSize,
        cursor: cursor,
      );
      if (_stale(epoch)) return;
      _loadMoreFailedAt = null;
      if (state.nextCursor != cursor) {
        // Refreshed meanwhile: this page no longer follows the list.
        state = state.copyWith(loadingMore: false);
        return;
      }
      final seen = {for (final c in state.items) c.id};
      final merged = [
        ...state.items,
        for (final c in page.confessions)
          if (seen.add(c.id)) c,
      ];
      state = state.copyWith(
        items: List<Confession>.unmodifiable(merged),
        nextCursor: page.nextCursor,
        loadingMore: false,
      );
    } on Object {
      if (_stale(epoch)) return;
      _loadMoreFailedAt = DateTime.now();
      state = state.copyWith(loadingMore: false);
    }
  }

  Future<void> _loadFocused(String id) async {
    final epoch = _epoch;
    for (final c in state.items) {
      if (c.id == id) {
        state = state.copyWith(focused: c, focusedLoading: false, focusedMissing: false);
        return;
      }
    }
    state = state.copyWith(focusedLoading: true, focusedMissing: false);
    try {
      final confession = await _api.confessions.getById(id);
      if (_stale(epoch) || state.focusedId != id) return;
      state = state.copyWith(
        focused: confession,
        focusedLoading: false,
        focusedMissing: false,
      );
    } on HttpFailure catch (err) {
      if (_stale(epoch) || state.focusedId != id) return;
      if (err.status == 404 || err.status == 403) {
        state = state.copyWith(
          focused: null,
          focusedLoading: false,
          focusedMissing: true,
        );
      } else {
        state = state.copyWith(focusedLoading: false);
      }
    } on Object {
      if (!_stale(epoch) && state.focusedId == id) state = state.copyWith(focusedLoading: false);
    }
  }

  Future<void> syncFeed({bool force = false}) async {
    if (!ref.mounted || !state.showHome || !state.feedLoaded) return;
    final now = DateTime.now();
    if (!force &&
        _lastSyncAt != null &&
        now.difference(_lastSyncAt!) < _syncThrottle) {
      return;
    }
    _lastSyncAt = now;

    final newest = _newest;
    if (newest == null) {
      // Nothing held from the server yet: the first page is the catch-up.
      await _loadInitialFeed();
      return;
    }
    final epoch = _epoch;
    final ids = {
      if (state.focused != null) state.focused!.id,
      for (final c in state.items) c.id,
    }.take(_syncMaxIds).toList(growable: false);
    try {
      final res = await _api.confessions.sync(
        // The feed's own cursor form, as the server sends it in `nextCursor`.
        after: '${newest.createdAt.toUtc().toIso8601String()}|${newest.id}',
        ids: ids,
      );
      if (_stale(epoch)) return;
      if (res.hasMoreNewer) {
        await _loadInitialFeed();
        return;
      }
      if (res.newer.isNotEmpty) _newest = res.newer.first;
      final goneSet = res.gone.toSet();
      final pendingNotifier = ref.read(confessionReactionsProvider.notifier);

      final updatedList = <Confession>[];
      final existingIds = <String>{};
      for (final newer in res.newer) {
        if (!goneSet.contains(newer.id) && existingIds.add(newer.id)) {
          updatedList.add(newer);
        }
      }
      for (final item in state.items) {
        if (goneSet.contains(item.id) || !existingIds.add(item.id)) continue;
        final syncedState = res.states[item.id];
        if (syncedState != null && !pendingNotifier.isPending(item.id)) {
          updatedList.add(_withState(item, syncedState));
        } else {
          updatedList.add(item);
        }
      }

      var nextFocused = state.focused;
      var focusedGone = state.focusedMissing;
      if (nextFocused != null && goneSet.contains(nextFocused.id)) {
        nextFocused = null;
        focusedGone = true;
      } else if (nextFocused != null &&
          res.states.containsKey(nextFocused.id) &&
          !pendingNotifier.isPending(nextFocused.id)) {
        nextFocused = _withState(nextFocused, res.states[nextFocused.id]!);
      }

      state = state.copyWith(
        items: List<Confession>.unmodifiable(updatedList),
        focused: nextFocused,
        focusedMissing: focusedGone,
      );
    } on Object {
      // Background catch-up is best-effort.
    }
  }

  /// [c] itself when nothing changed, so its card does not rebuild.
  static Confession _withState(Confession c, ConfessionReactionState s) =>
      c.reactions == s.reactions && c.myReaction == s.myReaction
          ? c
          : c.copyWith(reactions: s.reactions, myReaction: s.myReaction);

  void setComposerDraft(String text) {
    state = state.copyWith(composerDraft: text);
  }

  void prependCreated(Confession created) {
    final seen = {created.id};
    final merged = [
      created,
      for (final c in state.items)
        if (seen.add(c.id)) c,
    ];
    state = state.copyWith(
      items: List<Confession>.unmodifiable(merged),
      composerDraft: '',
    );
  }

  Future<void> deleteConfession(String id) async {
    try {
      await _api.confessions.delete(id);
    } on HttpFailure catch (failure) {
      // Already gone, which is what was asked for.
      if (!failure.isNotFound) rethrow;
    }
    if (ref.mounted) removeLocal(id);
  }

  void removeLocal(String id) {
    state = state.copyWith(
      items: List<Confession>.unmodifiable([
        for (final c in state.items)
          if (c.id != id) c,
      ]),
      focused: state.focused?.id == id ? null : state.focused,
    );
  }

  void applyOptimisticReaction(
    String id, {
    required ConfessionReactionCounts reactions,
    required ConfessionReactionKey? myReaction,
  }) {
    _patch(id: id, (c) => c.copyWith(reactions: reactions, myReaction: myReaction));
  }

  void applyConfirmedReactionState(
    String id, {
    required ConfessionReactionState stateValue,
  }) {
    applyOptimisticReaction(
      id,
      reactions: stateValue.reactions,
      myReaction: stateValue.myReaction,
    );
  }

  /// Exposed cleanly for tests & duplicate_confession recovery.
  void clearHandleMissing() {
    final uid = ref.read(sessionControllerProvider).user?.id;
    if (uid != null && uid.isNotEmpty) {
      unawaited(ref.read(localFlagsProvider).remove(hasProfileFlagKey(uid)));
    }
    state = state.copyWith(
      profile: null,
      hintHasProfile: false,
      confirmedNone: true,
    );
  }
}
