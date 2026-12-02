import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/image_upload.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Upload images are prepared by Android on the CPU (decode, orient, resize,
/// WebP at the website's quality, D-098) so no GPU readback is involved
/// (core/media/gpu_readback.dart). Without that call the Dart path sizes,
/// checks and encodes; PNG only where no encoder exists.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.meetifyy/image_encode');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<({int width, int height, int quality})> encodes;
  late List<Map<Object?, Object?>> presigned;
  late MediaApi media;

  setUp(() {
    encodes = [];
    presigned = [];
    final adapter = _Adapter((options) {
      if (options.path == '/api/media/presigned-url') {
        final body = Map<Object?, Object?>.from(options.data as Map);
        presigned.add(body);
        final key = body['variantKey']?.toString() ?? 'posts/photo-1.webp';
        return ResponseBody.fromString(
          jsonEncode({'uploadUrl': 'https://upload.example.test/put', 'publicUrl': 'https://cdn.example.test/$key', 'key': key}),
          200,
          headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
        );
      }
      return ResponseBody.fromString('', 200);
    });
    final client = ApiClient(
      config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
      credentials: _NoCredentials(),
      adapter: adapter,
    );
    media = MediaApi(client, external: Dio()..httpClientAdapter = adapter);
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  void fakeEncoder(int Function(int quality) sizeFor) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      // Only the encoder exists here: the Dart path is under test.
      if (call.method != 'encodeWebp') return null;
      final args = Map<Object?, Object?>.from(call.arguments as Map);
      final width = args['width']! as int;
      final height = args['height']! as int;
      final quality = args['quality']! as int;
      expect((args['rgba']! as Uint8List).length, width * height * 4);
      encodes.add((width: width, height: height, quality: quality));
      return Uint8List(sizeFor(quality));
    });
  }

  test('Android prepares the photo and its thumbnail; nothing is drawn or read back in Dart', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'prepareUpload') fail('unexpected ${call.method}');
      return <String, Object?>{
        'bytes': Uint8List(90 * 1024),
        'width': 1440,
        'height': 1080,
        'thumb': <String, Object?>{'bytes': Uint8List(9 * 1024), 'width': 400, 'height': 300},
      };
    });
    final original = Uint8List.fromList([1, 2, 3, 4]);
    final result = await uploadProcessedImage(
      mediaApi: media,
      bytes: original,
      filename: 'IMG_7.jpg',
      contentType: 'image/jpeg',
      folder: 'posts',
      maxEdge: 1440,
      thumbEdge: 400,
      maxBytes: maxPostImageBytes,
    );
    final args = Map<Object?, Object?>.from(calls.single.arguments as Map);
    expect(args['bytes'], original);
    expect(args['maxEdge'], 1440);
    expect(args['thumbEdge'], 400);
    expect(args['quality'], uploadWebpQuality);
    expect(args['thumbQuality'], thumbWebpQuality);
    expect(args['softMaxBytes'], uploadSoftMaxBytes);
    expect(result.contentType, 'image/webp');
    expect(presigned.first['filename'], 'IMG_7.webp');
    expect(presigned.first['fileSize'], 90 * 1024);
    expect(presigned.first['width'], 1440);
    expect(presigned.last['variantKey'], 'posts/photo-1_thumb.webp');
    expect(presigned.last['fileSize'], 9 * 1024);
  });

  test('a picture Android cannot read is refused with the unreadable message', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'DECODE_FAILED');
    });
    await expectLater(
      uploadProcessedImage(mediaApi: media, bytes: Uint8List.fromList([9, 9]), folder: 'posts', maxEdge: 1440),
      throwsA(isA<ImageUploadException>().having((e) => e.message, 'message', unreadableImageMessage)),
    );
    expect(presigned, isEmpty);
  });

  test('a camera-sized photo uploads as WebP at 80, its thumbnail at 70, both sized first', () async {
    fakeEncoder((q) => 180 * 1024);
    final result = await uploadProcessedImage(
      mediaApi: media,
      bytes: await _png(3000, 2000),
      filename: 'IMG_2041.jpg',
      contentType: 'image/jpeg',
      folder: 'posts',
      maxEdge: 1440,
      thumbEdge: 400,
      maxBytes: maxPostImageBytes,
    );

    expect(encodes, [
      (width: 1440, height: 960, quality: uploadWebpQuality),
      (width: 400, height: 267, quality: thumbWebpQuality),
    ]);
    expect(result.contentType, 'image/webp');
    expect(presigned.first['contentType'], 'image/webp');
    expect(presigned.first['filename'], 'IMG_2041.webp');
    expect(presigned.first['fileSize'], 180 * 1024);
    expect(presigned.last['variantKey'], 'posts/photo-1_thumb.webp');
    expect(presigned.last['contentType'], 'image/webp');
    expect(result.thumbMedia, isNotNull);
  });

  test('a main image over 1 MB is encoded again at lower quality, down to 60', () async {
    fakeEncoder((q) => switch (q) { 80 => 1600 * 1024, 70 => 1200 * 1024, _ => 700 * 1024 });
    await uploadProcessedImage(
      mediaApi: media,
      bytes: await _png(2000, 1500),
      folder: 'posts',
      maxEdge: 1440,
      thumbEdge: null,
    );
    expect([for (final e in encodes) e.quality], [80, 70, 60]);
    expect(presigned.single['fileSize'], 700 * 1024);
  });

  test('without an encoder (no platform) the upload falls back to PNG', () async {
    final result = await uploadProcessedImage(
      mediaApi: media,
      bytes: await _png(800, 600),
      filename: 'avatar.jpg',
      maxEdge: 512,
      thumbEdge: null,
    );
    expect(result.contentType, 'image/png');
    expect(presigned.single['contentType'], 'image/png');
    expect(presigned.single['filename'], 'avatar.png');
  });
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), ui.Paint()..color = const ui.Color(0xFF3355AA));
  canvas.drawCircle(ui.Offset(width / 2, height / 2), height / 4, ui.Paint()..color = const ui.Color(0xFFEECC22));
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.onRequest);
  final ResponseBody Function(RequestOptions options) onRequest;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async =>
      onRequest(options);

  @override
  void close({bool force = false}) {}
}

class _NoCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
}
