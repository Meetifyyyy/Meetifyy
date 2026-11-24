import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Injectable URL launcher so website hand-offs, `mailto:` and `tel:` actions
/// can be verified cleanly in widget tests.
typedef ExternalUrlLauncher = Future<bool> Function(Uri uri, {LaunchMode mode});

Future<bool> _defaultLaunchUrl(Uri uri, {LaunchMode mode = LaunchMode.externalApplication}) async {
  try {
    return await launchUrl(uri, mode: mode);
  } on Object {
    return false;
  }
}

final externalUrlLauncherProvider = Provider<ExternalUrlLauncher>(
  (ref) => _defaultLaunchUrl,
);
