import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../api_client.dart';
import '../transport/api_failure.dart';

/// Downloads media bytes. Our own `/api/media/` URLs go through the API
/// client, so they carry the bearer token and the native identity and renew
/// an expired token like any call (the WebView's `<img>` could do neither);
/// every other URL (the public CDN, a signed storage URL, another site) goes
/// through a bare client that sends nothing of ours.
class MediaFetcher {
  MediaFetcher(this._client, {Dio? external})
      : _external = external ??
            Dio(BaseOptions(
              responseType: ResponseType.bytes,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            ));

  final ApiClient _client;
  final Dio _external;

  /// True for a URL the API serves (same host, `/api/media/`).
  bool isOurs(Uri url) => url.host == _client.config.baseUrl.host && url.path.startsWith('/api/media/');

  /// The bytes at [url]; throws [ApiFailure].
  Future<Uint8List> fetch(Uri url, {CancelToken? cancel}) async {
    if (url.scheme == 'data') {
      final data = url.data;
      if (data == null) throw const DecodeFailure('malformed data URI');
      return data.contentAsBytes();
    }
    try {
      final dio = isOurs(url) ? _client.dio : _external;
      final response = await dio.getUri<List<int>>(
        url,
        cancelToken: cancel,
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) throw DecodeFailure('empty media at ${url.path}');
      return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    } on DioException catch (error) {
      throw ApiFailure.fromDio(error);
    }
  }
}
