import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../network/api_provider.dart';
import '../theme/theme_controller.dart';
import 'version_policy.dart';

/// The installed version (`PackageInfo.version`); bootstrap provides it.
final appVersionProvider = Provider<String?>((ref) => null);

@immutable
class VersionGateState {
  const VersionGateState({this.verdict = VersionVerdict.ok, this.updateUrl});

  final VersionVerdict verdict;

  /// Where "Update" goes (the store listing), when the server gave one.
  final Uri? updateUrl;
}

/// The update gate's decision (mobile/UpdateGate.jsx): asks
/// `GET /api/app/version` at launch, then again whenever the app returns to the
/// foreground at least five minutes after the last answer. It fails open: no
/// answer, an unknown version or an unparseable rule never blocks anyone.
final versionGateProvider = NotifierProvider<VersionGate, VersionGateState>(VersionGate.new);

class VersionGate extends Notifier<VersionGateState> {
  static const recheckAfter = Duration(minutes: 5);

  Duration? _lastCheck;

  @override
  VersionGateState build() {
    final listener = AppLifecycleListener(onResume: _onResume);
    ref.onDispose(listener.dispose);
    unawaited(check());
    return const VersionGateState();
  }

  void _onResume() {
    final last = _lastCheck;
    final now = ref.read(monotonicClockProvider)();
    if (last != null && now - last < recheckAfter) return;
    unawaited(check());
  }

  /// One check; true when the server answered.
  Future<bool> check() async {
    final current = ref.read(appVersionProvider);
    if (current == null || current.isEmpty) return true;
    final AppVersionPolicy policy;
    try {
      policy = await ref.read(apiProvider).app.version();
    } on ApiFailure {
      return false;
    }
    if (!ref.mounted) return false;
    _lastCheck = ref.read(monotonicClockProvider)();
    final rules = policy.android;
    state = VersionGateState(
      verdict: evaluateVersion(current: current, minimum: rules.minimumVersion, latest: rules.latestVersion),
      updateUrl: storeLink(rules.updateUrl),
    );
    return true;
  }
}

/// The store link, if it is one the app may hand to another app: https or the
/// Play Store's `market:` scheme. An empty value means none (the web's
/// truthiness check).
Uri? storeLink(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null) return null;
  return uri.scheme == 'https' || uri.scheme == 'market' ? uri : null;
}
