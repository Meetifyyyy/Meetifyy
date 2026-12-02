import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_controller.dart';
import 'session_status.dart';

/// What the app knows about whether the signed-in account is verified.
///
/// Three states on purpose: "not verified" is something the app must KNOW, not
/// what it falls back to. A box telling a verified person to verify (the bug
/// this type exists for) came from reading a missing user, a saved profile
/// from before they verified, or an absent field as "unverified".
enum VerificationState {
  /// Nobody signed in yet, the profile is not loaded, the field is missing, or
  /// the only answer is a saved, unconfirmed "not verified". Shows nothing.
  unknown,

  /// The account is verified.
  verified,

  /// The server said so: UNVERIFIED, PENDING, REJECTED, RESUBMISSION_REQUIRED.
  notVerified;

  bool get isVerified => this == verified;

  /// True only when the app positively knows the account is not verified; the
  /// one condition under which a "verify your account" prompt may show.
  bool get isKnownNotVerified => this == notVerified;
}

/// The single reading of a session's verification, the only place that turns
/// `verificationStatus` into a [VerificationState].
///
/// - A saved profile ([SessionState.fromCache]) is believed when it says
///   VERIFIED (verification is not taken away in normal use), but a saved
///   "not verified" may be older than the person's verification, so it stays
///   [VerificationState.unknown] until `/api/auth/me` has answered.
/// - Status is compared case-insensitively and trimmed.
VerificationState verificationOfSession(SessionState session) {
  final user = session.user;
  if (session.status != SessionStatus.signedIn || user == null) return VerificationState.unknown;
  final status = user.verificationStatus?.trim().toUpperCase();
  if (status == null || status.isEmpty) return VerificationState.unknown;
  if (status == 'VERIFIED') return VerificationState.verified;
  return session.fromCache ? VerificationState.unknown : VerificationState.notVerified;
}

/// Watch this, never `user?.isVerified`, wherever the answer decides what the
/// screen shows (enforced by the workspace rules: a `?? false` on it is refused).
final verificationStateProvider = Provider<VerificationState>(
  (ref) => verificationOfSession(ref.watch(sessionControllerProvider)),
);
