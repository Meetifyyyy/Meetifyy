import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import 'cache_policy.dart';

/// One entity, one cache (03-architecture.md §5): a post, a user, a
/// conversation or a community lives once, in a family provider keyed by its
/// id, and every list holds ids. A like patches one place and every card
/// showing that post follows (the web's postCache.js, likeSync.js, users map).
///
/// A feature declares its family over a subclass:
///
///     final postProvider = NotifierProvider.autoDispose.family<PostEntity, Post?, String>(PostEntity.new);
///
///     class PostEntity extends EntityNotifier<Post> {
///       PostEntity(super.id);
///     }
///
/// Lists [put] what they fetch and keep the ids they hold alive while they are
/// alive ([EntityRetainer]); a screen showing one entity watches it. It is
/// kept [policy]'s cache time after the last of them goes, and is never
/// rebuilt when it is used again: an entity has no fetch of its own, so a
/// rebuild would only empty it (Home's posts vanished that way, 2026-11-25).
abstract class EntityNotifier<V> extends Notifier<V?> {
  EntityNotifier(this.id);

  final Object id;

  /// How long the entity outlives its last listener.
  CachePolicy get policy => CachePolicy.standard;

  @override
  V? build() {
    ref.usePolicy(policy.withoutRefetch);
    return null;
  }

  /// The entity as the server (or a socket event) just described it.
  void put(V value) => state = value;

  /// Changes the entity now (an optimistic write) and returns how to take the
  /// change back. The undo restores the previous value only if nothing has
  /// replaced the patched one meanwhile: a newer server or socket value wins.
  VoidCallback patch(V Function(V current) change) {
    final before = state;
    if (before == null) return () {};
    final after = change(before);
    state = after;
    return () {
      if (ref.mounted && identical(state, after)) state = before;
    };
  }
}

extension on CachePolicy {
  /// Entities are written by lists and sockets, not fetched on their own.
  CachePolicy get withoutRefetch => CachePolicy(
        staleTime: staleTime,
        cacheTime: cacheTime,
        refetchOnResume: false,
        refetchOnReconnect: false,
        refetchOnListen: false,
      );
}

/// Keeps alive the entities a list holds, for as long as the list holds them
/// (the web's post cache keeps every post a feed lists). Without it, a post the
/// list still shows but no card has drawn for [CachePolicy.cacheTime] (far down
/// the feed, or the feed off screen) is dropped and its card draws nothing.
///
///     late EntityRetainer<String> _retained;
///     HomeFeedState build() {
///       _retained = EntityRetainer(ref, postEntityProvider.call);
///       listenSelf((_, next) => _retained.hold(next.postIds));
///       ...
///
/// Its subscriptions belong to [ref]: they end when the list's provider is
/// rebuilt or disposed.
class EntityRetainer<K> {
  EntityRetainer(this._ref, this._entity);

  final Ref _ref;
  final ProviderListenable<Object?> Function(K id) _entity;
  final _held = <K, ProviderSubscription<Object?>>{};

  /// The ids the list holds now: new ones are kept alive, dropped ones let go.
  void hold(Iterable<K> ids) {
    if (!_ref.mounted) return;
    final wanted = ids.toSet();
    for (final id in _held.keys.where((id) => !wanted.contains(id)).toList()) {
      _held.remove(id)!.close();
    }
    for (final id in wanted) {
      _held.putIfAbsent(id, () => _ref.listen<Object?>(_entity(id), (_, _) {}));
    }
  }

  /// The ids currently kept alive (tests).
  @visibleForTesting
  Set<K> get held => _held.keys.toSet();
}
