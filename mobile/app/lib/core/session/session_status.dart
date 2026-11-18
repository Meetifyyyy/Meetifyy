import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether there is a signed-in user (AuthContext.jsx AUTH_STATUS).
enum SessionStatus {
  /// Start-up has not decided yet; routing waits (the first frame is held).
  initializing,
  signedOut,
  signedIn,
}

/// The session status the router guards read.
///
/// PLACEHOLDER (listed in mobile/docs/PROGRESS.md): always [SessionStatus.signedOut]
/// until the session controller (credential store, local-first boot, login,
/// refresh, reset) lands later in P1 and overrides this provider's source.
final sessionStatusProvider = Provider<SessionStatus>((ref) => SessionStatus.signedOut);
