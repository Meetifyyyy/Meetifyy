import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import 'confessions_controller.dart';

const Duration _reactionDebounce = Duration(milliseconds: 250);

class _PendingReactionEntry {
  _PendingReactionEntry({
    required this.confirmedCounts,
    required this.confirmedMine,
    required this.desired,
  });

  ConfessionReactionCounts confirmedCounts;
  ConfessionReactionKey? confirmedMine;
  ConfessionReactionKey? desired;
  Timer? timer;
  bool inFlight = false;
  bool dirty = false;
}

final confessionReactionsProvider =
    NotifierProvider<ConfessionReactionsController, Set<String>>(
  ConfessionReactionsController.new,
);

/// Optimistic per-confession reaction mutator with 250 ms coalescing, serialized
/// 1 in-flight request per confession ID, lifecycle pause flush, and 404 eviction
/// (`useConfessionReactions`).
class ConfessionReactionsController extends Notifier<Set<String>> {
  final Map<String, _PendingReactionEntry> _entries =
      <String, _PendingReactionEntry>{};
  AppLifecycleListener? _lifecycle;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  Set<String> build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _clearAll();
    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(
      onPause: flushAll,
      onInactive: flushAll,
    );
    ref.onDispose(() {
      _clearAll();
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    return const <String>{};
  }

  void _clearAll() {
    for (final entry in _entries.values) {
      entry.timer?.cancel();
    }
    _entries.clear();
  }

  bool isPending(String confessionId) => _entries.containsKey(confessionId);

  /// Cycles or toggles [nextReaction] optimistically, then debounces for 250 ms
  /// before flushing to the API. Cancels cleanly with zero HTTP if the user
  /// returns to their server-confirmed choice before the timer fires.
  void react(Confession confession, ConfessionReactionKey? nextReaction) {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }

    final existing = _entries[confession.id];
    final entry = existing ??
        _PendingReactionEntry(
          confirmedCounts: confession.reactions,
          confirmedMine: confession.myReaction,
          desired: confession.myReaction,
        );
    _entries[confession.id] = entry;

    final prevDisplayed = confession.myReaction;
    final optimisticCounts = _applyTransition(
      confession.reactions,
      from: prevDisplayed,
      to: nextReaction,
    );
    entry.desired = nextReaction;

    ref.read(confessionsProvider.notifier).applyOptimisticReaction(
          confession.id,
          reactions: optimisticCounts,
          myReaction: nextReaction,
        );

    entry.timer?.cancel();
    entry.timer = null;

    if (entry.inFlight) {
      entry.dirty = true;
      _syncPendingState();
      return;
    }

    if (entry.desired == entry.confirmedMine) {
      _entries.remove(confession.id);
      _syncPendingState();
      return;
    }

    entry.dirty = false;
    entry.timer = Timer(_reactionDebounce, () {
      unawaited(_flushOne(confession.id));
    });
    _syncPendingState();
  }

  void flushAll() {
    final ids = _entries.keys.toList(growable: false);
    for (final id in ids) {
      final entry = _entries[id];
      if (entry?.timer != null) {
        entry!.timer!.cancel();
        entry.timer = null;
        unawaited(_flushOne(id));
      }
    }
  }

  Future<void> _flushOne(String confessionId) async {
    final entry = _entries[confessionId];
    if (entry == null || entry.inFlight) return;
    entry.timer?.cancel();
    entry.timer = null;

    if (entry.desired == entry.confirmedMine) {
      _entries.remove(confessionId);
      _syncPendingState();
      return;
    }

    final sentDesired = entry.desired;
    entry.inFlight = true;
    entry.dirty = false;
    _syncPendingState();

    try {
      final res = sentDesired == null
          ? await _api.confessions.removeReaction(confessionId)
          : await _api.confessions.setReaction(confessionId, sentDesired);
      if (_dropped(confessionId, entry)) return;
      entry.confirmedCounts = res.reactions;
      entry.confirmedMine = res.myReaction;
      entry.inFlight = false;

      if (entry.dirty && entry.desired != entry.confirmedMine) {
        entry.dirty = false;
        unawaited(_flushOne(confessionId));
        return;
      }

      _entries.remove(confessionId);
      _syncPendingState();
      ref.read(confessionsProvider.notifier).applyConfirmedReactionState(
            confessionId,
            stateValue: res,
          );
    } on HttpFailure catch (err) {
      entry.inFlight = false;
      if (_dropped(confessionId, entry)) return;
      if (err.status == 404) {
        _entries.remove(confessionId);
        _syncPendingState();
        ref.read(confessionsProvider.notifier).removeLocal(confessionId);
        ref.read(toastsProvider).error('That confession is no longer available.');
        return;
      }
      _rollback(confessionId, entry);
      ref.read(toastsProvider).error(
            err.message.isNotEmpty
                ? err.message
                : "Couldn't update that. Try again.",
          );
    } on Object {
      entry.inFlight = false;
      if (_dropped(confessionId, entry)) return;
      _rollback(confessionId, entry);
      ref.read(toastsProvider).error("Couldn't update that. Try again.");
    }
  }

  /// Whether [entry] is no longer ours to settle: the account changed while
  /// its request was out, and the answer is the previous account's.
  bool _dropped(String confessionId, _PendingReactionEntry entry) =>
      !ref.mounted || !identical(_entries[confessionId], entry);

  void _rollback(String confessionId, _PendingReactionEntry entry) {
    _entries.remove(confessionId);
    _syncPendingState();
    ref.read(confessionsProvider.notifier).applyOptimisticReaction(
          confessionId,
          reactions: entry.confirmedCounts,
          myReaction: entry.confirmedMine,
        );
  }

  void _syncPendingState() {
    if (ref.mounted) state = Set<String>.unmodifiable(_entries.keys);
  }

  static ConfessionReactionCounts _applyTransition(
    ConfessionReactionCounts current, {
    required ConfessionReactionKey? from,
    required ConfessionReactionKey? to,
  }) {
    if (from == to) return current;
    var next = current;
    if (from != null) next = next.adjusted(from, -1);
    if (to != null) next = next.adjusted(to, 1);
    return next;
  }
}
