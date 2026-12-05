import 'package:dio/dio.dart';

import 'json_reader.dart';

/// What any failure says when there is nothing more useful a person can read.
const genericFailureMessage = 'Something went wrong. Try again.';

/// Every way a request can fail, as one sealed type the app can switch on
/// (transport.js errors: `status`, `code`, `retryAfterSeconds`, `availableAt`).
///
/// [message] is ALWAYS a short sentence a person can be shown: screens print
/// it as it is. Technical text (a socket error, a host name, a stack of
/// "type 'Null' is not a subtype", an HTML error page, a decode path) goes in
/// [detail], which is for logs and Sentry only and never reaches a screen.
/// `api_failure_test.dart` holds every kind to that.
sealed class ApiFailure implements Exception {
  const ApiFailure(this.message);

  final String message;

  /// The technical cause, for logs only. Never shown.
  String get detail => '';

  /// Maps a Dio error to a failure.
  factory ApiFailure.fromDio(DioException error) {
    final chosen = error.error;
    if (chosen is ApiFailure) return chosen;
    final response = error.response;
    switch (error.type) {
      case DioExceptionType.connectionTimeout ||
            DioExceptionType.sendTimeout ||
            DioExceptionType.receiveTimeout ||
            DioExceptionType.transformTimeout:
        return const TimeoutFailure();
      case DioExceptionType.cancel:
        return const CancelledFailure();
      case DioExceptionType.connectionError || DioExceptionType.unknown || DioExceptionType.badCertificate:
        if (response == null) return NetworkFailure(error.message ?? 'Network error');
      case DioExceptionType.badResponse:
        break;
    }
    if (response == null) return NetworkFailure(error.message ?? 'Network error');
    return HttpFailure.fromResponse(response);
  }

  @override
  String toString() => detail.isEmpty ? '$runtimeType: $message' : '$runtimeType: $message ($detail)';
}

/// No connection, DNS failure, connection reset. [message] is always the
/// plain sentence a person can be shown; the platform's own text (a host name,
/// a socket error) is kept in [detail] for logs only and never reaches a screen.
final class NetworkFailure extends ApiFailure {
  const NetworkFailure([this.detail = '']) : super("Couldn't reach Meetifyy");

  @override
  final String detail;

  @override
  String toString() => 'NetworkFailure: $detail';
}

/// The request outlived its deadline.
final class TimeoutFailure extends ApiFailure {
  const TimeoutFailure() : super("Couldn't reach Meetifyy");

  @override
  String get detail => 'the request timed out';
}

/// Cancelled by the caller (a screen closed, a newer request replaced it).
final class CancelledFailure extends ApiFailure {
  const CancelledFailure() : super('The request was cancelled');
}

/// The session was refused while preparing the request (its refresh token
/// is no longer valid); the app has been told to sign out.
final class SessionExpiredFailure extends ApiFailure {
  const SessionExpiredFailure() : super("You've been signed out. Sign in again.");
}

/// The body did not have the expected shape. What did not fit is [detail];
/// a person only ever sees [genericFailureMessage].
final class DecodeFailure extends ApiFailure {
  const DecodeFailure(this.detail) : super(genericFailureMessage);

  @override
  final String detail;
}

/// The server answered with an error status.
final class HttpFailure extends ApiFailure {
  const HttpFailure({
    required this.status,
    required String message,
    this.code,
    this.retryAfter,
    this.availableAt,
  }) : _serverMessage = message,
       super(message);

  final String _serverMessage;

  /// The server's own words when they are meant for a person: a 4xx with a
  /// short single sentence ("Title is too long", "You already joined"). A 5xx,
  /// an HTML page, a stack trace or anything long is [genericFailureMessage];
  /// the raw text stays in [detail].
  @override
  String get message => status < 500 && isPersonReadable(_serverMessage) ? _serverMessage : genericFailureMessage;

  @override
  String get detail => _serverMessage;

  factory HttpFailure.fromResponse(Response<Object?> response) {
    final status = response.statusCode ?? 0;
    final body = JsonReader.mapOrNull(response.data) ?? const <String, Object?>{};
    final message = _message(body['message']) ?? 'API error $status';  // not person-readable: shown as the generic sentence
    var code = JsonReader.stringOrNull(body, 'code');
    Duration? retryAfter;
    if (status == 429) {
      code ??= 'rate_limited';
      final seconds = JsonReader.numOrNull(body, 'retryAfterSeconds') ??
          num.tryParse(response.headers.value('retry-after') ?? '');
      if (seconds != null && seconds > 0) retryAfter = Duration(milliseconds: (seconds * 1000).round());
    }
    final availableAt = DateTime.tryParse(JsonReader.stringOrNull(body, 'availableAt') ?? '');
    return HttpFailure(status: status, message: message, code: code, retryAfter: retryAfter, availableAt: availableAt);
  }

  /// NestJS validation errors send `message` as a list; the first one reads best.
  static String? _message(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    if (value is List && value.isNotEmpty && value.first is String) return value.first as String;
    return null;
  }

  final int status;

  /// The server's error code (`ACCOUNT_SUSPENDED`, `rate_limited`, …).
  final String? code;

  /// For 429: how long to wait before retrying.
  final Duration? retryAfter;

  /// When an action becomes available again (cool-downs).
  final DateTime? availableAt;

  bool get isUnauthorized => status == 401;
  bool get isForbidden => status == 403;
  bool get isNotFound => status == 404;
  bool get isRateLimited => status == 429;
  bool get isServerError => status >= 500;

  @override
  String toString() => 'HttpFailure($status${code == null ? '' : ', $code'}): $_serverMessage';
}

/// Whether [text] reads as a sentence meant for a person, not a developer.
bool isPersonReadable(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 140 || t.contains('\n') || t.contains('<')) return false;
  return !RegExp(
    r"exception|error:|stack|subtype|null check|prisma|dio|socket|errno|http[s]?://|/api/|internal server|^api error|\bat [\w./]+:\d|cannot (get|post|put|patch|delete) /",
    caseSensitive: false,
  ).hasMatch(t);
}

/// Whether [error] is the connection failing (no network, or no answer in
/// time), as opposed to the server answering with an error or a bad body.
/// Only these failures may tell the user to check their connection.
bool isConnectionFailure(Object? error) => error is NetworkFailure || error is TimeoutFailure;
