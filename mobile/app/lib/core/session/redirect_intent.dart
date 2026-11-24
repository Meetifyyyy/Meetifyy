import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where a signed-out user was going when the guards sent them to the opening
/// screen, so sign-in can return them there (shared/utils/redirectIntent.js).
///
/// Held in memory only, like the web's session-scoped intent: a cold start
/// begins fresh. A plain object rather than reactive state: the router's
/// redirect writes it while routes are being parsed (possibly mid-build), and
/// only the sign-in flow reads it, once.
class RedirectIntent {
  String? _location;

  /// The remembered location, without consuming it.
  String? get pending => _location;

  /// Remembers [location] (path + query + fragment).
  void remember(String location) => _location = location;

  /// Returns the remembered location once and forgets it.
  String? take() {
    final location = _location;
    _location = null;
    return location;
  }

  /// Drops any remembered destination (called on sign-out).
  void clear() => _location = null;
}

final redirectIntentProvider = Provider<RedirectIntent>((ref) => RedirectIntent());
