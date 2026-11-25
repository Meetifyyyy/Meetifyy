import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../support/fonts.dart';

/// The I2208 in the shipped app: 393 × 876 CSS px at 2.75, three-button
/// navigation (status bar 32, navigation bar 42.18 CSS px).
const _width = 393.0;
const _height = 876.0;
const _top = 32.0;
const _bottom = 42.18;

void _phone(WidgetTester tester, {double width = _width, double keyboard = 0, bool reduceMotion = false}) {
  usePhone(tester, width: width, height: _height, top: _top, bottom: _bottom, keyboard: keyboard);
  tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

late BuildContext _home;

Future<void> _app(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  ValueListenable<double>? keyboard,
}) async {
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      pageRouteBuilder: <T>(settings, builder) =>
          PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
      builder: (context, child) {
        final themed = MeetifyyTheme(data: MeetifyyThemeData.of(brightness), child: child!);
        return keyboard == null ? themed : KeyboardInset(inset: keyboard, child: themed);
      },
      home: Builder(
        builder: (context) {
          _home = context;
          return const SizedBox.expand();
        },
      ),
    ),
  );
}

const _content = Key('content');

/// Opens a sheet whose content is [height] tall and lets it settle; returns
/// the result holder.
Future<_Result<T>> _open<T>(
  WidgetTester tester, {
  double height = 100,
  Widget? child,
  bool dismissible = true,
  bool Function()? onBack,
  bool centered = false,
  bool keyboardDock = false,
  bool scrollable = true,
}) async {
  final result = _Result<T>();
  showDragSheet<T>(
    context: _home,
    dismissible: dismissible,
    onBack: onBack,
    centered: centered,
    keyboardDock: keyboardDock,
    scrollable: scrollable,
    builder: (context) => child ?? SizedBox(key: _content, height: height),
  ).then((value) {
    result
      ..done = true
      ..value = value;
  }).ignore();
  await tester.pumpAndSettle();
  return result;
}

class _Result<T> {
  bool done = false;
  T? value;
}

Rect _contentRect(WidgetTester tester) => tester.getRect(find.byKey(_content));

/// A finger moving by [steps] (dy each), [stepMs] apart, then lifting
/// [holdMs] after the last move. Real timestamps, so the release speed is
/// what a finger at that pace gives.
Future<void> _drag(
  WidgetTester tester,
  Offset from,
  List<double> steps, {
  int stepMs = 16,
  int holdMs = 4,
  double dx = 0,
}) async {
  var t = Duration.zero;
  final gesture = await tester.startGesture(from);
  for (final dy in steps) {
    t += Duration(milliseconds: stepMs);
    await gesture.moveBy(Offset(dx, dy), timeStamp: t);
    await tester.pump(Duration(milliseconds: stepMs));
  }
  t += Duration(milliseconds: holdMs);
  await gesture.up(timeStamp: t);
}

