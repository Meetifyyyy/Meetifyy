import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/media_disk_cache.dart';
import 'package:meetifyy/core/media/media_image.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

class _Net implements HttpClientAdapter {
  _Net(this.answers);

  /// URL → status; everything else 404.
  final Map<String, int> answers;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final status = answers[options.uri.toString()] ?? 404;
    return ResponseBody.fromBytes(status == 200 ? Uint8List.fromList([1, 2, 3]) : Uint8List(0), status);
  }

  @override
  void close({bool force = false}) {}
}

class _Credentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => SessionTokens(
        accessToken: 'a1',
        refreshToken: 'r1',
        sessionId: 's1',
        accessExpiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
  @override
  Future<void> save(SessionTokens value) async {}
  @override
  Future<void> clear() async {}
}

void main() {
  late Directory dir;
  final api = Uri.parse('https://api.example.test');
  final cdn = Uri.parse('https://cdn.example.test');

  setUp(() => dir = Directory.systemTemp.createTempSync('media_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('MediaDiskCache', () {
    test('keeps files under their key, removes conversation media, evicts the oldest', () async {
      final cache = MediaDiskCache(dir, maxBytes: 10);
      await cache.write('avatars/a.webp', Uint8List.fromList([1, 2, 3, 4]));
      await cache.write('chat/c.webp', Uint8List.fromList([5, 6]));
      expect(File('${dir.path}/avatars~a.webp').existsSync(), isTrue);
      expect(await cache.read('avatars/a.webp'), [1, 2, 3, 4]);
      await cache.removeFolders(MediaRefs.conversationFolders);
      expect(await cache.read('chat/c.webp'), isNull);
      expect(await cache.read('avatars/a.webp'), isNotNull);

      File('${dir.path}/avatars~a.webp').setLastModifiedSync(DateTime(2020));
      await cache.write('posts/b.webp', Uint8List.fromList(List.filled(8, 9)));
      expect(await cache.read('avatars/a.webp'), isNull, reason: 'least recently used goes first');
      expect(await cache.read('posts/b.webp'), hasLength(8));
    });

    test('other URLs get a stable hashed name', () {
      expect(fnv1a64('https://x.test/a.png'), fnv1a64('https://x.test/a.png'));
      expect(fnv1a64('https://x.test/a.png'), isNot(fnv1a64('https://x.test/b.png')));
      expect(fnv1a64(''), 'cbf29ce484222325');
    });
  });

  group('MediaLoader', () {
    MediaLoader loader(_Net net) {
      final client = ApiClient(
        config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'),
        credentials: _Credentials(),
        adapter: net,
      );
      final external = Dio()..httpClientAdapter = net;
      return MediaLoader(
        signer: MediaSigner(client, apiBase: api),
        fetcher: MediaFetcher(client, external: external),
        apiBase: api,
        publicBase: cdn,
        cache: Future.value(MediaDiskCache(dir)),
      );
    }

    test('an avatar tries the CDN thumbnail, then the CDN full picture, then the API', () async {
      final net = _Net({'https://api.example.test/api/media/avatars/a.webp': 200});
      final l = loader(net);
      final sources = l.avatarSources('avatars/a.webp', thumbnail: true);
      expect(sources.map((s) => s.cacheKey), ['avatars/a_thumb.webp', 'avatars/a.webp', 'avatars/a.webp']);
      expect(await l.load(sources), [1, 2, 3]);
      expect(net.requests.map((r) => r.uri.toString()), [
        'https://cdn.example.test/avatars/a_thumb.webp',
        'https://cdn.example.test/avatars/a.webp',
        'https://api.example.test/api/media/avatars/a.webp',
      ]);
      // Only our own API saw the token.
      expect(net.requests[0].headers['Authorization'], isNull);
      expect(net.requests[1].headers['Authorization'], isNull);
      expect(net.requests[2].headers['Authorization'], 'Bearer a1');

      // Second time: from disk, no network (the write is fire-and-forget).
      final stored = File('${dir.path}/avatars~a.webp');
      for (var i = 0; i < 100 && !stored.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      net.requests.clear();
      expect(await l.load(l.avatarSources('avatars/a.webp', thumbnail: false)), [1, 2, 3]);
      expect(net.requests, isEmpty);
    });

    test('the platform default and empty values have no picture', () {
      final l = loader(_Net({}));
      expect(l.avatarSources('/api/media/defaults/profile-avatar-v2.webp', thumbnail: true), isEmpty);
      expect(l.avatarSources('', thumbnail: true), isEmpty);
      expect(l.avatarSources(null, thumbnail: true), isEmpty);
    });

    test('nothing answers: MediaUnavailable, so the widget shows its fallback', () async {
      final l = loader(_Net({}));
      await expectLater(l.load(l.avatarSources('avatars/x.webp', thumbnail: false)), throwsA(isA<MediaUnavailable>()));
    });
  });
}
