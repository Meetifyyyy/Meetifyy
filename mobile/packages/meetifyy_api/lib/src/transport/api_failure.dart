import 'package:dio/dio.dart';

import 'json_reader.dart';

/// Every way a request can fail, as one sealed type the app can switch on
/// (transport.js errors: `status`, `code`, `retryAfterSeconds`, `availableAt`).
sealed class ApiFailure implements Exception {
  const ApiFailure(this.message);

  final String message;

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
  String toString() => '$runtimeType: $message';
}

/// No connection, DNS failure, connection reset. [message] is always the
/// plain sentence a person can be shown; the platform's own text (a host name,
/// a socket error) is kept in [detail] for logs only and never reaches a screen.
final class NetworkFailure extends ApiFailure {
  const NetworkFailure([this.detail = '']) : super("Couldn't reach Meetifyy");

  final String detail;

  @override
  String toString() => 'NetworkFailure: $detail';
}

/// The request outlived its deadline.
final class TimeoutFailure extends ApiFailure {
  const TimeoutFailure() : super('The request timed out');
}

/// Cancelled by the caller (a screen closed, a newer request replaced it).
final class CancelledFailure extends ApiFailure {
  const CancelledFailure() : super('The request was cancelled');
}

/// The session was refused while preparing the request (its refresh token
/// is no longer valid); the app has been told to sign out.
final class SessionExpiredFailure extends ApiFailure {
  const SessionExpiredFailure() : super('The session has ended');
}

/// The body did not have the expected shape.
final class DecodeFailure extends ApiFailure {
  const DecodeFailure(super.message);
}

/// The server answered with an error status.
final class HttpFailure extends ApiFailure {
  const HttpFailure({
    required this.status,
    required String message,
    this.code,
    this.retryAfter,
    this.availableAt,
  }) : super(message);

  factory HttpFailure.fromResponse(Response<Object?> response) {
    final status = response.statusCode ?? 0;
    final body = JsonReader.mapOrNull(response.data) ?? const <String, Object?>{};
    final message = _message(body['message']) ?? 'API error $status';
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
  String toString() => 'HttpFailure($status${code == null ? '' : ', $code'}): $message';
}

/// Whether [error] is the connection failing (no network, or no answer in
/// time), as opposed to the server answering with an error or a bad body.
/// Only these failures may tell the user to check their connection.
bool isConnectionFailure(Object? error) => error is NetworkFailure || error is TimeoutFailure;
