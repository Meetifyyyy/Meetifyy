import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/media_disk_cache.dart';
import 'package:meetifyy/core/media/media_image.dart';
import 'package:meetifyy/core/media/svg_raster.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

class _Net implements HttpClientAdapter {
  _Net(this.answers, {this.delay});

  /// URL → status; everything else 404.
  final Map<String, int> answers;
  final Duration? delay;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    if (delay != null) await Future<void>.delayed(delay!);
    if (options.cancelToken?.isCancelled ?? false) {
      throw DioException.requestCancelled(requestOptions: options, reason: 'cancelled');
    }
    final status = answers[options.uri.toString()] ?? 404;
    final body = status == 200 ? Uint8List.fromList([1, 2, 3]) : Uint8List(0);
    return ResponseBody.fromBytes(body, status);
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

    test('a Dicebear avatar loads its PNG first, and the SVG under a new key only as a fallback', () async {
      const ref = 'https://api.dicebear.com/10.x/critters/svg?seed=Bella-cri-87mm&backgroundColor=fce38a';
      const png = 'https://api.dicebear.com/10.x/critters/png?seed=Bella-cri-87mm&backgroundColor=fce38a&size=256';
      final net = _Net({png: 200});
      final l = loader(net);
      final sources = l.avatarSources(ref, thumbnail: true);
      // The old key (the SVG URL itself) is never read: a build before this
      // kept a GPU drawing there, which on some phones was another person.
      expect(sources.map((s) => s.cacheKey), [png, '$ref#svg']);
      expect(await l.load(sources), [1, 2, 3]);
      expect(net.requests.map((r) => r.uri.toString()), [png]);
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

    test('deduplicates concurrent in-flight load calls for the same primary source', () async {
      final net = _Net(
        {'https://cdn.example.test/avatars/dedup.webp': 200},
        delay: const Duration(milliseconds: 25),
      );
      final l = loader(net);
      final sources = l.avatarSources('avatars/dedup.webp', thumbnail: false);
      final results = await Future.wait([l.load(sources), l.load(sources)]);
      expect(results[0], [1, 2, 3]);
      expect(results[1], [1, 2, 3]);
      expect(net.requests, hasLength(1));
    });

    test('fetchTransient skips disk cache writes and honors MediaCancelGroup', () async {
      final target = Uri.parse('https://cdn.example.test/avatars/transient.svg');
      final net = _Net(
        {target.toString(): 200},
        delay: const Duration(milliseconds: 30),
      );
      final l = loader(net);
      final bytes = await l.fetchTransient(target);
      expect(bytes, [1, 2, 3]);
      expect(dir.listSync(), isEmpty);

      final group = MediaCancelGroup();
      final pending = l.fetchTransient(target, cancelGroup: group);
      group.cancel('closed');
      await expectLater(pending, throwsA(isA<MediaUnavailable>()));

      // Already-cancelled group fails immediately without hitting the adapter.
      final countBefore = net.requests.length;
      await expectLater(l.fetchTransient(target, cancelGroup: group), throwsA(isA<MediaUnavailable>()));
      expect(net.requests.length, countBefore);
    });

    test('a picture kept on disk shows with no network at all, whichever of its sources was kept', () async {
      final net = _Net(const {});
      final l = loader(net);
      final cache = await l.cache;
      // Only the full picture was ever opened; the thumbnail was not kept.
      await cache.write('chat/photo.webp', Uint8List.fromList([7, 8, 9]));
      final bytes = await l.load(l.postThumbSources('chat/photo.webp'));
      expect(bytes, [7, 8, 9]);
      expect(net.requests, isEmpty, reason: 'nothing was signed or fetched: the disk copy came first');
    });

    test('a picture not on disk with no network is MediaUnavailable, not a hang', () async {
      final l = loader(_Net(const {}));
      await expectLater(l.load(l.signedSources('chat/never-seen.webp')), throwsA(isA<MediaUnavailable>()));
    });

    test('still fetches from the network when the disk cache fails to open', () async {
      final net = _Net({'https://cdn.example.test/avatars/nocache.webp': 200});
      final client = ApiClient(
        config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'),
        credentials: _Credentials(),
        adapter: net,
      );
      final external = Dio()..httpClientAdapter = net;
      final failingCache = Future<MediaDiskCache>.error(StateError('cache dir unavailable'))..ignore();
      final l = MediaLoader(
        signer: MediaSigner(client, apiBase: api),
        fetcher: MediaFetcher(client, external: external),
        apiBase: api,
        publicBase: cdn,
        cache: failingCache,
      );
      final bytes = await l.load(l.avatarSources('avatars/nocache.webp', thumbnail: false));
      expect(bytes, [1, 2, 3]);
      expect(net.requests, hasLength(1));
    });
  });

