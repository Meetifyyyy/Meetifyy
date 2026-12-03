import 'package:dio/dio.dart';

import '../api_config.dart';
import 'api_failure.dart';
import 'idempotency_key.dart';
import 'json_reader.dart';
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

/// Adds an `Idempotency-Key` to every flagged create, always (D-097).
///
/// The website sends keys only behind `VITE_IDEMPOTENCY_KEYS`, because a
/// browser preflights the custom header and the API's CORS list had to allow
/// it first. A native client sends no preflight, so the app has no switch: an
/// off switch would only let a build ship that duplicates posts on a retry.
///
/// A caller's key ([RequestFlags.idempotencyKey], from a [SubmissionKey])
/// is used as given and implies [RequestFlags.idempotent], so a key can never
/// be dropped. Without one, a fresh key is made per request. Either way it is
/// set once on the request, so the retry after a token refresh reuses it.
class IdempotencyInterceptor extends Interceptor {
  IdempotencyInterceptor();

  static const header = 'Idempotency-Key';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final flags = RequestFlags.of(options);
    final explicit = flags.idempotencyKey;
    final hasExplicit = explicit != null && explicit.isNotEmpty;
    if ((flags.idempotent || hasExplicit) && !options.headers.containsKey(header)) {
      options.headers[header] = hasExplicit ? explicit : newIdempotencyKey();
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
/// - A session the server has ended (`SESSION_ENDED` after a renewal) signs out.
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
      // Renewed, and still refused: the session is over. Sign out instead of
      // leaving every screen with an error. Only while it is still the login
      // that was refused, never one signed in since.
      final response = retryError.response;
      if (response?.statusCode == 401 &&
          JsonReader.mapOrNull(response?.data)?['code'] == 'SESSION_ENDED' &&
          retryError.requestOptions.headers['Authorization'] ==
              'Bearer ${(await _credentials.read())?.accessToken}') {
        await _refresh.expire();
      }
      handler.next(retryError);
    }
  }
}
