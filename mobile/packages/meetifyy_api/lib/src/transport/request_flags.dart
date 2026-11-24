import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

/// Per-request transport behaviour, carried in Dio's `extra`.
@immutable
class RequestFlags {
  const RequestFlags({
    this.public = false,
    this.bearer,
    this.idempotent = false,
    this.idempotencyKey,
    this.timeout,
  });

  /// Callable without a session: no credentials attached, and a 401 is an
  /// answer, not a reason to refresh (core/api/paths.js PUBLIC_PATHS).
  final bool public;

  /// An explicit credential for this call only (the signup hand-over passes
  /// the Supabase access token, CLAUDE.md §9b): sent instead of the stored
  /// session, never refreshed.
  final String? bearer;

  /// A create that should carry an `Idempotency-Key` when enabled.
  final bool idempotent;

  /// Explicit idempotency key to reuse across manual submission retries.
  final String? idempotencyKey;

  /// Overrides the client's default deadline.
  final Duration? timeout;

  static const _key = 'meetifyy.flags';
  static const _retriedKey = 'meetifyy.retried';

  Map<String, Object?> get extra => {_key: this};

  static RequestFlags of(RequestOptions options) => options.extra[_key] as RequestFlags? ?? const RequestFlags();

  /// Whether this request is already the one retry after a refresh.
  static bool isRetry(RequestOptions options) => options.extra[_retriedKey] == true;

  static void markRetry(RequestOptions options) => options.extra[_retriedKey] = true;
}
