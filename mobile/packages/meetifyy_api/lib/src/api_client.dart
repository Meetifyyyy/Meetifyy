import 'package:dio/dio.dart';

import 'api_config.dart';
import 'transport/api_failure.dart';
import 'transport/gone_content.dart';
import 'transport/interceptors.dart';
import 'transport/json_reader.dart';
import 'transport/refresh_coordinator.dart';
import 'transport/response_vault.dart';
import 'transport/request_flags.dart';
import 'transport/session_credentials.dart';
import 'transport/keep_alive_adapter.dart';

/// Decodes a response body into a model; throws [FormatException] (usually
/// [JsonShapeError]) when the shape is wrong.
typedef Decode<T> = T Function(Object? data);

/// The HTTP transport every endpoint uses. Each call either returns the
/// decoded model or throws an [ApiFailure]; nothing else escapes.
class ApiClient {
  ApiClient._(
    this.config,
    this.credentials,
    this.dio,
    this.refresh,
    this._onForbiddenCode,
    this._prove,
    this._vault,
    this._onAnswer,
    this._onConnectionFailure,
  );

  /// Builds the client.
  ///
  /// [onSessionExpired]: the refresh token was refused; the credentials are
  /// already cleared, the app must finish signing out.
  /// [onForbiddenCode]: a 403 carried a code (legal consent, suspension,
  /// deletion, verification, reauth) for the app's gates.
  /// [beforeRotate]: awaited before any token rotation (the app holds it
  /// while backgrounded). [prove]: ties the session to this device.
  /// [vault]: keeps the last good answer of some GET requests, served when the
  /// connection fails ([ResponseVault]). [onAnswer] hears, for each such request
  /// that gave an answer, whether it was the saved copy (`saved: true`) or the
  /// server's. [onConnectionFailure] hears a change request (not a read) that
  /// got no answer at all, so the app can say "You're offline" for it.
  /// [adapter] and [clock] are for tests.
  factory ApiClient({
    required ApiConfig config,
    required SessionCredentials credentials,
    void Function()? onSessionExpired,
    void Function(String code)? onForbiddenCode,
    Future<void> Function()? beforeRotate,
    DeviceProver? prove,
    ResponseVault? vault,
    void Function(String path, {required bool saved})? onAnswer,
    void Function()? onConnectionFailure,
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
    return ApiClient._(config, credentials, dio, refresh, onForbiddenCode, prove, vault, onAnswer, onConnectionFailure);
  }

  final ApiConfig config;
  final SessionCredentials credentials;
  final Dio dio;
  final RefreshCoordinator refresh;
  final void Function(String code)? _onForbiddenCode;
  final DeviceProver? _prove;
  final ResponseVault? _vault;
  final void Function(String path, {required bool saved})? _onAnswer;
  final void Function()? _onConnectionFailure;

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
    // The account is fixed when the request starts: an answer that lands after
    // a sign-out or an account switch is never kept for whoever is signed in
    // by then.
    final vault = method == 'GET' && _vault != null && _vault.keeps(path, query) ? _vault : null;
    final owner = vault?.owner;
    final vaultKey = owner == null ? null : ResponseVault.keyFor(path, query);
    Object? data;
    var fromVault = false;
    try {
      final response = await dio.request<Object?>(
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
      data = response.data;
    } on DioException catch (error) {
      final failure = ApiFailure.fromDio(error);
      if (method != 'GET' && isConnectionFailure(failure)) _onConnectionFailure?.call();
      // 404: already gone, which is what was asked for.
      if (added && !(failure is HttpFailure && failure.isNotFound)) gone.remove(deleting);
      if (failure is HttpFailure && failure.isForbidden) {
        final code = failure.code;
        if (code != null) _onForbiddenCode?.call(code);
      }
      // No answer at all (offline, no signal, too slow): the last good answer
      // of the same account stands in for it. An answer from the server,
      // whatever it says, never does.
      if (vault == null || owner == null || vaultKey == null || !isConnectionFailure(failure)) throw failure;
      final kept = await vault.read(owner, vaultKey);
      if (kept == null) throw failure;
      data = kept;
      fromVault = true;
    }
    // Confessions are never kept on the device, so neither are their ids.
    if (deleting != null && !path.startsWith('/api/confessions')) {
      gone.onDeletedHere?.call(deleting);
    }
    gone.prune(data);
    try {
      final decoded = decode(data);
      if (vault != null && owner != null && vaultKey != null && !fromVault) vault.write(owner, vaultKey, data);
      if (vault != null) _onAnswer?.call(path, saved: fromVault);
      return decoded;
    } on FormatException catch (error) {
      // A kept answer the app can no longer read (older shape) is dropped.
      if (fromVault && vault != null && owner != null && vaultKey != null) vault.remove(owner, vaultKey);
      throw DecodeFailure('$method $path: ${error.message}');
    }
  }

  /// Keeps [body] as the answer for `GET [path]`, for a change the app made
  /// itself (a community joined, one left) so the next launch does not paint
  /// the old list. Does nothing for a request the vault does not keep.
  void remember(String path, Object? body, {Map<String, Object?>? query}) {
    final vault = _vault;
    final owner = vault?.owner;
    if (vault == null || owner == null || !vault.keeps(path, query)) return;
    vault.write(owner, ResponseVault.keyFor(path, query), body, force: true);
  }

  /// The kept answer for `GET [path]`, decoded, at once and from memory only;
  /// null when none is loaded, it belongs to nobody signed in, or it no longer
  /// decodes. For a screen that paints its first frame from the last session
  /// and then asks the server as usual. Deleted content is taken out first.
  T? kept<T>(String path, Decode<T> decode, {Map<String, Object?>? query}) {
    final vault = _vault;
    final owner = vault?.owner;
    if (vault == null || owner == null || !vault.keeps(path, query)) return null;
    final key = ResponseVault.keyFor(path, query);
    final data = vault.peek(owner, key);
    if (data == null) return null;
    gone.prune(data);
    try {
      return decode(data);
    } on FormatException {
      vault.remove(owner, key);
      return null;
    }
  }

  /// For calls whose body does not matter (`{ success: true }`).
  static void ignoreBody(Object? _) {}

  /// For calls that return an object to read with [JsonReader].
  static Map<String, Object?> objectBody(Object? data) => JsonReader.map(data, 'response');
}
