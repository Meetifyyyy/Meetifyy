import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import '../observability/error_reporting.dart';
import '../theme/theme_controller.dart';

/// The code-push updater. Tests override it with a fake; in debug and profile
/// builds, and in any build not made with `shorebird release`, it reports
/// `isAvailable == false` (the normal case there).
final shorebirdUpdaterProvider = Provider<ShorebirdUpdater>((ref) => ShorebirdUpdater());

/// The installed patch number, or null when none is installed (or the updater
/// is not available). Read once at start-up: a patch downloaded later applies
/// on the next cold start, so this never changes while the app runs.
final currentPatchProvider = Provider<int?>((ref) => ref.watch(patchUpdaterProvider));

/// Silent over-the-air patches (docs: mobile/docs/reference/shorebird-plan.md,
/// D3). Reads the installed patch at start-up and tags Sentry with it; whenever
/// the app returns to the foreground at least five minutes after start-up or
/// the last check, downloads a newer patch quietly. The launch check itself is
/// the engine's (`auto_update: true` in shorebird.yaml): it runs natively, so
/// it keeps working even if a bad patch broke this Dart code, which is how the
/// fix for such a patch still arrives. It never
/// restarts the app and never shows anything: the patch applies on the next
/// cold start. Every failure is swallowed (at most a Sentry breadcrumb).
///
/// The state is the installed patch number (null: none).
final patchUpdaterProvider = NotifierProvider<PatchUpdater, int?>(PatchUpdater.new);

class PatchUpdater extends Notifier<int?> {
  static const recheckAfter = Duration(minutes: 5);

  Duration? _lastCheck;
  bool _busy = false;

  @override
  int? build() {
    final listener = AppLifecycleListener(onResume: _onResume);
    ref.onDispose(listener.dispose);
    unawaited(_start());
    return null;
  }

  ShorebirdUpdater? _updater() {
    try {
      final updater = ref.read(shorebirdUpdaterProvider);
      return updater.isAvailable ? updater : null;
    } catch (error) {
      _note('updater unavailable: $error');
      return null;
    }
  }

  Future<void> _start() async {
    final updater = _updater();
    int? number;
    if (updater != null) {
      try {
        number = (await updater.readCurrentPatch())?.number;
      } catch (error) {
        _note('read patch failed: $error');
      }
    }
    if (!ref.mounted) return;
    state = number;
    ErrorReporting.setTag('patch', number?.toString() ?? 'none');
    // The engine has just checked at launch; the next look is on a resume.
    _lastCheck = ref.read(monotonicClockProvider)();
  }

  void _onResume() {
    final last = _lastCheck;
    final now = ref.read(monotonicClockProvider)();
    if (last != null && now - last < recheckAfter) return;
    unawaited(check());
  }

  /// One quiet check on the stable track; downloads a newer patch if there is
  /// one. Never throws, never restarts.
  Future<void> check() async {
    if (_busy) return;
    final updater = _updater();
    if (updater == null) return;
    _busy = true;
    try {
      final status = await updater.checkForUpdate(track: UpdateTrack.stable);
      if (status == UpdateStatus.outdated) {
        await updater.update(track: UpdateTrack.stable);
        _note('patch downloaded; applies on next start');
      }
    } catch (error) {
      _note('check failed: $error');
    } finally {
      _busy = false;
      if (ref.mounted) _lastCheck = ref.read(monotonicClockProvider)();
    }
  }

  void _note(String message) {
    debugPrint('[patch] $message');
    ErrorReporting.breadcrumb(message, category: 'patch');
  }
}
