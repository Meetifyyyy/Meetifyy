import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';

const Duration _rosterCoalesceDelay = Duration(milliseconds: 1500);
const Duration _rosterAckTimeout = Duration(seconds: 10);

@immutable
class SearchingNowState {
  const SearchingNowState({
    this.people = const <SearchingNowEntry>[],
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  final List<SearchingNowEntry> people;
  final bool loading;
  final bool loaded;
  final String? error;

  SearchingNowState copyWith({
    List<SearchingNowEntry>? people,
    bool? loading,
    bool? loaded,
    Object? error = _sentinel,
  }) =>
      SearchingNowState(
        people: people ?? this.people,
        loading: loading ?? this.loading,
        loaded: loaded ?? this.loaded,
        error: identical(error, _sentinel) ? this.error : error as String?,
      );
}

final searchingNowProvider =
    NotifierProvider.autoDispose<SearchingNowController, SearchingNowState>(
  SearchingNowController.new,
);

/// Live Instant Match roster (`useSearchingNow.js`):
/// emits `queue:list` (which joins `im:roster`), coalesces `queue:changed`
/// notifications at 1500 ms trailing edge, and refreshes on reconnect.
class SearchingNowController extends Notifier<SearchingNowState> {
  StreamSubscription<SocketEvent>? _eventSub;
  StreamSubscription<SocketLifecycle>? _lcSub;
  Timer? _coalesceTimer;
  int _gen = 0;

  @override
  SearchingNowState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final rt = ref.watch(realtimeProvider);
    unawaited(_eventSub?.cancel());
    unawaited(_lcSub?.cancel());
    _coalesceTimer?.cancel();
    if (rt != null) {
      _eventSub = rt.events.listen((ev) {
        if (ev.name == 'queue:changed') _scheduleCoalescedRefresh();
      });
      _lcSub = rt.lifecycle.listen((lc) {
        if (lc is SocketConnected) unawaited(refresh(silent: true));
      });
    }
    ref.onDispose(() {
      unawaited(_eventSub?.cancel());
      unawaited(_lcSub?.cancel());
      _coalesceTimer?.cancel();
    });
    unawaited(Future<void>.microtask(refresh));
    return const SearchingNowState(loading: true);
  }

  void _scheduleCoalescedRefresh() {
    _coalesceTimer?.cancel();
    _coalesceTimer = Timer(_rosterCoalesceDelay, () {
      if (ref.mounted) unawaited(refresh(silent: true));
    });
  }

  Future<void> refresh({bool silent = false}) async {
    final rt = ref.read(realtimeProvider);
    if (rt == null || !rt.connected) {
      state = state.copyWith(
        loading: false,
        error: state.loaded ? null : 'Connect to see who is searching.',
      );
      return;
    }
    final gen = ++_gen;
    if (!silent) state = state.copyWith(loading: true, error: null);
    try {
      final raw = await rt.emitWithAck('queue:list', const [{}], _rosterAckTimeout);
      if (!ref.mounted || gen != _gen) return;
      final first = raw.isNotEmpty && raw.first is Map
          ? (raw.first as Map).cast<String, Object?>()
          : const <String, Object?>{};
      if (first['status'] != 'ok') {
        state = state.copyWith(
          loading: false,
          error: first['error']?.toString() ?? "Couldn't load roster.",
        );
        return;
      }
      final meId = ref.read(sessionControllerProvider).user?.id;
      final people = <SearchingNowEntry>[
        for (final item in JsonReader.listOrEmpty(first['people']))
          if (item is Map) SearchingNowEntry.fromJson(item),
      ].where((e) => meId == null || e.user.id != meId).toList(growable: false);

      state = SearchingNowState(
        people: List<SearchingNowEntry>.unmodifiable(people),
        loading: false,
        loaded: true,
      );
    } on Object {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(
        loading: false,
        error: state.loaded ? null : "Couldn't load who is searching.",
      );
    }
  }
}

const Object _sentinel = Object();
