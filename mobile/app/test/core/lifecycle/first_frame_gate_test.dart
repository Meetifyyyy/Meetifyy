import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/first_frame_gate.dart';
import 'package:meetifyy/core/lifecycle/launch_marks.dart';

String? lastRelease() => LaunchMarks.entries.map((e) => e.$1).where((n) => n.startsWith('splash-release')).lastOrNull;

void main() {
  setUp(LaunchMarks.reset);

  testWidgets('released right after the first build when nothing waits', (tester) async {
    final gate = FirstFrameGate.hold(tester.binding);
    expect(FirstFrameGate.holding, isTrue);
    gate.firstBuildDone();
    expect(FirstFrameGate.holding, isFalse);
    expect(lastRelease(), 'splash-release:frames');
  });

  testWidgets('waits for the first screen\'s essentials', (tester) async {
    final gate = FirstFrameGate.hold(tester.binding);
    final photos = Completer<void>();
    FirstFrameGate.waitFor(photos.future);
    gate.firstBuildDone();
    expect(FirstFrameGate.holding, isTrue);
    photos.complete();
    await tester.pump();
    expect(FirstFrameGate.holding, isFalse);
    expect(lastRelease(), 'splash-release:ready');
  });

  testWidgets('a failed essential still releases', (tester) async {
    final gate = FirstFrameGate.hold(tester.binding);
    FirstFrameGate.waitFor(Future<void>.error(StateError('decode failed')));
    gate.firstBuildDone();
    await tester.pump();
    expect(FirstFrameGate.holding, isFalse);
  });

  testWidgets('never longer than the cap', (tester) async {
    final gate = FirstFrameGate.hold(tester.binding);
    FirstFrameGate.waitFor(Completer<void>().future);
    gate.firstBuildDone();
    await tester.pump(const Duration(milliseconds: 899));
    expect(FirstFrameGate.holding, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(FirstFrameGate.holding, isFalse);
    expect(lastRelease(), 'splash-release:timer');
  });

  testWidgets('extendCap holds longer for a slow first screen, never shorter', (tester) async {
    final gate = FirstFrameGate.hold(tester.binding);
    FirstFrameGate.extendCap(const Duration(milliseconds: 1500));
    FirstFrameGate.extendCap(const Duration(milliseconds: 100)); // never shortens
    FirstFrameGate.waitFor(Completer<void>().future);
    gate.firstBuildDone();
    await tester.pump(const Duration(milliseconds: 1400));
    expect(FirstFrameGate.holding, isTrue);
    await tester.pump(const Duration(milliseconds: 150));
    expect(FirstFrameGate.holding, isFalse);
    expect(lastRelease(), 'splash-release:timer');
  });

  testWidgets('a wait after the release is ignored', (tester) async {
    FirstFrameGate.hold(tester.binding).firstBuildDone();
    FirstFrameGate.waitFor(Completer<void>().future);
    expect(FirstFrameGate.holding, isFalse);
  });

  testWidgets('afterFirstFrameShown waits for the release and the frame after it', (tester) async {
    final gate = FirstFrameGate.hold(tester.binding);
    final photos = Completer<void>();
    FirstFrameGate.waitFor(photos.future);
    gate.firstBuildDone();
    var shown = false;
    FirstFrameGate.afterFirstFrameShown(() => shown = true);
    await tester.pump();
    expect(shown, isFalse, reason: 'still held');
    photos.complete();
    await tester.pump();
    await tester.pump();
    expect(shown, isTrue);
  });

  test('fullyDrawn is reported once', () {
    LaunchMarks.start();
    LaunchMarks.fullyDrawn('opening');
    LaunchMarks.fullyDrawn('home');
    expect(LaunchMarks.entries.map((e) => e.$1).where((n) => n.startsWith('fully-drawn')), ['fully-drawn:opening']);
  });
}
