import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The platform's connectivity reports (Android's connectivity callbacks,
/// what the Capacitor Network plugin wraps). Overridable in tests.
final connectivityProvider = Provider<Connectivity>((ref) => Connectivity());

/// What the app says when something needs the network and there is none
/// (shared/lib/offlineNotice.js `OFFLINE_MESSAGE`).
const offlineMessage = "You're offline";

/// What the app says when the device HAS a network but the server did not
/// answer (timeout, DNS failure, server down). Never "You're offline": that is
/// only for a device with no connection at all ([onlineProvider] false).
const unreachableMessage = "Couldn't reach Meetifyy. Try again.";

/// Whether the device has a network (shared/lib/networkStatus.js `isOnline`).
/// Online until told otherwise, as `navigator.onLine` starts; a platform that
/// cannot tell (tests, a missing plugin) stays online.
///
/// "Online" means a network with internet capability exists, validated or not:
/// Android leaves a network unvalidated for seconds after every switch (and for
/// good where its probe is blocked) though traffic flows, so the web counts
/// only "no connection of any kind" as offline (platform/capacitor/network.js),
/// and connectivity_plus reports the same.
final onlineProvider = NotifierProvider<OnlineStatus, bool>(OnlineStatus.new);

class OnlineStatus extends Notifier<bool> {
  /// A change event arrived: it is newer than the launch read still in flight.
  bool _heard = false;

  @override
  bool build() {
    _heard = false;
    final connectivity = ref.watch(connectivityProvider);
    final subscription = connectivity.onConnectivityChanged.listen((results) {
      _heard = true;
      _apply(results);
    }, onError: (Object _) {});
    ref.onDispose(subscription.cancel);
    unawaited(_initial(connectivity));
    return true;
  }

  Future<void> _initial(Connectivity connectivity) async {
    try {
      final results = await connectivity.checkConnectivity();
      if (ref.mounted && !_heard) _apply(results);
    } on PlatformException {
      // Unknown: stay online.
    } on MissingPluginException {
      // Unknown: stay online.
    }
  }

  /// Offline only when the platform reports no connection of any kind
  /// (`[none]`); an empty report is not information.
  void _apply(List<ConnectivityResult> results) {
    if (results.isEmpty) return;
    final online = results.any((r) => r != ConnectivityResult.none);
    if (online != state) state = online;
  }
}

/// Counts returns to the network: changes only when the device comes back
/// online, so a widget keyed by it retries what failed while offline without
/// being rebuilt when the connection drops.
final reconnectEpochProvider = NotifierProvider<ReconnectEpoch, int>(ReconnectEpoch.new);

class ReconnectEpoch extends Notifier<int> {
  @override
  int build() {
    ref.listen<bool>(onlineProvider, (previous, online) {
      if (previous == false && online) state++;
    });
    return 0;
  }
}
