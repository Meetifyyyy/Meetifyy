import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/query/entity_cache.dart';
import 'package:meetifyy/core/query/optimistic.dart';
import 'package:meetifyy/core/query/paged_notifier.dart';

class _Post extends EntityNotifier<({String id, bool liked, int likes})> {
  _Post(super.id);
}

final _postProvider = NotifierProvider.autoDispose.family<_Post, ({String id, bool liked, int likes})?, String>(
  _Post.new,
);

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
