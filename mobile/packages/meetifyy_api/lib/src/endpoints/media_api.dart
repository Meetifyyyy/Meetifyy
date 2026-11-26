import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

import '../api_client.dart';
import '../transport/api_failure.dart';
import '../transport/json_reader.dart';
import '../transport/keep_alive_adapter.dart';

/// What `POST /api/media/presigned-url` answers with.
@immutable
class PresignedUpload {
  const PresignedUpload({
    required this.uploadUrl,
    required this.publicUrl,
    required this.key,
    this.mediaId,
    this.headers = const <String, String>{},
  });

  factory PresignedUpload.fromJson(Object? data) {
    final map = JsonReader.map(data, 'presignedUpload');
    final rawHeaders = JsonReader.mapOrNull(map['headers']);
    final headers = <String, String>{};
    if (rawHeaders != null) {
      for (final entry in rawHeaders.entries) {
        if (entry.value is String) headers[entry.key] = entry.value as String;
      }
    }
    return PresignedUpload(
      uploadUrl: JsonReader.requireString(map, 'uploadUrl'),
      publicUrl: JsonReader.requireString(map, 'publicUrl'),
      key: JsonReader.requireString(map, 'key'),
      mediaId: JsonReader.stringOrNull(map, 'mediaId'),
      headers: Map.unmodifiable(headers),
    );
  }

  final String uploadUrl;
  final String publicUrl;
  final String key;
  final String? mediaId;
  final Map<String, String> headers;
}

/// The stored object returned by a completed upload.
@immutable
class UploadedMedia {
  const UploadedMedia({required this.publicUrl, required this.key, this.mediaId});

  factory UploadedMedia.fromJson(Object? data) {
    final map = JsonReader.map(data, 'uploadedMedia');
    return UploadedMedia(
      publicUrl: JsonReader.requireString(map, 'publicUrl'),
      key: JsonReader.requireString(map, 'key'),
      mediaId: JsonReader.stringOrNull(map, 'mediaId'),
    );
  }

  final String publicUrl;
  final String key;
  final String? mediaId;
}

