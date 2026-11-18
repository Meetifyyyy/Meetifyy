import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/system_ui/keyboard_motion.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

const _ms = Duration(milliseconds: 1);

ImeAnimation _show({double to = 328, int startMs = 1000, Curve? curve}) => ImeAnimation(
  to: to,
  duration: const Duration(milliseconds: 285),
  startedAt: _ms * startMs,
  curve: curve,
);

void main() {
  group('KeyboardMotion', () {
    test('follows the reported inset when nothing animates', () {
      final motion = KeyboardMotion();
      addTearDown(motion.dispose);
      motion.reported(120);
      expect(motion.value, 120);
    });

    test("computes the keyboard's position for each frame, lag included", () {
      final motion = KeyboardMotion(lag: _ms * 31);
      addTearDown(motion.dispose);
      motion.start(_show());
      // Before the keyboard moves on the screen: nothing yet.
      expect(motion.tick(_ms * 1020), isTrue);
      expect(motion.value, 0);
      // Half way through its own clock: the IME curve at 0.5.
      motion.tick(_ms * (1000 + 31 + 142) + const Duration(microseconds: 500));
      expect(motion.value, closeTo(328 * Motion.keyboardCurve.transform(0.5), 0.01));
      // Reported insets trail the keyboard and are ignored meanwhile.
      motion.reported(40);
      expect(motion.value, closeTo(328 * Motion.keyboardCurve.transform(0.5), 0.01));
      // Done: held at the end.
      expect(motion.tick(_ms * 1400), isFalse);
      expect(motion.value, 328);
    });

    test('never steps back to a stale reported inset after an animation', () {
      final motion = KeyboardMotion(lag: Duration.zero);
      addTearDown(motion.dispose);
      motion
        ..start(_show())
        ..tick(_ms * 2000)
        ..end(328)
        // Flutter's own inset is still catching up.
        ..reported(300);
      expect(motion.value, 328);
      motion.reported(328);
      expect(motion.value, 328);
      // From here it follows again (a floating keyboard resized, say).
      motion.reported(250);
      expect(motion.value, 250);
    });

    test('a reversal continues from where the inset is on the screen', () {
      final motion = KeyboardMotion(lag: Duration.zero);
      addTearDown(motion.dispose);
      motion
        ..start(_show())
        ..tick(_ms * 1100);
      final midway = motion.value;
      expect(midway, inExclusiveRange(0, 328));
      motion
        ..start(_show(to: 0, startMs: 1100))
        ..tick(_ms * 1100);
      expect(motion.value, closeTo(midway, 0.01));
      motion.tick(_ms * 1500);
      expect(motion.value, 0);
    });

    test('a jump (no duration) moves at once', () {
      final motion = KeyboardMotion();
      addTearDown(motion.dispose);
      motion.start(const ImeAnimation(to: 200, duration: Duration.zero, startedAt: Duration.zero));
      expect(motion.value, 200);
      expect(motion.animating, isFalse);
    });

    test('remembers the last opening and closing for the Lab', () {
      final motion = KeyboardMotion();
      addTearDown(motion.dispose);
      final show = _show();
      motion.start(show);
      motion.end(328);
      final hide = _show(to: 0);
      motion.start(hide);
      expect(motion.lastShow, same(show));
      expect(motion.lastHide, same(hide));
    });
  });

  test('SampledCurve reads the samples back between points', () {
    final samples = [for (var i = 0; i <= 64; i++) Motion.keyboardCurve.transform(i / 64)];
    final curve = SampledCurve(samples);
    for (final t in [0.0, 0.1, 0.33, 0.5, 0.77, 1.0]) {
      expect(curve.transform(t), closeTo(Motion.keyboardCurve.transform(t), 0.004));
    }
    expect(() => SampledCurve(const [0]), throwsArgumentError);
  });

  testWidgets('the host drives KeyboardInset from the native messages', (tester) async {
    usePhone(tester, width: 1081 / 2.75, height: 2409 / 2.75, top: 0, bottom: 0);
    final container = ProviderContainer.test();
    double? seen;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: KeyboardMotionHost(
          child: Builder(
            builder: (context) {
              seen = KeyboardInset.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(seen, 0);

    Future<void> send(String method, Map<String, Object?> args) async {
      final data = const StandardMethodCodec().encodeMethodCall(MethodCall(method, args));
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(KeyboardMotionHost.channelName, data, (_) {});
    }

    // Started "now" on the frame clock: the host animates to 902 px / 2.75.
    container.read(keyboardMotionProvider).lag = Duration.zero;
    await send('start', {
      'from': 0,
      'to': 902,
      'duration': 285,
      'startedAt': 0,
      'curve': [for (var i = 0; i <= 64; i++) Motion.keyboardCurve.transform(i / 64)],
    });
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    expect(seen, closeTo(902 / 2.75, 0.01));
    await send('end', {'height': 902});
    await tester.pump();
    expect(seen, closeTo(902 / 2.75, 0.01));
  });
}
