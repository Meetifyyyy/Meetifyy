import 'package:dio/dio.dart';

import '../api_config.dart';
import 'api_failure.dart';
import 'idempotency_key.dart';
import 'refresh_coordinator.dart';
import 'request_flags.dart';
import 'session_credentials.dart';

/// Identifies the installed app on every request: `Origin: https://localhost`
/// (tokens in bodies, sessions labelled as the app), the app's User-Agent, and
/// JSON.
class NativeIdentityInterceptor extends Interceptor {
  NativeIdentityInterceptor(this._userAgent);

  final String _userAgent;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.headers['Origin'] = ApiConfig.nativeOrigin;
    options.headers['User-Agent'] = _userAgent;
    options.headers['Accept'] = Headers.jsonContentType;
    handler.next(options);
  }
}

/// Adds an `Idempotency-Key` to flagged creates when the feature is on. The
/// key is set once on the request, so the retry after a refresh reuses it.
class IdempotencyInterceptor extends Interceptor {
  IdempotencyInterceptor({required this.enabled});

  final bool enabled;

  static const header = 'Idempotency-Key';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final flags = RequestFlags.of(options);
    if (enabled && flags.idempotent && !options.headers.containsKey(header)) {
      options.headers[header] = (flags.idempotencyKey != null && flags.idempotencyKey!.isNotEmpty)
          ? flags.idempotencyKey
          : newIdempotencyKey();
    }
    handler.next(options);
  }
}

/// Session headers and the 401 → refresh → one retry rule (transport.js).
///
/// - Public calls carry no credentials; an explicit bearer replaces the
///   session for that call and is never refreshed.
/// - An access token about to expire (< 30 s) is refreshed before sending, so
///   a known-dead token never makes a round trip.
/// - A 401 refreshes once (single flight) and retries the request once with
///   the renewed token and session id. If another request already renewed the
///   token, the retry goes out without rotating again.
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this._dio,
    required this._credentials,
    required this._refresh,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const _expiryMargin = Duration(seconds: 30);

  final Dio _dio;
  final SessionCredentials _credentials;
  final RefreshCoordinator _refresh;
  final DateTime Function() _clock;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final flags = RequestFlags.of(options);
    final bearer = flags.bearer;
    if (bearer != null) {
      options.headers['Authorization'] = 'Bearer $bearer';
      return handler.next(options);
    }
    if (flags.public) return handler.next(options);

    var tokens = await _credentials.read();
    if (tokens != null && !tokens.isAccessUsable(_clock(), margin: _expiryMargin)) {
      final outcome = await _refresh.refresh();
      if (outcome == RefreshOutcome.expired) {
        return handler.reject(
          DioException(requestOptions: options, error: const SessionExpiredFailure()),
        );
      }
      if (outcome == RefreshOutcome.renewed) tokens = await _credentials.read();
    }
    if (tokens != null) {
      options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
      final sessionId = tokens.sessionId;
      if (sessionId != null) options.headers['x-session-id'] = sessionId;
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final flags = RequestFlags.of(options);
    if (err.response?.statusCode != 401 || flags.public || flags.bearer != null || RequestFlags.isRetry(options)) {
      return handler.next(err);
    }

    final sent = options.headers['Authorization'];
    final current = await _credentials.read();
    final renewedElsewhere = current != null && sent != 'Bearer ${current.accessToken}';
    if (!renewedElsewhere) {
      final outcome = await _refresh.refresh();
      if (outcome != RefreshOutcome.renewed) return handler.next(err);
    }

    RequestFlags.markRetry(options);
    try {
      handler.resolve(await _dio.fetch<Object?>(options));
    } on DioException catch (retryError) {
      handler.next(retryError);
    }
  }
}
