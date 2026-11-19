import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

/// One page of a list: its items and the cursor of the next page (null at
/// the end).
@immutable
class PageResult<T> {
  const PageResult(this.items, {this.next});

  final List<T> items;
  final Object? next;
}

/// An infinite list's state: the items so far, where the next page starts,
/// and how loading the next page is going.
@immutable
class PagedState<T> {
  const PagedState({
    required this.items,
    this.cursor,
    this.hasMore = false,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final List<T> items;
  final Object? cursor;
  final bool hasMore;
  final bool loadingMore;

  /// The last failed `loadMore`, shown at the list's foot; cleared by the next try.
  final Object? loadMoreError;

  PagedState<T> copyWith({
    List<T>? items,
    Object? cursor,
    bool? hasMore,
    bool? loadingMore,
    Object? loadMoreError,
    bool clearError = false,
  }) => PagedState(
    items: items ?? this.items,
    cursor: cursor ?? this.cursor,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreError: clearError ? null : loadMoreError ?? this.loadMoreError,
  );
}

/// An infinite list (the web's `useInfiniteQuery`): `build` loads the first
/// page, [loadMore] appends the next one, one at a time. A refresh (the pull,
/// `ref.invalidateSelf(asReload: true)`) loads the first page again while the
/// current items stay on screen. A page that arrives after the list was
/// rebuilt is dropped.
///
/// Items already in the list are not added twice when a page overlaps the
/// previous one (new posts pushed the window): [keyOf] names them.
abstract class PagedNotifier<T> extends AsyncNotifier<PagedState<T>> {
  /// Fetches the page starting at [cursor] (null: the first).
  Future<PageResult<T>> fetchPage(Object? cursor);

  /// An item's identity, for dropping duplicates across pages.
  Object? keyOf(T item) => item;

  /// Bumped by every build, so a page fetched for an earlier list is dropped.
  int _generation = 0;

  @override
  Future<PagedState<T>> build() async {
    _generation++;
    final page = await fetchPage(null);
    return PagedState(items: page.items, cursor: page.next, hasMore: page.next != null);
  }

  /// Appends the next page; does nothing at the end, while one is loading,
  /// before the first page is in, or while the list is being refreshed.
  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || state.isLoading || !current.hasMore || current.loadingMore) return;
    final generation = _generation;
    bool stillCurrent() => ref.mounted && generation == _generation;
    state = AsyncData(current.copyWith(loadingMore: true, clearError: true));
    try {
      final page = await fetchPage(current.cursor);
      if (!stillCurrent()) return;
      final latest = state.value ?? current;
      final seen = {for (final item in latest.items) keyOf(item)};
      state = AsyncData(
        PagedState(
          items: [...latest.items, for (final item in page.items) if (seen.add(keyOf(item))) item],
          cursor: page.next,
          hasMore: page.next != null,
        ),
      );
    } on Object catch (error) {
      if (!stillCurrent()) return;
      state = AsyncData((state.value ?? current).copyWith(loadingMore: false, loadMoreError: error));
    }
  }

  /// Keeps [entity] alive as long as this list is (the ids it holds point at
  /// entities their cards read).
  void retain(ProviderListenable<Object?> entity) => ref.listen(entity, (_, _) {});
}
