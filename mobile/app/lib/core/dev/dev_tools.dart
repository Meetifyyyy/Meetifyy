import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';

/// Whether this build has developer tools (the Component Lab and its
/// text-size override): development builds that are not release builds,
/// i.e. debug and profile. The closed-testing bundle (release, development
/// API) and production never have them. Set by bootstrap ([devToolsFor]);
/// off unless it says so.
final devToolsProvider = Provider<bool>((ref) => false);

/// The [devToolsProvider] value for a build with [config].
bool devToolsFor(AppConfig config, {bool release = kReleaseMode}) =>
    !release && config.environment == AppEnvironment.development;

/// The Component Lab's text size, applied to the whole app while set, so a
/// sheet is reviewed at 1.3 or 2.0 without touching the phone's settings
/// (K-01). Linear, unlike Android 14's own curve; null follows the system.
final labTextScaleProvider = NotifierProvider<LabTextScale, double?>(LabTextScale.new);

class LabTextScale extends Notifier<double?> {
  @override
  double? build() => null;

  void set(double? scale) => state = scale;
}
