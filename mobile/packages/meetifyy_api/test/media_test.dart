import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

final api = Uri.parse('https://api.example.test');
final cdn = Uri.parse('https://cdn.example.test');

void main() {
  group('MediaRefs (core/api/media.js)', () {
    test('keys, API paths and absolute URLs', () {
      expect(MediaRefs.keyOf('avatars/a.webp'), 'avatars/a.webp');
      expect(MediaRefs.keyOf('/api/media/posts/p1.jpg?x=1'), 'posts/p1.jpg');
      expect(MediaRefs.keyOf('https://api.example.test/api/media/chat/c.webp'), 'chat/c.webp');
      expect(MediaRefs.keyOf('https://elsewhere.test/a.png'), isNull);
      expect(MediaRefs.keyOf('data:image/png;base64,AA'), isNull);
      expect(MediaRefs.mediaUrl('posts/p1.jpg', api).toString(), 'https://api.example.test/api/media/posts/p1.jpg');
      expect(MediaRefs.mediaUrl('/api/media/posts/p1.jpg', api).toString(), 'https://api.example.test/api/media/posts/p1.jpg');
      expect(MediaRefs.mediaUrl('https://x.test/a.png', api).toString(), 'https://x.test/a.png');
      expect(MediaRefs.mediaUrl('plainword', api), isNull);
    });

    test('thumbnails', () {
      expect(MediaRefs.thumbnailKey('posts/p1.jpg'), 'posts/p1_thumb.webp');
      expect(MediaRefs.thumbnailKey('/api/media/videos/v.mp4'), 'videos/v_thumb.webp');
      expect(MediaRefs.thumbnailKey('posts/p1_thumb.webp'), isNull);
      expect(MediaRefs.thumbnailKey('https://x.test/a.jpg'), isNull);
      expect(MediaRefs.thumbnailKey('posts/a.txt'), isNull);
    });

    test('public folders go straight to the CDN', () {
      expect(MediaRefs.directPublic('avatars/a.webp', cdn).toString(), 'https://cdn.example.test/avatars/a.webp');
      expect(MediaRefs.directPublic('https://api.example.test/api/media/groups/g.webp', cdn).toString(),
          'https://cdn.example.test/groups/g.webp');
      expect(MediaRefs.directPublic('posts/p.webp', cdn), isNull);
      expect(MediaRefs.directPublic('avatars/../x', cdn), isNull);
      expect(MediaRefs.directPublic('avatars/a.webp', Uri.parse('http://cdn.example.test')), isNull);
      expect(MediaRefs.directPublic('avatars/a.webp', null), isNull);
    });

    test('Dicebear and the platform default avatar', () {
      expect(MediaRefs.normalizeDicebear('https://api.dicebear.com/9.x/x/svg?seed=a'),
          'https://api.dicebear.com/9.x/x/svg?seed=a&backgroundColor=b6e3f4');
      expect(MediaRefs.normalizeDicebear('https://api.dicebear.com/9.x/x/svg?backgroundColor=000'),
          'https://api.dicebear.com/9.x/x/svg?backgroundColor=000');
      expect(MediaRefs.isPlatformDefaultAvatar('/api/media/defaults/profile-avatar-v2.webp'), isTrue);
      expect(MediaRefs.isPlatformDefaultAvatar('https://api.dicebear.com/7.x/initials/svg?seed=A'), isTrue);
      expect(MediaRefs.isPlatformDefaultAvatar('avatars/me.webp'), isFalse);
    });

    test('a Dicebear avatar is shown from the PNG Dicebear draws, never drawn on the device', () {
      expect(
        MediaRefs.dicebearPng('https://api.dicebear.com/10.x/fun-emoji/svg?seed=Aiden-fun-656u&backgroundColor=ffd5dc').toString(),
        'https://api.dicebear.com/10.x/fun-emoji/png?seed=Aiden-fun-656u&backgroundColor=ffd5dc&size=256',
      );
      // The app's background is added, as for the SVG; no scheme still works.
      expect(MediaRefs.dicebearPng('api.dicebear.com/9.x/x/svg?seed=a').toString(),
          'https://api.dicebear.com/9.x/x/png?seed=a&backgroundColor=b6e3f4&size=256');
      // Two people never share an address.
      expect(MediaRefs.dicebearPng('https://api.dicebear.com/10.x/critters/svg?seed=Bella-cri-87mm&backgroundColor=fce38a'),
          isNot(MediaRefs.dicebearPng('https://api.dicebear.com/10.x/critters/svg?seed=Oscar-cri-c1up&backgroundColor=fce38a')));
      expect(MediaRefs.dicebearPng('https://api.dicebear.com/10.x/x/png?seed=a'), isNull);
      expect(MediaRefs.dicebearPng('avatars/me.webp'), isNull);
      expect(MediaRefs.dicebearPng('https://evil.example/10.x/x/svg?seed=a'), isNull);
    });

    test('stable URLs carry no signature', () {
      expect(MediaRefs.isStableUrl('https://cdn.example.test/avatars/a.webp'), isTrue);
      expect(MediaRefs.isStableUrl('https://r2.example.test/a.webp?X-Amz-Signature=1'), isFalse);
      expect(MediaRefs.isStableUrl('https://s.example.test/object/sign/b/a.webp?token=1'), isFalse);
    });
  });

  group('MediaSigner', () {
    late FakeAdapter adapter;
    late MediaSigner signer;
    var now = epoch;

    setUp(() {
      now = epoch;
      adapter = FakeAdapter((o) => jsonResponse(404, {}));
      signer = MediaSigner(
        ApiClient(
          config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/2.0.0 (Android)'),
          credentials: MemoryCredentials(tokens('a1')),
          adapter: adapter,
          clock: () => epoch,
        ),
        apiBase: api,
        now: () => now,
        window: const Duration(milliseconds: 5),
      );
    });

    test('keys asked for together are signed in one request and cached', () async {
      adapter.handler = (o) => jsonResponse(200, {
            'posts/a.jpg': 'https://r2.example.test/posts/a.jpg?X-Amz-Signature=s',
            'avatars/b.webp': 'https://cdn.example.test/avatars/b.webp',
          });
      final results = await Future.wait([signer.sign('posts/a.jpg'), signer.sign('avatars/b.webp'), signer.sign('posts/a.jpg')]);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.data, {'keys': ['posts/a.jpg', 'avatars/b.webp'], 'expiresIn': 3600});
      expect(results[0], results[2]);
      expect(signer.cached('posts/a.jpg'), isNotNull);
      now = now.add(const Duration(minutes: 59, seconds: 30));
      expect(signer.cached('posts/a.jpg'), isNull, reason: 'within a minute of expiry');
      expect(signer.cached('avatars/b.webp'), isNotNull, reason: 'stable for seven days');
      expect(signer.stableEntries.keys, ['avatars/b.webp']);
    });

    test('refusals: thumbnail null, conversation declined, others fall back', () async {
      adapter.handler = (o) => jsonResponse(200, <String, Object?>{});
      final thumb = signer.sign('posts/a_thumb.webp');
      final chat = signer.sign('chat/c.webp');
      final post = signer.sign('posts/a.jpg');
      expect(await thumb, isNull);
      expect(await chat, isNull);
      expect(signer.wasDeclined('chat/c.webp'), isTrue);
      expect((await post).toString(), 'https://api.example.test/api/media/posts/a.jpg');
    });

    test('a failed request falls back except for thumbnails and conversations', () async {
      adapter.handler = (o) => jsonResponse(500, {'message': 'down'});
      final results = await Future.wait([signer.sign('posts/a.jpg'), signer.sign('posts/a_thumb.webp'), signer.sign('voice/v.webm')]);
      expect(results[0].toString(), 'https://api.example.test/api/media/posts/a.jpg');
      expect(results[1], isNull);
      expect(results[2], isNull);
    });

    test('more than the batch limit goes in several requests', () async {
      final small = MediaSigner(
        ApiClient(
          config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/2.0.0 (Android)'),
          credentials: MemoryCredentials(tokens('a1')),
          adapter: adapter,
          clock: () => epoch,
        ),
        apiBase: api,
        maxKeys: 2,
        window: const Duration(milliseconds: 5),
      );
      adapter.handler = (o) => jsonResponse(200, {for (final k in ((o.data as Map)['keys'] as List)) k as String: 'https://cdn.example.test/$k'});
      await Future.wait([for (var i = 0; i < 5; i++) small.sign('avatars/u$i.webp')]);
      expect(adapter.requests.length, 3);
    });

    test('sign-out answers anything in flight with null and forgets the cache', () async {
      final gate = Completer<void>();
      adapter.handler = (o) async {
        await gate.future;
        return jsonResponse(200, {'posts/a.jpg': 'https://cdn.example.test/posts/a.jpg'});
      };
      final pending = signer.sign('posts/a.jpg');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      signer.clear();
      gate.complete();
      expect(await pending, isNull);
      expect(signer.cached('posts/a.jpg'), isNull);
    });
  });

  group('MediaFetcher', () {
    test('follows 302 from /api/media/ to external R2 without leaking auth headers', () async {
      final apiAdapter = FakeAdapter((o) {
        return ResponseBody.fromBytes(
          Uint8List(0),
          302,
          headers: {
            'location': ['https://cdn.example.test/avatars/a.webp?X-Amz-Signature=sig'],
          },
        );
      });
      final externalAdapter = FakeAdapter((o) => ResponseBody.fromBytes(Uint8List.fromList([7, 8, 9]), 200));
      final client = ApiClient(
        config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/2.0.0 (Android)'),
        credentials: MemoryCredentials(tokens('a1')),
        adapter: apiAdapter,
        clock: () => epoch,
      );
      final external = Dio()..httpClientAdapter = externalAdapter;
      final fetcher = MediaFetcher(client, external: external);

      final bytes = await fetcher.fetch(Uri.parse('https://api.example.test/api/media/avatars/a.webp'));
      expect(bytes, [7, 8, 9]);
      expect(apiAdapter.requests, hasLength(1));
      expect(apiAdapter.requests.single.followRedirects, isFalse);
      expect(apiAdapter.requests.single.headers['Authorization'], 'Bearer a1');
      expect(externalAdapter.requests, hasLength(1));
      expect(externalAdapter.requests.single.uri.toString(), 'https://cdn.example.test/avatars/a.webp?X-Amz-Signature=sig');
      expect(externalAdapter.requests.single.headers['Authorization'], isNull);
      expect(externalAdapter.requests.single.headers['x-session-id'], isNull);
    });
  });
}
