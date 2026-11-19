# Query toolkit (`app/lib/core/query/`)

The Flutter counterpart of the web's React Query setup (`main.jsx` QueryClient,
`useInfiniteQuery`, `serialToggle.js`, `offlineGuard.js`). It is plain Riverpod:
no second cache library. Built in P2 (D-078); every screen from P3 on uses it.

## Pieces

| File | What it does | Web source |
|---|---|---|
| `query_retry.dart` | `queryRetry`, the container's `retry:` (set in `bootstrap.dart`). Never retries a 4xx (401 and 429 included), a cancel, an ended session, a bad body, a `ProviderException` or a programming `Error`. Anything else (5xx, no network, timeout) is retried **once**, after `min(30 s, 1 s · 2ⁿ)` × 0.5–1 jitter. | `main.jsx` `retry` / `retryDelay` |
| `cache_policy.dart` | `CachePolicy` (stale 5 min, kept 30 min, refetch on resume and reconnect), `CachePolicy.list` (no background refetch), `ref.usePolicy(policy)`, `querySignalsProvider` (resume, reconnect). | `staleTime`, `gcTime`, `refetchOnWindowFocus`, `refetchOnReconnect` |
| `paged_notifier.dart` | `PagedNotifier<T>`: `build` loads the first page, `loadMore()` appends the next one at a time, drops repeats by `keyOf`, shows a failure at the foot (`loadMoreError`), drops a page that lands after a refresh, and does nothing while a refresh runs. | `useInfiniteQuery` |
| `entity_cache.dart` | `EntityNotifier<V>`: one value per id (post, user, conversation, community) read by every card showing it. `put` replaces; `patch(change)` returns an undo that restores only if nothing replaced the value since. | `queryClient.setQueryData` across lists |
| `optimistic.dart` | `optimistic(apply:, request:)`: applies a patch, sends, undoes and rethrows on failure. | `onMutate` / `onError` rollback |
| `serial_toggle.dart` | `SerialToggles.request(key, intent, io)`: one request in flight per key; taps meanwhile coalesce into at most one follow-up, none if the last tap matches what the server holds; `onFailed` reports what the server still holds. | `serialToggle.js`, `useToggleMutation.js` |
| `core/network/offline_guard.dart` | `OfflineGuard`: `blockIfOffline(kind)` (the web's seven sentences, error toast 4 s), `refuseOffline()` (centred "You're offline"), `guard(kind, action)`, `submitErrorMessage(error)`. | `offlineGuard.js` |

## Using it

```dart
// A resource: fresh 5 min, kept 30 min, refetched when stale on resume/reconnect.
final profileProvider = FutureProvider.autoDispose.family<Profile, String>((ref, name) {
  ref.usePolicy(CachePolicy.standard);
  return ref.read(profilesApiProvider).byUsername(name);
});

// An infinite list: never refetched behind the person's back.
class FeedNotifier extends PagedNotifier<Post> {
  @override
  Future<PagedState<Post>> build() {
    ref.usePolicy(CachePolicy.list);
    return super.build();
  }

  @override
  Future<PageResult<Post>> fetchPage(Object? cursor) async { ... }

  @override
  Object? keyOf(Post post) => post.id;
}

// A like: optimistic, serialised per post.
toggles.request('like:${post.id}', liked, ToggleIo(
  send: (target) => api.setLike(post.id, target),
  onFailed: (_, s) => postCache.put(post.copyWith(liked: s.confirmed)),
));
```

The pull (`AppPullToRefresh`) refreshes with `ref.invalidate(provider)` /
`invalidateSelf(asReload: true)`: the items stay on screen while the first page
loads again.

## Rules the tests hold (mutation-checked)

- A 4xx is never retried; a 5xx is retried exactly once (`query_retry_test.dart`,
  including a real container: a 404 provider runs once, a 500 twice).
- A fresh result is reused; a stale one refetches with its data still shown
  (`isReloading`); lists ignore resume and reconnect (`cache_policy_test.dart`).
  Riverpod rebuilds an invalidated provider on the next frame, and asserts if a
  life-cycle callback (`onResume`) invalidates: the policy looks after it returns.
- An undo never overwrites a newer value (a socket event that landed first).
- Pages never repeat items; a page for an earlier list is dropped.
- Taps during a request coalesce; back to the server's value sends nothing.

## Not here yet

- `query_snapshots.dart` (first paint from the last session's data): P4, with
  Drift (`mobile/querySnapshots.js`, `feedSnapshot.js`).
- `guarded_mutation.dart` (`useGuardedMutation.js`, `mutationRegistry.js`):
  with the composer, P4.