/// `/api/media/*` (shared/utils/mediaPipeline.js + core/api/endpoints.js).
class MediaApi {
  MediaApi(this._client, {Dio? external})
      : _external = external ??
            (Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                sendTimeout: const Duration(seconds: 60),
                receiveTimeout: const Duration(seconds: 30),
              ),
            )..httpClientAdapter = keepAliveAdapter());

  final ApiClient _client;
  final Dio _external;

  static const _fallbackSignedHeaders = <String, String>{
    'Cache-Control': 'public, max-age=31536000, immutable',
  };

  /// `POST /api/media/presigned-url`.
  Future<PresignedUpload> presignedUrl({
    required String filename,
    required String contentType,
    String folder = 'general',
    int fileSize = 0,
    String? variantKey,
    int? width,
    int? height,
    double? duration,
    String? placeholder,
  }) =>
      _client.post(
        '/api/media/presigned-url',
        PresignedUpload.fromJson,
        body: {
          'filename': filename,
          'contentType': contentType,
          'folder': folder,
          'fileSize': fileSize,
          if (variantKey != null && variantKey.isNotEmpty) 'variantKey': variantKey,
          'width': ?width,
          'height': ?height,
          'duration': ?duration,
          if (placeholder != null && placeholder.isNotEmpty) 'placeholder': placeholder,
        },
      );

  /// Uploads [bytes] to [target.uploadUrl].
  ///
  /// Relative URLs (`/api/media/direct-upload?key=...`) go through our own
  /// authenticated client; absolute third-party (R2) presigned URLs go through
  /// the bare external Dio with NO `Authorization` or `x-session-id` header.
  Future<void> uploadBytesToPresigned(
    PresignedUpload target,
    Uint8List bytes, {
    required String contentType,
    CancelToken? cancel,
    void Function(int sent, int total)? onSendProgress,
  }) async {
    final signed = target.headers.isNotEmpty ? target.headers : _fallbackSignedHeaders;
    final headers = <String, Object?>{
      Headers.contentLengthHeader: bytes.length,
      ...signed,
    };
    final options = Options(
      method: 'PUT',
      contentType: contentType,
      headers: headers,
      responseType: ResponseType.plain,
    );
    final data = Stream<Uint8List>.fromIterable([bytes]);
    try {
      if (target.uploadUrl.startsWith('/')) {
        await _client.dio.request<Object?>(
          target.uploadUrl,
          data: data,
          cancelToken: cancel,
          onSendProgress: onSendProgress,
          options: options,
        );
      } else {
        await _external.requestUri<Object?>(
          Uri.parse(target.uploadUrl),
          data: data,
          cancelToken: cancel,
          onSendProgress: onSendProgress,
          options: options,
        );
      }
    } on DioException catch (error) {
      throw ApiFailure.fromDio(error);
    }
  }

  /// `POST /api/media/confirm`.
  Future<void> confirm(String key) => _client.post('/api/media/confirm', ApiClient.ignoreBody, body: {'key': key});

  /// `POST /api/media/upload` (pass-through multipart fallback).
  Future<UploadedMedia> uploadMultipart(
    Uint8List bytes, {
    required String filename,
    required String contentType,
    String folder = 'general',
    String? variantKey,
    CancelToken? cancel,
    void Function(int sent, int total)? onSendProgress,
  }) {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename, contentType: DioMediaType.parse(contentType)),
      'folder': folder,
      if (variantKey != null && variantKey.isNotEmpty) 'variantKey': variantKey,
    });
    return _client.dio
        .post<Object?>(
          '/api/media/upload',
          data: form,
          cancelToken: cancel,
          onSendProgress: onSendProgress,
        )
        .then((res) => UploadedMedia.fromJson(res.data));
  }

  /// `POST /api/media/discard`.
  Future<void> discard(String key) => _client.post('/api/media/discard', ApiClient.ignoreBody, body: {'key': key});

  /// Presigned upload → PUT → confirm, falling back to multipart upload unless
  /// cancelled or rejected with 413 (file too large). Mirrors
  /// `uploadFileDirect` in `shared/utils/mediaPipeline.js`.
  Future<UploadedMedia> uploadWithFallback(
    Uint8List bytes, {
    required String filename,
    required String contentType,
    String folder = 'general',
    String? variantKey,
    int? width,
    int? height,
    double? duration,
    String? placeholder,
    CancelToken? cancel,
    void Function(int sent, int total)? onSendProgress,
  }) async {
    if (cancel?.isCancelled ?? false) {
      throw const CancelledFailure();
    }
    try {
      final presigned = await presignedUrl(
        filename: filename,
        contentType: contentType,
        folder: folder,
        fileSize: bytes.length,
        variantKey: variantKey,
        width: width,
        height: height,
        duration: duration,
        placeholder: placeholder,
      );
      await uploadBytesToPresigned(
        presigned,
        bytes,
        contentType: contentType,
        cancel: cancel,
        onSendProgress: onSendProgress,
      );
      try {
        await confirm(presigned.key);
      } on ApiFailure catch (confirmError) {
        if (confirmError is HttpFailure && confirmError.status == 413) rethrow;
        // Confirmation loss after PUT succeeded still leaves the object usable.
      }
      return UploadedMedia(publicUrl: presigned.publicUrl, key: presigned.key, mediaId: presigned.mediaId);
    } on ApiFailure catch (error) {
      if (error is CancelledFailure || (cancel?.isCancelled ?? false) || (error is HttpFailure && error.status == 413)) {
        rethrow;
      }
      return uploadMultipart(
        bytes,
        filename: filename,
        contentType: contentType,
        folder: folder,
        variantKey: variantKey,
        cancel: cancel,
        onSendProgress: onSendProgress,
      );
    }
  }
}