  group('SVG pictures (Dicebear avatars)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const svg = '<?xml version="1.0"?>\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50">'
        '<rect width="50" height="50" fill="#ff0000"/><rect x="50" width="50" height="50" fill="#0000ff"/></svg>';

    test('recognised after a declaration, whitespace or a byte-order mark', () {
      Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
      expect(looksLikeSvg(b(svg)), isTrue);
      expect(looksLikeSvg(b('\uFEFF  <svg xmlns="http://www.w3.org/2000/svg"/>')), isTrue);
      expect(looksLikeSvg(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])), isFalse, reason: 'PNG');
      expect(looksLikeSvg(b('<?xml version="1.0"?><rss/>')), isFalse);
    });

    test('rasterizeSvgToImage draws directly at the requested side without PNG round-trip', () async {
      final image = await rasterizeSvgToImage(Uint8List.fromList(utf8.encode(svg)), side: 200);
      try {
        expect((image.width, image.height), (200, 100));
        final pixels = (await image.toByteData())!;
        int at(int x, int y) => pixels.getUint32((y * image.width + x) * 4);
        expect(at(40, 50), 0xFF0000FF, reason: 'red, RGBA');
        expect(at(160, 50), 0x0000FFFF, reason: 'blue');
      } finally {
        image.dispose();
      }
    });

    test('drawn once into a PNG at 512 on the longer side, which is what the cache keeps', () async {
      final l = MediaLoader(
        signer: MediaSigner(
          ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _Credentials()),
          apiBase: api,
        ),
        fetcher: MediaFetcher(
          ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _Credentials()),
        ),
        apiBase: api,
        publicBase: cdn,
        cache: Future.value(MediaDiskCache(dir)),
      );
      final ref = 'data:image/svg+xml,${Uri.encodeComponent(svg)}';
      final png = await l.load(l.avatarSources(ref, thumbnail: false));
      expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      expect((image.width, image.height), (512, 256));
      final pixels = (await image.toByteData())!;
      int at(int x, int y) => pixels.getUint32((y * image.width + x) * 4);
      expect(at(100, 128), 0xFF0000FF, reason: 'red, RGBA');
      expect(at(400, 128), 0x0000FFFF, reason: 'blue');
      image.dispose();
      codec.dispose();
    });

    test('an SVG is kept on disk as the SVG, and drawn again on the next load', () async {
      final l = MediaLoader(
        signer: MediaSigner(
          ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _Credentials()),
          apiBase: api,
        ),
        fetcher: MediaFetcher(
          ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _Credentials()),
        ),
        apiBase: api,
        publicBase: cdn,
        cache: Future.value(MediaDiskCache(dir)),
      );
      final ref = 'data:image/svg+xml,${Uri.encodeComponent(svg)}';
      final first = await l.load(l.avatarSources(ref, thumbnail: false));
      expect(first.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      File? stored;
      for (var i = 0; i < 100 && stored == null; i++) {
        final files = dir.listSync().whereType<File>().where((f) => !f.path.endsWith('.part'));
        stored = files.isEmpty ? null : files.first;
        if (stored == null) await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(stored, isNotNull);
      expect(looksLikeSvg(stored!.readAsBytesSync()), isTrue, reason: 'the source, not a GPU readback');
      final again = await l.load(l.avatarSources(ref, thumbnail: false));
      expect(again.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      expect(looksLikeSvg(stored.readAsBytesSync()), isTrue, reason: 'a load from disk never replaces it');
    });

    test('MediaImage decodes rasterized bytes through Flutter PaintingBinding without double-disposing ImmutableBuffer', () async {
      final l = MediaLoader(
        signer: MediaSigner(
          ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _Credentials()),
          apiBase: api,
        ),
        fetcher: MediaFetcher(
          ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _Credentials()),
        ),
        apiBase: api,
        publicBase: cdn,
        cache: Future.value(MediaDiskCache(dir)),
      );
      final ref = 'data:image/svg+xml,${Uri.encodeComponent(svg)}';
      final provider = MediaImage(
        ref: ref,
        variant: 'avatar',
        sources: l.avatarSources(ref, thumbnail: false),
        loader: l,
      );
      final completer = provider.loadImage(
        provider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final done = Completer<ImageInfo>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!done.isCompleted) done.complete(info);
        },
        onError: (err, st) {
          if (!done.isCompleted) done.completeError(err, st);
        },
      );
      completer.addListener(listener);
      final info = await done.future;
      expect((info.image.width, info.image.height), (512, 256));
      completer.removeListener(listener);
      info.dispose();
    });
  });
}
