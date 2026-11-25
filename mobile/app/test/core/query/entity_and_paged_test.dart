import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/query/cache_policy.dart';
import 'package:meetifyy/core/query/entity_cache.dart';
import 'package:meetifyy/core/query/optimistic.dart';
import 'package:meetifyy/core/query/paged_notifier.dart';

class _Post extends EntityNotifier<({String id, bool liked, int likes})> {
  _Post(super.id);
}

final _postProvider = NotifierProvider.autoDispose.family<_Post, ({String id, bool liked, int likes})?, String>(
  _Post.new,
);

/// Stale at once and dropped at once without a listener: the worst case of
/// the real policy (5 min stale, 30 min kept), without waiting for it.
class _EagerPost extends EntityNotifier<({String id, bool liked, int likes})> {
  _EagerPost(super.id);

  @override
  CachePolicy get policy => const CachePolicy(staleTime: Duration.zero, cacheTime: Duration.zero);
}

final _eagerPostProvider =
    NotifierProvider.autoDispose.family<_EagerPost, ({String id, bool liked, int likes})?, String>(
  _EagerPost.new,
);

/// Stale at once, kept an hour: a post used again after its stale time.
class _StalePost extends EntityNotifier<({String id, bool liked, int likes})> {
  _StalePost(super.id);

  @override
  CachePolicy get policy => const CachePolicy(staleTime: Duration.zero, cacheTime: Duration(hours: 1));
}

final _stalePostProvider =
    NotifierProvider.autoDispose.family<_StalePost, ({String id, bool liked, int likes})?, String>(
  _StalePost.new,
);

/// A list of post ids that keeps its posts alive (Home, Saved).
class _IdList extends Notifier<List<String>> {
  @override
  List<String> build() {
    final retained = EntityRetainer<String>(ref, _eagerPostProvider.call);
    listenSelf((_, next) => retained.hold(next));
    return const [];
  }

  void set(List<String> ids) => state = ids;
}

final _idListProvider = NotifierProvider<_IdList, List<String>>(_IdList.new);

/// Pages of ints, 3 per page, ending after 7; [gate] holds a page.
class _Numbers extends PagedNotifier<int> {
  static Completer<void>? gate;
  static StateError? failWith;
  static int fetches = 0;

  @override
  Future<PageResult<int>> fetchPage(Object? cursor) async {
    fetches++;
    await gate?.future;
    final error = failWith;
    if (error != null) throw error;
    final start = (cursor as int?) ?? 0;
    // Each page repeats the previous page's last item, as an overlapping window does.
    final from = start == 0 ? 0 : start - 1;
    final items = [for (var i = from; i < start + 3 && i < 7; i++) i];
    final next = start + 3 < 7 ? start + 3 : null;
    return PageResult(items, next: next);
  }
}

final _numbersProvider = AsyncNotifierProvider<_Numbers, PagedState<int>>(_Numbers.new);

