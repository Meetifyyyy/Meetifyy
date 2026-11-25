import 'package:meetifyy_api/meetifyy_api.dart';

/// The line under a "couldn't load" title. It names the connection only when
/// the connection is what failed; a server or decoding failure (which a check
/// of the connection would not fix) asks to try again. `check_code` refuses
/// "Check your connection" in a file that does not make this distinction.
String retryHint(Object? error) =>
    isConnectionFailure(error) ? 'Check your connection and try again.' : 'Please try again.';
