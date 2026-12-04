import 'package:dio/dio.dart';

import 'api_config.dart';
import 'transport/api_failure.dart';
import 'transport/gone_content.dart';
import 'transport/interceptors.dart';
import 'transport/json_reader.dart';
import 'transport/refresh_coordinator.dart';
import 'transport/request_flags.dart';
import 'transport/session_credentials.dart';
import 'transport/keep_alive_adapter.dart';

/// Decodes a response body into a model; throws [FormatException] (usually
/// [JsonShapeError]) when the shape is wrong.
typedef Decode<T> = T Function(Object? data);

/// The HTTP transport every endpoint uses. Each call either returns the
/// decoded model or throws an [ApiFailure]; nothing else escapes.
class ApiClient {
  ApiClient._(this.config, this.credentials, this.dio, this.refresh, this._onForbiddenCode, this._prove);

  /// Builds the client.
  ///
  /// [onSessionExpired]: the refresh token was refused; the credentials are
  /// already cleared, the app must finish signing out.
  /// [onForbiddenCode]: a 403 carried a code (legal consent, suspension,
  /// deletion, verification, reauth) for the app's gates.
  /// [beforeRotate]: awaited before any token rotation (the app holds it
  /// while backgrounded). [prove]: ties the session to this device. [adapter] and [clock] are for tests.
  factory ApiClient({
    required ApiConfig config,
    required SessionCredentials credentials,
    void Function()? onSessionExpired,
    void Function(String code)? onForbiddenCode,
    Future<void> Function()? beforeRotate,
    DeviceProver? prove,
    HttpClientAdapter? adapter,
    DateTime Function()? clock,
  }) {
    BaseOptions base() => BaseOptions(
          baseUrl: config.baseUrl.toString(),
          connectTimeout: config.timeout,
          sendTimeout: config.timeout,
          receiveTimeout: config.timeout,
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
        );

    // The refresh call goes through its own client: identity only, so it can
    // never recurse into the 401 handling it serves.
    final refreshDio = Dio(base())..interceptors.add(NativeIdentityInterceptor(config.userAgent));
    final dio = Dio(base());
    // One connection pool for both, kept open between requests (S6).
    final transport = adapter ?? keepAliveAdapter();
    refreshDio.httpClientAdapter = transport;
    dio.httpClientAdapter = transport;
    final refresh = RefreshCoordinator(
      dio: refreshDio,
      credentials: credentials,
      timeout: config.refreshTimeout,
      onExpired: onSessionExpired,
      beforeRotate: beforeRotate,
      prove: prove,
      clock: clock,
    );
    dio.interceptors.addAll([
      NativeIdentityInterceptor(config.userAgent),
      IdempotencyInterceptor(),
      AuthInterceptor(dio: dio, credentials: credentials, refresh: refresh, clock: clock),
    ]);
    return ApiClient._(config, credentials, dio, refresh, onForbiddenCode, prove);
  }

  final ApiConfig config;
  final SessionCredentials credentials;
  final Dio dio;
  final RefreshCoordinator refresh;
  final void Function(String code)? _onForbiddenCode;
  final DeviceProver? _prove;

  /// The proof a sign-in sends, so the new session belongs to this device.
  Future<String?> proveSignIn() async => _prove?.call('sign-in');

  /// What was deleted in this session: no response brings it back.
  final gone = GoneContent();

  Future<T> get<T>(String path, Decode<T> decode, {Map<String, Object?>? query, RequestFlags flags = const RequestFlags(), CancelToken? cancel}) =>
      send('GET', path, decode, query: query, flags: flags, cancel: cancel);

  Future<T> post<T>(String path, Decode<T> decode, {Object? body, RequestFlags flags = const RequestFlags(), CancelToken? cancel}) =>
      send('POST', path, decode, body: body, flags: flags, cancel: cancel);

  Future<T> patch<T>(String path, Decode<T> decode, {Object? body, RequestFlags flags = const RequestFlags(), CancelToken? cancel}) =>
      send('PATCH', path, decode, body: body, flags: flags, cancel: cancel);

  Future<T> put<T>(String path, Decode<T> decode, {Object? body, RequestFlags flags = const RequestFlags(), CancelToken? cancel}) =>
      send('PUT', path, decode, body: body, flags: flags, cancel: cancel);

  Future<T> delete<T>(String path, Decode<T> decode, {Object? body, RequestFlags flags = const RequestFlags(), CancelToken? cancel}) =>
      send('DELETE', path, decode, body: body, flags: flags, cancel: cancel);

  Future<T> send<T>(
    String method,
    String path,
    Decode<T> decode, {
    Object? body,
    Map<String, Object?>? query,
    RequestFlags flags = const RequestFlags(),
    CancelToken? cancel,
  }) async {
    final deleting = method == 'DELETE' ? GoneContent.idIn(path) : null;
    final added = deleting != null && gone.add(deleting);
    final Response<Object?> response;
    try {
      response = await dio.request<Object?>(
        path,
        data: body,
        queryParameters: query,
        cancelToken: cancel,
        options: Options(
          method: method,
          headers: {deviceProofHeader: ?flags.deviceProof},
          extra: flags.extra,
          sendTimeout: flags.timeout,
          receiveTimeout: flags.timeout,
        ),
      );
    } on DioException catch (error) {
      final failure = ApiFailure.fromDio(error);
      // 404: already gone, which is what was asked for.
      if (added && !(failure is HttpFailure && failure.isNotFound)) gone.remove(deleting);
      if (failure is HttpFailure && failure.isForbidden) {
        final code = failure.code;
        if (code != null) _onForbiddenCode?.call(code);
      }
      throw failure;
    }
    // Confessions are never kept on the device, so neither are their ids.
    if (deleting != null && !path.startsWith('/api/confessions')) {
      gone.onDeletedHere?.call(deleting);
    }
    gone.prune(response.data);
    try {
      return decode(response.data);
    } on FormatException catch (error) {
      throw DecodeFailure('$method $path: ${error.message}');
    }
  }

  /// For calls whose body does not matter (`{ success: true }`).
  static void ignoreBody(Object? _) {}

  /// For calls that return an object to read with [JsonReader].
  static Map<String, Object?> objectBody(Object? data) => JsonReader.map(data, 'response');
}
