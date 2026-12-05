import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/app_idle.dart';
import 'package:meetifyy/core/media/media_disk_cache.dart';
import 'package:meetifyy/core/media/media_image.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/features/feed/application/feed_warm_up.dart';
import 'package:meetifyy/features/feed/application/home_feed_controller.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'dart:io';

Map<String, Object?> _post(String id, {String? avatar, List<String> images = const [], String? communityId}) => {
      'id': id,
      'authorId': 'a1',
      'author': {'id': 'a1', 'username': 'aarav', 'displayName': 'Aarav', 'avatar': ?avatar},
      'text': 'post $id',
      'createdAt': '2026-12-05T02:00:00.000Z',
      'communityId': ?communityId,
      if (images.isNotEmpty) 'media': [for (final i in images) {'url': i, 'type': 'image'}],
    };

/// A feed of three pages (10, 10, 3 posts), with a request log.
class _Feed implements HttpClientAdapter {
  final requests = <String>[];
  bool offline = false;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add('${options.path}?${options.queryParameters['cursor'] ?? ''}');
    if (offline) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    final cursor = options.queryParameters['cursor'] as String?;
    final (from, count, next) = switch (cursor) {
      null => (0, 10, 'c1'),
      'c1' => (10, 10, 'c2'),
      _ => (20, 3, null),
    };
    return ResponseBody.fromString(
      jsonEncode({
        'posts': [for (var i = from; i < from + count; i++) _post('p$i')],
        'nextCursor': next,
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Credentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
}

class _Snapshots implements FeedSnapshotStore {
  List<Post> restored = const [];
  final recorded = <List<String>>[];

  @override
  Future<List<Post>> restore(String userId) async => restored;
  @override
  Future<DateTime?> fetchedAt(String userId) async => null;
  @override
  Future<void> recordFirstPage(String userId, List<Post> firstPage) async => recorded.add([for (final p in firstPage) p.id]);
  @override
  Future<void> notePostViewed(String userId, Post post, {int order = 0}) async {}
  @override
  Future<void> updateKeptPost(String userId, Post post) async {}
  @override
  Future<void> removePost(String userId, String postId) async {}
  @override
  Future<void> clear() async {}
}

void main() {
  late _Feed adapter;
  late _Snapshots snapshots;
  late ApiClient client;

  ProviderContainer open() {
    adapter = _Feed();
    snapshots = _Snapshots();
    client = ApiClient(
      config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
      credentials: _Credentials(),
      adapter: adapter,
    );
    final container = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(
          SessionState.signedIn(CurrentUser.fromJson({'id': 'u1', 'username': 'u1', 'displayName': 'U'})),
        ),
        feedSnapshotStoreProvider.overrideWithValue(snapshots),
        appIdleProvider.overrideWith((ref) => Future<void>.delayed(const Duration(milliseconds: 30))),
        apiProvider.overrideWith((ref) => MeetifyyApi(client)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> settle([int ms = 200]) => Future<void>.delayed(Duration(milliseconds: ms));

  test('the second page is fetched ahead once the app is idle, and saved with the first', () async {
    final c = open()..listen(homeFeedProvider, (_, _) {});
    await settle();
    expect(adapter.requests, ['/api/posts/feed?', '/api/posts/feed?c1']);
    expect(c.read(homeFeedProvider).postIds, hasLength(10), reason: 'the list itself still shows one page');
    expect(snapshots.recorded.last, hasLength(20), reason: 'both pages are on disk for a launch with no connection');
  });

  test('reaching the end of the list uses the page fetched ahead: no request, then the next is fetched ahead', () async {
    final c = open()..listen(homeFeedProvider, (_, _) {});
    await settle();
    final before = adapter.requests.length;
    await c.read(homeFeedProvider.notifier).loadMore();
    expect(adapter.requests.length, before, reason: 'served from what was fetched ahead');
    expect(c.read(homeFeedProvider).postIds, hasLength(20));
    expect(c.read(homeFeedProvider).nextCursor, 'c2');
    await settle();
    expect(adapter.requests.last, '/api/posts/feed?c2', reason: 'always one page ahead of the reader');
  });

  test('a refresh drops what was fetched ahead; the end of the list asks the server', () async {
    final c = open()..listen(homeFeedProvider, (_, _) {});
    await settle();
    adapter.requests.clear();
    await c.read(homeFeedProvider.notifier).refresh();
    await c.read(homeFeedProvider.notifier).loadMore();
    expect(adapter.requests.first, '/api/posts/feed?');
    expect(adapter.requests, contains('/api/posts/feed?c1'));
    expect(c.read(homeFeedProvider).postIds, hasLength(20));
  });

  test('with no connection nothing is fetched ahead and the list stays as it is', () async {
    final c = open();
    adapter.offline = true;
    c.listen(homeFeedProvider, (_, _) {});
    await settle();
    expect(c.read(homeFeedProvider).error, isNotNull);
    expect(snapshots.recorded, isEmpty);
  });

  test('a post deleted on this device does not come back from the saved copy', () async {
    final c = open();
    snapshots.restored = [Post.fromJson(_post('gone-1')), Post.fromJson(_post('kept-1')), Post.fromJson(_post('in-a-gone-community', communityId: 'comm-x'))];
    adapter.offline = true;
    client.gone.add('gone-1');
    client.gone.add('comm-x');
    c.listen(homeFeedProvider, (_, _) {});
    await settle();
    expect(c.read(homeFeedProvider).postIds, ['kept-1']);
  });

  group('FeedWarmUp', () {
    late Directory dir;
    late MediaLoader loader;
    late List<Uri> fetched;
    final api = Uri.parse('https://api.example.test');

    setUp(() {
      dir = Directory.systemTemp.createTempSync('warm_');
      fetched = [];
      final adapter = _MediaNet(fetched);
      final client = ApiClient(
        config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'),
        credentials: _Credentials(),
        adapter: adapter,
      );
      loader = MediaLoader(
        signer: MediaSigner(client, apiBase: api),
        fetcher: MediaFetcher(client, external: Dio()..httpClientAdapter = adapter),
        apiBase: api,
        publicBase: Uri.parse('https://cdn.example.test'),
        cache: Future.value(MediaDiskCache(dir)),
      );
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('fetches the thumbnail of a post\'s first picture and its author\'s avatar; never the full picture, never a video', () async {
      final warm = FeedWarmUp(loader);
      warm.enqueue([
        Post.fromJson(_post('a', avatar: 'avatars/a.webp', images: ['posts/1.webp'])),
        Post.fromJson({..._post('b'), 'media': [{'url': 'posts/2.mp4', 'type': 'video'}]}),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final urls = [for (final u in fetched) u.toString()];
      expect(urls.any((u) => u.contains('1_thumb.webp')), isTrue, reason: urls.toString());
      expect(urls.any((u) => u.contains('avatars/a')), isTrue);
      expect(urls.any((u) => u.endsWith('posts/1.webp')), isFalse, reason: 'the full picture is not worth it for an unseen post');
      expect(urls.any((u) => u.contains('2.mp4')), isFalse);
    });

    test('a picture already on disk is not fetched again', () async {
      final warm = FeedWarmUp(loader);
      final post = Post.fromJson(_post('a', images: ['posts/1.webp']));
      warm.enqueue([post]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final first = fetched.length;
      expect(first, greaterThan(0));
      warm.enqueue([post]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(fetched.length, first);
    });

    test('cancel forgets what is queued', () async {
      final warm = FeedWarmUp(loader, concurrency: 1);
      warm.enqueue([for (var i = 0; i < 10; i++) Post.fromJson(_post('p$i', images: ['posts/$i.webp']))]);
      warm.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(fetched.length, lessThan(3));
    });
  });
}

class _MediaNet implements HttpClientAdapter {
  _MediaNet(this.fetched);
  final List<Uri> fetched;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    fetched.add(options.uri);
    // The signer asks for URLs of keys; each answers with a URL of its own.
    if (options.uri.path.contains('/api/media/signed-urls')) {
      final keys = ((options.data as Map)['keys']! as List).cast<String>();
      return ResponseBody.fromString(
        jsonEncode({for (final key in keys) key: 'https://files.example.test/$key?sig=1'}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromBytes(Uint8List.fromList([1, 2, 3]), 200, headers: {
      Headers.contentTypeHeader: ['image/webp'],
    });
  }

  @override
  void close({bool force = false}) {}
}
