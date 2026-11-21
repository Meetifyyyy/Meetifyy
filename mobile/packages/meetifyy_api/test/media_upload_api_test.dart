import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter apiAdapter;
  late FakeAdapter externalAdapter;
  late MemoryCredentials credentials;
  late ApiClient client;
  late MediaApi media;

  setUp(() {
    credentials = MemoryCredentials(tokens('acc-1', sessionId: 'sess-1'));
    apiAdapter = FakeAdapter((_) => jsonResponse(404, {}));
    externalAdapter = FakeAdapter((_) => jsonResponse(404, {}));
    client = ApiClient(
      config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/2.0.0 (Android)'),
      credentials: credentials,
      adapter: apiAdapter,
      clock: () => epoch,
    );
    final extDio = Dio()..httpClientAdapter = externalAdapter;
    media = MediaApi(client, external: extDio);
  });

  test('relative presigned PUT goes through ApiClient with auth, external PUT goes bare without auth', () async {
    apiAdapter.handler = (o) => switch (o.uri.path) {
          '/api/media/presigned-url' => jsonResponse(200, {
              'uploadUrl': o.data is Map && (o.data as Map)['variantKey'] != null
                  ? 'https://r2.example.test/signed-thumb'
                  : '/api/media/direct-upload?key=avatars/a.png',
              'publicUrl': 'https://cdn.example.test/avatars/a.png',
              'key': 'avatars/a.png',
              'headers': {'Cache-Control': 'public, max-age=31536000, immutable'},
            }),
          '/api/media/direct-upload' => jsonResponse(200, {'status': 'ok'}),
          '/api/media/confirm' => jsonResponse(200, {'ok': true}),
          _ => jsonResponse(404, {}),
        };
    externalAdapter.handler = (o) => jsonResponse(200, {'etag': '1'});

    final uploaded = await media.uploadWithFallback(
      Uint8List.fromList([1, 2, 3, 4]),
      filename: 'a.png',
      contentType: 'image/png',
      folder: 'avatars',
      width: 100,
      height: 100,
    );
    expect(uploaded.key, 'avatars/a.png');
    final directReq = apiAdapter.requests.where((r) => r.uri.path == '/api/media/direct-upload').single;
    expect(directReq.headers['Authorization'], 'Bearer acc-1');
    expect(directReq.headers['x-session-id'], 'sess-1');
    expect(externalAdapter.requests, isEmpty);

    await media.uploadWithFallback(
      Uint8List.fromList([1, 2]),
      filename: 'thumb.png',
      contentType: 'image/png',
      folder: 'avatars',
      variantKey: 'avatars/a_thumb.webp',
    );
    final extReq = externalAdapter.requests.single;
    expect(extReq.uri.toString(), 'https://r2.example.test/signed-thumb');
    expect(extReq.headers.containsKey('Authorization'), isFalse);
    expect(extReq.headers.containsKey('x-session-id'), isFalse);
  });

  test('uploadWithFallback falls back to multipart on presigned failure unless 413 or cancelled', () async {
    apiAdapter.handler = (o) => switch (o.uri.path) {
          '/api/media/presigned-url' => jsonResponse(200, {
              'uploadUrl': 'https://r2.example.test/put',
              'publicUrl': 'https://cdn.example.test/avatars/b.png',
              'key': 'avatars/b.png',
            }),
          '/api/media/upload' => jsonResponse(200, {
              'publicUrl': 'https://cdn.example.test/avatars/fallback.png',
              'key': 'avatars/fallback.png',
            }),
          _ => jsonResponse(404, {}),
        };
    externalAdapter.handler = (_) => ResponseBody.fromString('forbidden', 403);

    final fallbackRes = await media.uploadWithFallback(
      Uint8List.fromList([1, 2, 3]),
      filename: 'b.png',
      contentType: 'image/png',
      folder: 'avatars',
    );
    expect(fallbackRes.key, 'avatars/fallback.png');
    expect(apiAdapter.to('/api/media/upload'), hasLength(1));

    // 413 from presigned-url must NOT retry via multipart upload.
    apiAdapter.requests.clear();
    apiAdapter.handler = (o) => jsonResponse(413, {'message': 'File size limit is 10 MB'});
    await expectLater(
      media.uploadWithFallback(
        Uint8List.fromList([1, 2, 3]),
        filename: 'big.png',
        contentType: 'image/png',
        folder: 'avatars',
      ),
      throwsA(isA<HttpFailure>().having((e) => e.status, 'status', 413)),
    );
    expect(apiAdapter.to('/api/media/upload'), isEmpty);

    // Cancelled request must NOT retry via multipart upload.
    apiAdapter.requests.clear();
    final cancel = CancelToken()..cancel('user abort');
    await expectLater(
      media.uploadWithFallback(
        Uint8List.fromList([1, 2, 3]),
        filename: 'c.png',
        contentType: 'image/png',
        folder: 'avatars',
        cancel: cancel,
      ),
      throwsA(isA<CancelledFailure>()),
    );
    expect(apiAdapter.to('/api/media/upload'), isEmpty);
  });
}
