import 'package:flutter/widgets.dart' show AppLifecycleState;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/theme/theme_controller.dart';
import 'package:meetifyy/core/updates/patch_updater.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

class _FakeUpdater implements ShorebirdUpdater {
  _FakeUpdater({this.available = true, this.patch, this.status = UpdateStatus.upToDate});

  final bool available;
  int? patch;
  UpdateStatus status;
  Exception? checkError;
  Exception? updateError;
  int checks = 0;
  int updates = 0;
  final List<UpdateTrack?> tracks = [];

  @override
  bool get isAvailable => available;

  @override
  Future<Patch?> readCurrentPatch() async => patch == null ? null : Patch(number: patch!);

  @override
  Future<Patch?> readNextPatch() async => readCurrentPatch();

  @override
  Future<UpdateStatus> checkForUpdate({UpdateTrack? track}) async {
    checks++;
    tracks.add(track);
    final error = checkError;
    if (error != null) throw error;
    return status;
  }

  @override
  Future<void> update({UpdateTrack? track}) async {
    updates++;
    tracks.add(track);
    final error = updateError;
    if (error != null) throw error;
  }
}

void main() {
  late Duration now;

  setUp(() => now = const Duration(minutes: 1));

  /// A container with the updater started and let to finish its start-up.
  Future<ProviderContainer> start(_FakeUpdater updater) async {
    final container = ProviderContainer(
      overrides: [
        shorebirdUpdaterProvider.overrideWithValue(updater),
        monotonicClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    container.listen(patchUpdaterProvider, (_, _) {});
    await _settle();
    return container;
  }

  /// Start-up, then one check (what a resume after five minutes runs).
  Future<ProviderContainer> startAndCheck(_FakeUpdater updater) async {
    final container = await start(updater);
    await container.read(patchUpdaterProvider.notifier).check();
    return container;
  }

  test('start-up reads the patch but leaves the launch check to the engine', () async {
    final updater = _FakeUpdater(patch: 4, status: UpdateStatus.outdated);
    final container = await start(updater);
    expect(container.read(currentPatchProvider), 4);
    expect(updater.checks, 0);
    expect(updater.updates, 0);
  });

  test('no patch installed: the number is null and nothing is shown', () async {
    final container = await start(_FakeUpdater());
    expect(container.read(currentPatchProvider), isNull);
  });

  test('a patch installed: its number is exposed', () async {
    final container = await start(_FakeUpdater(patch: 3));
    expect(container.read(currentPatchProvider), 3);
  });

  test('outdated: the patch is downloaded once, on the stable track, nothing restarts', () async {
    final updater = _FakeUpdater(status: UpdateStatus.outdated);
    final container = await startAndCheck(updater);
    expect(updater.checks, 1);
    expect(updater.updates, 1);
    expect(updater.tracks, [UpdateTrack.stable, UpdateTrack.stable]);
    // The running app keeps its patch: the new one applies on the next start.
    expect(container.read(currentPatchProvider), isNull);
  });

  test('up to date or restart pending: nothing is downloaded', () async {
    final upToDate = _FakeUpdater();
    await startAndCheck(upToDate);
    expect(upToDate.updates, 0);
    final pending = _FakeUpdater(status: UpdateStatus.restartRequired);
    await startAndCheck(pending);
    expect(pending.updates, 0);
  });

  test('a failed check or download, the check limit included, is swallowed', () async {
    final failing = _FakeUpdater(status: UpdateStatus.outdated)
      ..checkError = const UpdateException(message: 'patches_check_limit_exceeded', reason: UpdateFailureReason.unknown);
    final container = await startAndCheck(failing);
    expect(failing.updates, 0);
    expect(container.read(currentPatchProvider), isNull);

    final download = _FakeUpdater(patch: 2, status: UpdateStatus.outdated)
      ..updateError = const UpdateException(message: 'offline', reason: UpdateFailureReason.downloadFailed);
    final other = await startAndCheck(download);
    expect(download.updates, 1);
    expect(other.read(currentPatchProvider), 2);

    final odd = _FakeUpdater()..checkError = Exception('anything');
    await startAndCheck(odd);
    expect(odd.checks, 1);
  });

  test('unavailable (debug, profile, tests): nothing is called', () async {
    final updater = _FakeUpdater(available: false, patch: 9, status: UpdateStatus.outdated);
    final container = await startAndCheck(updater);
    expect(updater.checks, 0);
    expect(updater.updates, 0);
    expect(container.read(currentPatchProvider), isNull);
  });

  test('resume: not re-checked within five minutes, checked after', () async {
    final updater = _FakeUpdater();
    await start(updater);
    expect(updater.checks, 0);

    TestWidgetsFlutterBinding.ensureInitialized();
    void resume() {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    void pause() {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    }

    now += const Duration(minutes: 4);
    pause();
    resume();
    await _settle();
    expect(updater.checks, 0);

    now += const Duration(minutes: 2);
    pause();
    resume();
    await _settle();
    expect(updater.checks, 1);
  });
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
