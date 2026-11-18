import '../../core/session/session_status.dart';
import 'routes.dart';

/// Where a navigation to [uri] goes for [status], or null to let it through.
///
/// Mirrors App.jsx: aliases redirect first; static pages open for everyone;
/// public-only pages send a signed-in user to /home; a signed-out user on an
/// app page is sent to the opening screen with the destination remembered
/// ([rememberIntent]), except a shared post, which has a public view, and an
/// unknown path, which shows "not found". While the session is initializing
/// nothing is redirected (the first frame is held until it is decided).
String? guardRedirect(
  SessionStatus status,
  Uri uri, {
  required void Function(String location) rememberIntent,
}) {
  final path = Routes.normalise(uri.path);
  String withRest(String target) => uri.replace(path: target).toString();

  final alias = Routes.aliasOf(path);
  if (alias != null) return withRest(alias);
  if (path != uri.path) return withRest(path);
  if (status == SessionStatus.initializing) return null;
  if (Routes.isStatic(path)) return null;

  final signedIn = status == SessionStatus.signedIn;
  if (Routes.isPublicOnly(path)) return signedIn ? Routes.home : null;
  if (signedIn) return null;

  if (!Routes.isKnown(path) || Routes.isPublicView(path)) return null;
  rememberIntent(uri.toString());
  return Routes.opening;
}
