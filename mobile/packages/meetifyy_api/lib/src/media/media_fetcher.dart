import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../api_client.dart';
import '../transport/api_failure.dart';
import '../transport/keep_alive_adapter.dart';

/// Downloads media bytes. Our own `/api/media/` URLs go through the API
/// client, so they carry the bearer token and the native identity and renew
/// an expired token like any call (the WebView's `<img>` could do neither);
/// every other URL (the public CDN, a signed storage URL, another site) goes
/// through a bare client that sends nothing of ours.
class MediaFetcher {
  MediaFetcher(this._client, {Dio? external})
      : _external = external ??
            (Dio(BaseOptions(
              responseType: ResponseType.bytes,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            ))..httpClientAdapter = keepAliveAdapter());

  final ApiClient _client;
  final Dio _external;

  /// True for a URL the API serves (same host, `/api/media/`).
  bool isOurs(Uri url) => url.host == _client.config.baseUrl.host && url.path.startsWith('/api/media/');

  /// Resolves redirects on our own `/api/media/` URLs (which `302` onto a
  /// presigned R2 URL) so native media players like Media3/ExoPlayer can stream
  /// directly from storage with full HTTP Range support and without leaking
  /// `Authorization` or `x-session-id` headers to R2.
  Future<Uri> resolveFinalUrl(Uri url, {CancelToken? cancel}) async {
    var current = url;
    for (var hop = 0; hop < 4; hop++) {
      if (!isOurs(current)) return current;
      try {
        Response<Object?> response;
        try {
          response = await _client.dio.headUri<Object?>(
            current,
            cancelToken: cancel,
            options: Options(
              followRedirects: false,
              validateStatus: (s) => s != null && s >= 200 && s < 400,
            ),
          );
        } on DioException catch (headErr) {
          final code = headErr.response?.statusCode;
          if (code != 405 && code != 501) rethrow;
          response = await _client.dio.getUri<Object?>(
            current,
            cancelToken: cancel,
            options: Options(
              headers: const {'Range': 'bytes=0-0'},
              responseType: ResponseType.bytes,
              followRedirects: false,
              validateStatus: (s) => s != null && s >= 200 && s < 400,
            ),
          );
        }
        final status = response.statusCode ?? 200;
        if (status >= 300 && status < 400) {
          final location = response.headers.value('location');
          if (location == null || location.trim().isEmpty) return current;
          current = current.resolve(location.trim());
          continue;
        }
        return current;
      } on DioException catch (error) {
        throw ApiFailure.fromDio(error);
      }
    }
    return current;
  }

  /// The bytes at [url]; throws [ApiFailure].
  ///
  /// Requests to our own `/api/media/` route disable automatic redirects so a
  /// `302` onto Cloudflare R2 or a presigned storage URL is followed on the
  /// bare external client without leaking `Authorization` or `x-session-id`
  /// headers (S3/R2 rejects presigned URLs that also carry `Authorization`).
  Future<Uint8List> fetch(Uri url, {CancelToken? cancel}) async {
    if (url.scheme == 'data') {
      final data = url.data;
      if (data == null) throw const DecodeFailure('malformed data URI');
      return data.contentAsBytes();
    }
    try {
      var current = url;
      for (var hop = 0; hop < 4; hop++) {
        final ours = isOurs(current);
        final dio = ours ? _client.dio : _external;
        final response = await dio.getUri<List<int>>(
          current,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: !ours,
            validateStatus: ours ? (s) => s != null && s >= 200 && s < 400 : null,
          ),
        );
        final status = response.statusCode ?? 200;
        if (ours && status >= 300 && status < 400) {
          final location = response.headers.value('location');
          if (location == null || location.trim().isEmpty) {
            throw DecodeFailure('redirect without location at ${current.path}');
          }
          current = current.resolve(location.trim());
          continue;
        }
        final bytes = response.data;
        if (bytes == null || bytes.isEmpty) throw DecodeFailure('empty media at ${current.path}');
        return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      }
      throw DecodeFailure('too many redirects at ${url.path}');
    } on DioException catch (error) {
      throw ApiFailure.fromDio(error);
    }
  }
}
