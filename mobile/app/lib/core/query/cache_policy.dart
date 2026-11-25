import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/connectivity.dart';

/// How long a query's result is fresh and how long it is kept: the web's
/// QueryClient defaults (main.jsx), per resource where the web sets its own.
@immutable
class CachePolicy {
  const CachePolicy({
    this.staleTime = const Duration(minutes: 5),
    this.cacheTime = const Duration(minutes: 30),
    this.refetchOnResume = true,
    this.refetchOnReconnect = true,
    this.refetchOnListen = true,
  });

  /// `staleTime: 5 min`, `gcTime: 30 min`, refetched on focus and reconnect.
  static const standard = CachePolicy();

  /// Infinite lists: never refetched behind the person's back (their pages
  /// would reorder under the finger); the screen refreshes them on purpose.
  static const list = CachePolicy(refetchOnResume: false, refetchOnReconnect: false);

  /// A result younger than this is used as is.
  final Duration staleTime;

  /// Kept this long after the last screen using it goes.
  final Duration cacheTime;

  /// Refetched, when stale, as the app returns to the foreground
  /// (`refetchOnWindowFocus`).
  final bool refetchOnResume;

  /// Refetched, when stale, when the network comes back.
  final bool refetchOnReconnect;

  /// Refetched, when stale, when a screen starts using it again. False for
  /// what has no fetch of its own (an entity cache): rebuilding it would only
  /// empty it.
  final bool refetchOnListen;
}

/// Why queries look again (the web's focus and online managers).
enum QuerySignal { resumed, reconnected }

/// The latest [QuerySignal], a new [QuerySignalEvent] each time.
final querySignalsProvider = NotifierProvider<QuerySignals, QuerySignalEvent?>(QuerySignals.new);

@immutable
class QuerySignalEvent {
  const QuerySignalEvent(this.signal, this.serial);

  final QuerySignal signal;
  final int serial;
}

class QuerySignals extends Notifier<QuerySignalEvent?> {
  int _serial = 0;

  @override
  QuerySignalEvent? build() {
    final lifecycle = AppLifecycleListener(onResume: () => emit(QuerySignal.resumed));
    ref.onDispose(lifecycle.dispose);
    ref.listen<int>(reconnectEpochProvider, (previous, next) {
      if (previous != null && next != previous) emit(QuerySignal.reconnected);
    });
    return null;
  }

  /// Tells every query (exposed for tests and for screens that know better,
  /// such as a pull that brings a list back).
  void emit(QuerySignal signal) => state = QuerySignalEvent(signal, ++_serial);
}

/// Applies a [CachePolicy] to a provider, from its `build`:
///
///     final profileProvider = FutureProvider.autoDispose.family<Profile, String>((ref, name) {
///       ref.usePolicy(CachePolicy.standard);
///       return ref.read(profilesApiProvider).byUsername(name);
///     });
///
/// - kept [CachePolicy.cacheTime] after its last listener goes;
/// - when it is listened to again, when the app returns to the foreground or
///   when the network comes back, refetched if older than
///   [CachePolicy.staleTime], keeping its data on screen meanwhile
///   (`invalidateSelf(asReload: true)`: stale while revalidating).
///
/// Use on auto-dispose providers; a provider that is never disposed keeps its
/// data for the session anyway.
extension QueryRef on Ref {
  void usePolicy(CachePolicy policy, {DateTime Function()? clock}) {
    final now = clock ?? DateTime.now;
    final fetchedAt = now();
    bool stale() => now().difference(fetchedAt) >= policy.staleTime;
    void refetchIfStale() {
      if (mounted && stale()) invalidateSelf(asReload: true);
    }

    final link = keepAlive();
    Timer? release;
    onCancel(() {
      release?.cancel();
      release = Timer(policy.cacheTime, link.close);
    });
    onResume(() {
      release?.cancel();
      // A life-cycle callback may not invalidate (Riverpod asserts): look
      // once it has returned.
      if (policy.refetchOnListen) scheduleMicrotask(refetchIfStale);
    });
    onDispose(() => release?.cancel());

    if (policy.refetchOnResume || policy.refetchOnReconnect) {
      listen<QuerySignalEvent?>(querySignalsProvider, (_, event) {
        switch (event?.signal) {
          case QuerySignal.resumed when policy.refetchOnResume:
          case QuerySignal.reconnected when policy.refetchOnReconnect:
            refetchIfStale();
          case _:
            break;
        }
      });
    }
  }
}