void main() {
  group('EntityNotifier', () {
    test('one value per id; a patch is undone only if nothing replaced it', () {
      final container = ProviderContainer.test();
      container.listen(_postProvider('a'), (_, _) {});
      final post = container.read(_postProvider('a').notifier)..put((id: 'a', liked: false, likes: 3));
      final undo = post.patch((p) => (id: p.id, liked: true, likes: p.likes + 1));
      expect(container.read(_postProvider('a'))!.likes, 4);
      undo();
      expect(container.read(_postProvider('a'))!.likes, 3);
      final undoAgain = post.patch((p) => (id: p.id, liked: true, likes: 4));
      // A socket event lands with the server's count before the failure.
      post.put((id: 'a', liked: true, likes: 9));
      undoAgain();
      expect(container.read(_postProvider('a'))!.likes, 9);
      expect(container.read(_postProvider('b')), isNull);
    });

    test('a post used again after it went stale keeps its value (it is never rebuilt empty)', () async {
      // Home's cards stop watching their posts when Home leaves the screen;
      // back after the stale time, the posts must still be there. They were
      // rebuilt to null instead, and Home drew nothing (2026-11-25).
      final container = ProviderContainer.test();
      final card = container.listen(_stalePostProvider('a'), (_, _) {});
      container.read(_stalePostProvider('a').notifier).put((id: 'a', liked: false, likes: 3));
      card.close(); // Home left the screen
      await Future<void>.delayed(const Duration(milliseconds: 5));

      container.listen(_stalePostProvider('a'), (_, _) {}); // and came back
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(container.read(_stalePostProvider('a'))?.likes, 3);
    });

    test('a list keeps the posts it lists alive, and lets go of the ones it drops', () async {
      final container = ProviderContainer.test();
      container.listen(_idListProvider, (_, _) {});
      for (final id in ['a', 'b']) {
        final card = container.listen(_eagerPostProvider(id), (_, _) {});
        container.read(_eagerPostProvider(id).notifier).put((id: id, liked: false, likes: 1));
        container.read(_idListProvider.notifier).set(['a', 'b']);
        card.close(); // the card scrolled away
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(container.read(_eagerPostProvider('a'))?.likes, 1);
      expect(container.read(_eagerPostProvider('b'))?.likes, 1);

      container.read(_idListProvider.notifier).set(['a']);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(container.read(_eagerPostProvider('a'))?.likes, 1);
      expect(container.read(_eagerPostProvider('b').exists), isFalse);
    });

    test('optimistic: kept on success, rolled back on failure (rethrown)', () async {
      final container = ProviderContainer.test();
      container.listen(_postProvider('a'), (_, _) {});
      final post = container.read(_postProvider('a').notifier)..put((id: 'a', liked: false, likes: 3));
      await optimistic(apply: () => post.patch((p) => (id: p.id, liked: true, likes: 4)), request: () async => 'ok');
      expect(container.read(_postProvider('a'))!.liked, isTrue);
      await expectLater(
        optimistic(
          apply: () => post.patch((p) => (id: p.id, liked: false, likes: 3)),
          request: () async => throw StateError('no'),
        ),
        throwsStateError,
      );
      expect(container.read(_postProvider('a'))!.liked, isTrue);
    });
  });

  group('PagedNotifier', () {
    setUp(() {
      _Numbers.gate = null;
      _Numbers.failWith = null;
      _Numbers.fetches = 0;
    });

    test('first page, then the next ones appended without repeats, to the end', () async {
      final container = ProviderContainer.test();
      container.listen(_numbersProvider, (_, _) {});
      var state = await container.read(_numbersProvider.future);
      expect(state.items, [0, 1, 2]);
      expect(state.hasMore, isTrue);
      final list = container.read(_numbersProvider.notifier);
      await list.loadMore();
      await list.loadMore();
      state = container.read(_numbersProvider).value!;
      expect(state.items, [0, 1, 2, 3, 4, 5, 6]);
      expect(state.hasMore, isFalse);
      await list.loadMore();
      expect(_Numbers.fetches, 3, reason: 'nothing past the end');
    });

    test('one page at a time; a failure shows at the foot and the next try clears it', () async {
      final container = ProviderContainer.test();
      container.listen(_numbersProvider, (_, _) {});
      await container.read(_numbersProvider.future);
      final list = container.read(_numbersProvider.notifier);
      final gate = _Numbers.gate = Completer<void>();
      final first = list.loadMore();
      final second = list.loadMore();
      expect(container.read(_numbersProvider).value!.loadingMore, isTrue);
      gate.complete();
      await Future.wait([first, second]);
      expect(_Numbers.fetches, 2);
      _Numbers.gate = null;
      _Numbers.failWith = StateError('down');
      await list.loadMore();
      final failed = container.read(_numbersProvider).value!;
      expect(failed.loadMoreError, isStateError);
      expect(failed.items, [0, 1, 2, 3, 4, 5]);
      _Numbers.failWith = null;
      await list.loadMore();
      expect(container.read(_numbersProvider).value!.loadMoreError, isNull);
    });

    test('a page that lands after the list was refreshed is dropped', () async {
      final container = ProviderContainer.test();
      container.listen(_numbersProvider, (_, _) {});
      await container.read(_numbersProvider.future);
      final list = container.read(_numbersProvider.notifier);
      final gate = _Numbers.gate = Completer<void>();
      final late = list.loadMore();
      _Numbers.gate = null;
      container.invalidate(_numbersProvider);
      await container.read(_numbersProvider.future);
      gate.complete();
      await late;
      expect(container.read(_numbersProvider).value!.items, [0, 1, 2]);
    });
  });
}
