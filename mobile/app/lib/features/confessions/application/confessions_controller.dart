import 'dart:async';
import 'dart:convert';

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
  Future<void>? _bootstrapFlight;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  ConfessionsState build() {
    ref.watch(
      sessionControllerProvider.select((s) => (s.user?.id, s.user?.collegeId)),
    );
    ref.watch(
      campusAffiliationProvider.select(
        (s) => s.status?.affiliation?.isActive,
      ),
    );
    ref.listen<RealtimeService?>(realtimeProvider, (_, next) {
      _bindSocket(next);
    });
    ref.listen<bool>(onlineProvider, (prev, next) {
      if (prev == false && next == true && state.showHome) {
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
    _bindSocket(ref.read(realtimeProvider), canJoinNow: false);
    return const ConfessionsState();
  }

  void _onAppShow() {
    final hidden = _hiddenAt;
    _hiddenAt = null;
    if (!ref.mounted || !state.showHome) return;
    if (hidden != null &&
        DateTime.now().difference(hidden) >= _backgroundSyncThreshold) {
      unawaited(syncFeed(force: true));
    }
  }

  void leaveScreen() => _leaveRoom();

  void _bindSocket(RealtimeService? rt, {bool canJoinNow = true}) {
    unawaited(_socketEvents?.cancel() ?? Future<void>.value());
    unawaited(_socketLifecycle?.cancel() ?? Future<void>.value());
    _roomJoined = false;
    if (rt == null) return;
    _socketEvents = rt.events.listen(_onSocketEvent);
    _socketLifecycle =
        rt.lifecycle.where((e) => e is SocketConnected).listen((_) {
      if (!ref.mounted || !state.showHome) return;
      _joinRoomIfNeeded();
      unawaited(syncFeed(force: true));
    });
    if (canJoinNow && rt.connected && state.showHome) {
      _joinRoomIfNeeded();
    }
  }

  void _joinRoomIfNeeded() {
    final rt = ref.read(realtimeProvider);
    if (rt == null || !rt.connected || _roomJoined || !state.showHome) return;
    rt.emit('confessions:join');
    _roomJoined = true;
  }

  void _leaveRoom() {
    if (!_roomJoined) return;
    _roomJoined = false;
    try {
      ref.read(realtimeProvider)?.emit('confessions:leave');
    } on Object {
      // Unmounted/disconnected safely.
    }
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
    Confession? updateOne(Confession? c) {
      if (c == null || c.id != confessionId) return c;
      if (at > 0 && c.reactionsAt > 0 && at < c.reactionsAt) return c;
      return c.copyWith(reactions: counts, reactionsAt: at > 0 ? at : c.reactionsAt);
    }

    state = state.copyWith(
      focused: updateOne(state.focused),
      items: List<Confession>.unmodifiable([
        for (final c in state.items) updateOne(c)!,
      ]),
    );
  }

  Future<void> enterScreen({String? focusedConfessionId}) async {
    if (!ref.mounted) return;
    final focusChanged = focusedConfessionId != state.focusedId;
    if (focusChanged) {
      state = state.copyWith(
        focusedId: focusedConfessionId,
        focused: null,
        focusedMissing: false,
      );
    }
    await (_bootstrapFlight ??=
        _bootstrap().whenComplete(() => _bootstrapFlight = null));
    if (!ref.mounted) return;
    if (state.showHome) {
      _joinRoomIfNeeded();
      if (!state.feedLoaded) {
        await _loadInitialFeed();
      } else {
        unawaited(syncFeed());
      }
      if (focusedConfessionId != null && focusedConfessionId.isNotEmpty) {
        await _loadFocused(focusedConfessionId);
      }
    }
  }

  Future<void> retryProfile() async {
    _bootstrapFlight = null;
    await enterScreen(focusedConfessionId: state.focusedId);
  }

  Future<void> _bootstrap() async {
    final user = ref.read(sessionControllerProvider).user;
    if (user == null) return;
    final flags = ref.read(localFlagsProvider);
    final hasProfileHint =
        await flags.readString(hasProfileFlagKey(user.id)) == '1';
    final deckSeen = await flags.readString(deckSeenFlagKey(user.id)) == '1';
    if (!ref.mounted) return;

    state = state.copyWith(
      hintHasProfile: hasProfileHint,
      step: deckSeen ? OnboardingStep.handle : OnboardingStep.deck,
      profileLoading: state.profile == null,
      profileError: null,
    );

    if (state.showHome && !state.feedLoaded) {
      unawaited(_loadInitialFeed());
    }

    try {
      final profile = await _api.confessions.getProfile();
      if (!ref.mounted) return;
      if (profile != null) {
        unawaited(flags.writeString(hasProfileFlagKey(user.id), '1'));
        state = state.copyWith(
          profile: profile,
          hintHasProfile: true,
          confirmedNone: false,
          profileLoading: false,
          profileError: null,
        );
        _joinRoomIfNeeded();
      } else {
        unawaited(flags.remove(hasProfileFlagKey(user.id)));
        state = state.copyWith(
          profile: null,
          hintHasProfile: false,
          confirmedNone: true,
          profileLoading: false,
          profileError: null,
        );
      }
    } on Object catch (err) {
      if (!ref.mounted) return;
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
      unawaited(_loadInitialFeed());
      if (state.focusedId != null && state.focusedId!.isNotEmpty) {
        unawaited(_loadFocused(state.focusedId!));
      }
    } else {
      unawaited(retryProfile());
    }
  }

  Future<void> _loadInitialFeed() async {
    if (!ref.mounted || state.feedLoading) return;
    state = state.copyWith(feedLoading: true, feedError: null);
    try {
      final page = await _api.confessions.list(limit: _confessionsPageSize);
      if (!ref.mounted) return;
      state = state.copyWith(
        items: page.confessions,
        nextCursor: page.nextCursor,
        feedLoading: false,
        feedLoaded: true,
      );
    } on Object catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(feedLoading: false, feedError: err);
    }
  }

  Future<void> refreshFeed() async {
    if (!ref.mounted) return;
    await _loadInitialFeed();
    await syncFeed(force: true);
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
    state = state.copyWith(loadingMore: true);
    try {
      final page = await _api.confessions.list(
        limit: _confessionsPageSize,
        cursor: state.nextCursor,
      );
      if (!ref.mounted) return;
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
      if (ref.mounted) state = state.copyWith(loadingMore: false);
    }
  }

  Future<void> _loadFocused(String id) async {
    for (final c in state.items) {
      if (c.id == id) {
        state = state.copyWith(focused: c, focusedLoading: false, focusedMissing: false);
        return;
      }
    }
    state = state.copyWith(focusedLoading: true, focusedMissing: false);
    try {
      final confession = await _api.confessions.getById(id);
      if (!ref.mounted) return;
      state = state.copyWith(
        focused: confession,
        focusedLoading: false,
        focusedMissing: false,
      );
    } on HttpFailure catch (err) {
      if (!ref.mounted) return;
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
      if (ref.mounted) state = state.copyWith(focusedLoading: false);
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

    final top = state.items.isNotEmpty ? state.items.first : null;
    final afterCursor = top == null
        ? null
        : base64Encode(
            utf8.encode('${top.createdAt.toUtc().toIso8601String()}|${top.id}'),
          );
    final ids = [
      for (final c in state.items) c.id,
      if (state.focused != null) state.focused!.id,
    ];
    try {
      final res = await _api.confessions.sync(after: afterCursor, ids: ids);
      if (!ref.mounted) return;
      if (res.hasMoreNewer) {
        await _loadInitialFeed();
        return;
      }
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
          updatedList.add(
            item.copyWith(
              reactions: syncedState.reactions,
              myReaction: syncedState.myReaction,
            ),
          );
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
        final s = res.states[nextFocused.id]!;
        nextFocused = nextFocused.copyWith(
          reactions: s.reactions,
          myReaction: s.myReaction,
        );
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
    await _api.confessions.delete(id);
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
    Confession? patch(Confession? c) => (c != null && c.id == id)
        ? c.copyWith(reactions: reactions, myReaction: myReaction)
        : c;
    state = state.copyWith(
      focused: patch(state.focused),
      items: List<Confession>.unmodifiable([
        for (final c in state.items) patch(c)!,
      ]),
    );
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
