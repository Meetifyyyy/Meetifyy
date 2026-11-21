import '../../core/session/session_status.dart';
import 'routes.dart';

/// Where a navigation to [uri] goes for [status], or null to let it through.
///
/// Mirrors App.jsx: aliases redirect first; static pages open for everyone;
/// public-only pages send a signed-in user to /home; a signed-out user on an
/// app page is sent to the opening screen with the destination remembered
/// ([rememberIntent]), except a shared post, which has a public view, and an
/// unknown path, which shows "not found". A user who has just signed in on a
/// public page goes to the remembered destination ([takeIntent]) or /home.
/// While the session is initializing nothing is redirected.
String? guardRedirect(
  SessionStatus status,
  Uri uri, {
  required void Function(String location) rememberIntent,
  String? Function()? takeIntent,
  bool signupInProgress = false,
}) {
  final path = Routes.normalise(uri.path);
  String withRest(String target) => uri.replace(path: target).toString();

  final alias = Routes.aliasOf(path);
  if (alias != null) return withRest(alias);
  if (path != uri.path) return withRest(path);
  if (status == SessionStatus.initializing) return null;
  if (Routes.isStatic(path)) return null;

  final signedIn = status == SessionStatus.signedIn;
  // Sign-up signs in at its code step and still has the photo and the
  // finishing screen to show (isSignupInProgress, SignupContext.jsx).
  if (signedIn && path == Routes.signup && signupInProgress) return null;
  if (Routes.isPublicOnly(path)) return signedIn ? (takeIntent?.call() ?? Routes.home) : null;
  if (signedIn) return null;

  if (!Routes.isKnown(path) || Routes.isPublicView(path)) return null;
  rememberIntent(uri.toString());
  return Routes.opening;
}
