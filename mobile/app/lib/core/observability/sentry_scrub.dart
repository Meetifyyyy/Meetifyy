import 'package:sentry_flutter/sentry_flutter.dart';

/// What may leave the app in a Sentry event: the rules of the website and the
/// Capacitor app (frontend/src/shared/lib/sentryScrub.js), unchanged.
///
///  - URLs keep their path and parameter NAMES; every query value is dropped.
///  - Keys that look like credentials or personal data are redacted anywhere.
///  - Request cookies, bodies and credential headers are removed.
///  - The user is reduced to the internal id.
///  - Console (print/debugPrint) breadcrumbs are dropped: logs can carry
///    message or post content.
abstract final class SentryScrub {
  static const filtered = '[Filtered]';

  static final _sensitiveKey = RegExp(
    r'pass(word)?|secret|token|authori[sz]ation|cookie|session|csrf|xsrf|api[-_]?key|otp|'
    r'verification[-_]?code|refresh|bearer|signature|credential|private[-_]?key|email|phone|'
    r'^body$|^text$|^content$|^message_?text$',
    caseSensitive: false,
  );

  /// A URL (absolute or a path) with a query, anywhere in a text.
  static final _urlWithQuery = RegExp(r'''(?:https?://|/)[^\s"'<>]*\?[^\s"'<>]*''');

  static bool isSensitiveKey(Object? key) => _sensitiveKey.hasMatch('$key');

  /// Path and parameter names only: every query value becomes [filtered].
  static String scrubUrl(String value) {
    final q = value.indexOf('?');
    if (q < 0) return value;
    final hashAt = value.indexOf('#', q);
    final base = value.substring(0, q);
    final query = value.substring(q + 1, hashAt < 0 ? value.length : hashAt);
    final params = [
      for (final pair in query.split('&'))
        if (pair.isNotEmpty) '${pair.split('=').first}=${Uri.encodeComponent(filtered)}',
    ];
    return '$base${params.isEmpty ? '' : '?${params.join('&')}'}${hashAt < 0 ? '' : '#'}';
  }

  /// Every URL with a query inside [text], scrubbed.
  static String scrubText(String text) => text.replaceAllMapped(_urlWithQuery, (m) => scrubUrl(m[0]!));

  static Object? scrubValue(Object? value, [int depth = 0]) {
    if (value is String) return scrubText(value);
    if (depth > 8) return '[…]';
    if (value is Map) {
      return {
        for (final e in value.entries) '${e.key}': isSensitiveKey(e.key) ? filtered : scrubValue(e.value, depth + 1),
      };
    }
    if (value is Iterable) return [for (final v in value) scrubValue(v, depth + 1)];
    return value;
  }

  static Map<String, dynamic>? _scrubMap(Map<String, dynamic>? map) =>
      map == null ? null : (scrubValue(map) as Map).cast<String, dynamic>();

  /// For errors. Mutates and returns [event]. (`extra` is not scrubbed: the
  /// app never sets it, and the SDK has deprecated it for contexts.)
  static SentryEvent scrubEvent(SentryEvent event) {
    final request = event.request;
    if (request != null) {
      event.request = SentryRequest(
        url: request.url == null ? null : scrubUrl(request.url!),
        method: request.method,
        headers: {
          for (final h in request.headers.entries)
            if (!isSensitiveKey(h.key)) h.key: h.value,
        },
      );
    }
    final user = event.user;
    if (user != null) event.user = user.id == null ? null : SentryUser(id: user.id);
    final crumbs = event.breadcrumbs;
    if (crumbs != null) {
      event.breadcrumbs = [
        for (final c in crumbs) ?scrubBreadcrumb(c),
      ];
    }
    for (final exception in event.exceptions ?? const <SentryException>[]) {
      final value = exception.value;
      if (value != null) exception.value = scrubText(value);
    }
    final message = event.message;
    if (message != null) {
      event.message = SentryMessage(
        scrubText(message.formatted),
        template: message.template == null ? null : scrubText(message.template!),
      );
    }
    final transaction = event.transaction;
    if (transaction != null) event.transaction = scrubUrl(transaction);
    return event;
  }

  /// `beforeBreadcrumb`: null drops the crumb.
  static Breadcrumb? scrubBreadcrumb(Breadcrumb? crumb) {
    if (crumb == null) return null;
    final category = crumb.category ?? '';
    if (category == 'console' || category == 'print' || category == 'log') return null;
    crumb.data = _scrubMap(crumb.data);
    final message = crumb.message;
    if (message != null) crumb.message = scrubText(message);
    return crumb;
  }

  /// The feature an event belongs to, from the route: /messages/abc → "messages".
  static String featureFromPath(String? path) {
    final first = (path ?? '').split('?').first.split('/').where((s) => s.isNotEmpty).firstOrNull;
    return first ?? 'home';
  }
}