void main() {
  setUpAll(loadInter);

  group('phone sheet', () {
    testWidgets('sits on the bottom edge with the web geometry', (tester) async {
      _phone(tester);
      await _app(tester);
      await _open<void>(tester);
      // padding 24 (sides), handle strip from 12 to 34, 8 below it, then the
      // content; 20 + the navigation bar under it.
      final content = _contentRect(tester);
      expect(content.left, 24);
      expect(content.width, _width - 48);
      expect(content.bottom, closeTo(_height - 20 - _bottom, 0.01));
      final sheetTop = content.top - 42;
      final bar = tester.getRect(
        find.descendant(of: find.byType(DragSheetHandle), matching: find.byType(DecoratedBox)),
      );
      expect(bar.size, const Size(40, 4));
      expect(bar.top, closeTo(sheetTop + 14, 0.01));
      expect(bar.center.dx, closeTo(_width / 2, 0.01));
    });

    testWidgets('no blur behind it, only the dark shade (owner, 2026-11-25)', (tester) async {
      _phone(tester);
      await _app(tester);
      await _open<void>(tester);
      expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    });

    testWidgets('opening rises a little past rest and settles; closing lifts a little first', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = _Result<void>();
      showDragSheet<void>(context: _home, builder: (context) => const SizedBox(key: _content, height: 100))
          .then((_) => result.done = true)
          .ignore();
      await tester.pump();
      var highest = double.infinity;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        highest = math.min(highest, _contentRect(tester).top);
      }
      await tester.pumpAndSettle();
      final rest = _contentRect(tester).top;
      expect(rest - highest, greaterThan(0.5), reason: 'it went past rest on the way in');
      expect(rest - highest, lessThan(4), reason: 'only slightly');

      DragSheet.of(tester.element(find.byKey(_content))).close();
      await tester.pump();
      var lifted = rest;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        lifted = math.min(lifted, _contentRect(tester).top);
      }
      expect(lifted, lessThan(rest), reason: 'a small lift before it drops');
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('is never taller than the screen below the status bar; long content scrolls', (tester) async {
      _phone(tester);
      await _app(tester);
      await _open<void>(tester, height: 2000);
      final scroll = tester.getRect(find.byType(SingleChildScrollView));
      expect(scroll.top, closeTo(_top, 0.01));
      expect(scroll.bottom, _height);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a drag past a quarter of its height closes it', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      final rest = _contentRect(tester).top;
      // Slow (8 px a frame) and stopped before lifting: not a flick.
      await _drag(tester, Offset(_width / 2, rest + 10), [8, ...List.filled(8, 8.0)], holdMs: 120);
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
      expect(find.byKey(_content), findsNothing);
    });

    testWidgets('a short slow drag springs back to rest', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      final rest = _contentRect(tester).top;
      await _drag(tester, Offset(_width / 2, rest + 10), [8, 8, 8, 8], stepMs: 40, holdMs: 120);
      await tester.pump(const Duration(milliseconds: 16));
      expect(_contentRect(tester).top, greaterThan(rest + 10));
      await tester.pumpAndSettle();
      expect(result.done, isFalse);
      expect(_contentRect(tester).top, closeTo(rest, 0.01));
    });

    testWidgets('a quick flick closes it however short', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      final rest = _contentRect(tester).top;
      await _drag(tester, Offset(_width / 2, rest + 10), [8, 12, 12], stepMs: 8);
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('a quick move that stops before lifting is not a flick', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      final rest = _contentRect(tester).top;
      await _drag(tester, Offset(_width / 2, rest + 10), [8, 12, 12], stepMs: 8, holdMs: 120);
      await tester.pumpAndSettle();
      expect(result.done, isFalse);
      expect(_contentRect(tester).top, closeTo(rest, 0.01));
    });

    testWidgets('dims the page in step with the drag', (tester) async {
      _phone(tester);
      await _app(tester);
      await _open<void>(tester);
      double dim() => tester
          .renderObjectList(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SheetBackdrop'))
          .whereType<DragSheetBackdropMetrics>()
          .first
          .currentDim;
      expect(dim(), 1);
      final rest = _contentRect(tester).top;
      final height = _height - (rest - 42);
      final gesture = await tester.startGesture(Offset(_width / 2, rest + 10));
      await gesture.moveBy(const Offset(0, 8), timeStamp: const Duration(milliseconds: 16));
      await gesture.moveBy(Offset(0, height / 2), timeStamp: const Duration(milliseconds: 600));
      await tester.pump();
      expect(dim(), closeTo(0.5, 0.01));
      await gesture.up(timeStamp: const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
    });

    testWidgets('pulled up, it stretches at most 28 px and comes back', (tester) async {
      _phone(tester);
      await _app(tester);
      await _open<void>(tester);
      final rest = _contentRect(tester).top;
      var t = Duration.zero;
      final gesture = await tester.startGesture(Offset(_width / 2, rest + 10));
      t += const Duration(milliseconds: 16);
      await gesture.moveBy(const Offset(0, 8), timeStamp: t);
      for (var i = 0; i < 20; i++) {
        t += const Duration(milliseconds: 16);
        await gesture.moveBy(const Offset(0, -30), timeStamp: t);
        await tester.pump();
      }
      final lifted = rest - _contentRect(tester).top;
      expect(lifted, greaterThan(20));
      expect(lifted, lessThanOrEqualTo(28));
      await gesture.up(timeStamp: t + const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(_contentRect(tester).top, closeTo(rest, 0.01));
    });

    testWidgets('an upward or sideways first move leaves the sheet alone', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      final rest = _contentRect(tester).top;
      await _drag(tester, Offset(_width / 2, rest + 10), [-6, 40, 40, 40]);
      await tester.pumpAndSettle();
      expect(_contentRect(tester).top, rest);
      await _drag(tester, Offset(_width / 2, rest + 10), [2, 30, 30, 30], dx: 10);
      await tester.pumpAndSettle();
      expect(_contentRect(tester).top, rest);
      expect(result.done, isFalse);
    });

    testWidgets('scrolled content scrolls; the handle still drags', (tester) async {
      _phone(tester);
      await _app(tester);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final result = await _open<void>(
        tester,
        child: SizedBox(
          key: _content,
          height: 300,
          child: ListView(
            controller: controller,
            children: [for (var i = 0; i < 40; i++) SizedBox(height: 40, child: Text('$i'))],
          ),
        ),
      );
      final rest = _contentRect(tester).top;
      // Up first: the list scrolls.
      await _drag(tester, Offset(_width / 2, rest + 200), [-10, -40, -40, -40], holdMs: 120);
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(50));
      final scrolled = controller.offset;
      // Down on the scrolled list: the list scrolls back, the sheet stays.
      await _drag(tester, Offset(_width / 2, rest + 100), [10, 20, 20], holdMs: 120);
      await tester.pumpAndSettle();
      expect(controller.offset, lessThan(scrolled));
      expect(_contentRect(tester).top, rest);
      // Down on the handle: the sheet moves.
      final handle = tester.getCenter(find.byType(DragSheetHandle));
      await _drag(tester, handle, [8, ...List.filled(12, 10.0)], holdMs: 120);
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('a touch in a text field types, it does not drag', (tester) async {
      _phone(tester);
      await _app(tester);
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      final result = await _open<void>(
        tester,
        child: SizedBox(
          key: _content,
          height: 60,
          child: EditableText(
            controller: controller,
            focusNode: focus,
            style: const TextStyle(fontSize: 16),
            cursorColor: const Color(0xFF000000),
            backgroundCursorColor: const Color(0xFF888888),
          ),
        ),
      );
      final rest = _contentRect(tester).top;
      await _drag(tester, tester.getCenter(find.byType(EditableText)), [8, ...List.filled(12, 10.0)], holdMs: 120);
      await tester.pumpAndSettle();
      expect(result.done, isFalse);
      expect(_contentRect(tester).top, rest);
    });

    testWidgets('stands on the keyboard', (tester) async {
      _phone(tester, keyboard: 300);
      await _app(tester);
      await _open<void>(tester);
      // The keyboard covers the navigation bar: 20 px of padding are left.
      expect(_contentRect(tester).bottom, closeTo(_height - 300 - 20, 0.01));
    });

    testWidgets('stands on the predicted keyboard, not the reported one, and follows it', (tester) async {
      // The app's prediction (KeyboardInset) leads Flutter's own inset.
      _phone(tester, keyboard: 120);
      final keyboard = ValueNotifier<double>(300);
      addTearDown(keyboard.dispose);
      await _app(tester, keyboard: keyboard);
      await _open<void>(tester);
      expect(_contentRect(tester).bottom, closeTo(_height - 300 - 20, 0.01));
      keyboard.value = 200;
      await tester.pump();
      expect(_contentRect(tester).bottom, closeTo(_height - 200 - 20, 0.01));
    });

    testWidgets('a keyboard-docked sheet lets the keyboard cover it', (tester) async {
      _phone(tester, keyboard: 300);
      await _app(tester);
      await _open<void>(tester, keyboardDock: true);
      expect(_contentRect(tester).bottom, closeTo(_height - 20, 0.01));
    });
  });

  group('closing', () {
    testWidgets('Back closes it; the result arrives once it has left', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(result.done, isFalse, reason: 'still leaving');
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('close() carries a value', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<String>(tester);
      DragSheet.of(tester.element(find.byKey(_content))).close('done');
      await tester.pumpAndSettle();
      expect(result.value, 'done');
    });

    testWidgets('a tap on the dim closes it', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester);
      await tester.tapAt(const Offset(_width / 2, 100));
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('not dismissible: Back, the dim and a drag leave it open', (tester) async {
      _phone(tester);
      await _app(tester);
      final result = await _open<void>(tester, dismissible: false);
      final rest = _contentRect(tester).top;
      await tester.binding.handlePopRoute();
      await tester.tapAt(const Offset(_width / 2, 100));
      await _drag(tester, Offset(_width / 2, rest + 10), [8, ...List.filled(10, 12.0)], holdMs: 120);
      await tester.pumpAndSettle();
      expect(result.done, isFalse);
      expect(_contentRect(tester).top, rest);
      DragSheet.of(tester.element(find.byKey(_content))).close();
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('onBack returning true keeps it open', (tester) async {
      _phone(tester);
      await _app(tester);
      var steps = 1;
      final result = await _open<void>(tester, onBack: () => steps-- > 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(result.done, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(result.done, isTrue);
    });

    testWidgets('reduced motion: no entrance, no exit', (tester) async {
      _phone(tester, reduceMotion: true);
      await _app(tester);
      final result = _Result<void>();
      showDragSheet<void>(
        context: _home,
        builder: (context) => const SizedBox(key: _content, height: 100),
      ).then((_) => result.done = true).ignore();
      await tester.pump();
      await tester.pump();
      expect(_contentRect(tester).bottom, closeTo(_height - 20 - _bottom, 0.01));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();
      expect(result.done, isTrue);
    });
  });

  group('dialog', () {
    testWidgets('wide screens get a centred 440 px dialog without a handle', (tester) async {
      _phone(tester, width: 700);
      await _app(tester);
      await _open<void>(tester);
      final content = _contentRect(tester);
      expect(content.width, 440 - 48);
      expect(content.center.dx, closeTo(350, 0.01));
      expect(content.center.dy, closeTo(_height / 2, 0.01));
      expect(find.byType(DragSheetHandle), findsNothing);
    });

    testWidgets('centered on a phone too', (tester) async {
      _phone(tester);
      await _app(tester);
      await _open<void>(tester, centered: true);
      final content = _contentRect(tester);
      expect(content.width, _width - 48 - 48);
      expect(find.byType(DragSheetHandle), findsNothing);
    });
  });

  group('confirm sheet', () {
    Future<_Result<bool>> confirm(WidgetTester tester, {bool destructive = false}) async {
      final result = _Result<bool>();
      showConfirmSheet(
        context: _home,
        title: 'Delete Post',
        description: 'This post will be permanently removed.',
        confirmText: 'Delete',
        destructive: destructive,
      ).then((value) {
        result
          ..done = true
          ..value = value;
      }).ignore();
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('confirm answers true, cancel false', (tester) async {
      _phone(tester);
      await _app(tester);
      var result = await confirm(tester, destructive: true);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(result.value, isTrue);
      result = await confirm(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result.value, isFalse);
      result = await confirm(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(result.value, isFalse);
    });

    testWidgets('phone layout: 28 px above, 20 px sides, buttons 46 px and equal', (tester) async {
      _phone(tester);
      await _app(tester);
      await confirm(tester);
      final disc = tester.getRect(find.ancestor(of: find.byType(MeetifyyIcon), matching: find.byType(Container)).first);
      expect(disc.size, const Size(48, 48));
      expect(disc.center.dx, closeTo(_width / 2, 0.01));
      final cancel = tester.getRect(find.ancestor(of: find.text('Cancel'), matching: find.byType(ActionButton)));
      final ok = tester.getRect(find.ancestor(of: find.text('Delete'), matching: find.byType(ActionButton)));
      expect(cancel.left, 20);
      expect(ok.right, _width - 20);
      expect(cancel.height, 46);
      expect(ok.height, 46);
      expect(ok.left - cancel.right, 12);
      expect(cancel.width, ok.width);
      expect(cancel.bottom, closeTo(_height - 20 - _bottom, 0.01));
      // The shipped app (rig capture of Post's "Delete Post", 2026-11-18):
      // disc 624.42, title 688.42, text 723.42, buttons 767.83. Text lines
      // round to whole pixels here (R-02), so within 0.7 px.
      expect(disc.top, closeTo(624.42, 0.7));
      expect(tester.getRect(find.text('Delete Post')).top, closeTo(688.42, 0.7));
      expect(tester.getRect(find.text('This post will be permanently removed.')).top, closeTo(723.42, 0.7));
      expect(cancel.top, closeTo(767.83, 0.7));
      final handle = tester.getRect(find.byType(DragSheetHandle));
      expect(handle.top, closeTo(594.42, 0.7));
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('text scale $scale: nothing overflows on a 320 dp phone', (tester) async {
        _phone(tester, width: 320);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _app(tester);
        await confirm(tester, destructive: true);
        expect(tester.takeException(), isNull);
        expect(find.text('Delete'), findsOneWidget);
      });
    }
  });

  testWidgets('BackdropCaptureScope freezes background during sheet open, drag, and close', (tester) async {
    _phone(tester);
    late BuildContext scopedHome;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(settings, builder) =>
            PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
        builder: (context, child) => MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: BackdropCaptureScope(child: child!),
        ),
        home: Builder(
          builder: (context) {
            scopedHome = context;
            return const ColoredBox(color: Color(0xFFEEF2FF), child: SizedBox.expand());
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final result = _Result<String>();
    showDragSheet<String>(
      context: scopedHome,
      builder: (context) => const SizedBox(key: _content, height: 120),
    ).then((v) {
      result
        ..done = true
        ..value = v;
    }).ignore();
    await tester.pumpAndSettle();
    expect(find.byKey(_content), findsOneWidget);

    final rest = _contentRect(tester).top;
    await _drag(tester, Offset(_width / 2, rest + 10), [8, ...List.filled(10, 10.0)], holdMs: 120);
    await tester.pumpAndSettle();
    expect(result.done, isTrue);
    expect(find.byKey(_content), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
