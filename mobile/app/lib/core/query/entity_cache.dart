import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
/// alive (`PagedNotifier.retain`); a screen showing one entity watches it. It is
/// kept [policy]'s cache time after the last of them goes.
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
  CachePolicy get withoutRefetch =>
      CachePolicy(staleTime: staleTime, cacheTime: cacheTime, refetchOnResume: false, refetchOnReconnect: false);
}
