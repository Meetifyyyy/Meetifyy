import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_controller.dart';
import 'session_status.dart';
import 'signup_in_progress.dart';

/// The introduction this build ships. Raise it with the backend's and the
/// website's (`introductionStatus.js`).
const int introductionVersion = 1;

/// Which introduction version [session] still has to see, or 0 for none.
///
/// Decided from the server's `introduction`, never from anything this device
/// keeps for itself. A version the server does not know cannot be finished, so
/// it is not asked for; a server that sends no status predates the
/// introduction. A saved profile without one is from before it existed, and
/// that account has not seen it.
int dueIntroduction(SessionState session) {
  final user = session.user;
  if (session.status != SessionStatus.signedIn || user == null) return 0;
  final status = user.introduction;
  if (status == null) return session.fromCache ? introductionVersion : 0;
  final version = status.version < introductionVersion ? status.version : introductionVersion;
  return status.completedVersion >= version ? 0 : version;
}

/// [dueIntroduction] for the signed-in account. Sign-up signs in at its code
/// step and shows its last screens first.
final introductionDueProvider = Provider<int>(
  (ref) => ref.watch(signupInProgressProvider) ? 0 : dueIntroduction(ref.watch(sessionControllerProvider)),
);
