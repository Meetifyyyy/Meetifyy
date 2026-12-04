import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../support/fonts.dart';

const _width = 393.0;
const _height = 876.0;

void _phone(WidgetTester tester) {
  usePhone(tester, width: _width, height: _height);
}

/// The post's menu button where the shipped app has it (rig capture,
/// 2026-11-18): 32.97 px at (335.52, 260.5).
const _trigger = Rect.fromLTWH(335.52, 260.5, 32.97, 32.97);

class _Harness extends StatefulWidget {
  const _Harness({required this.onSave, required this.onDelete, required this.onUnderneath});

  final VoidCallback onSave;
  final VoidCallback onDelete;
  final VoidCallback onUnderneath;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          left: 20,
          top: 600,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onUnderneath,
            child: const SizedBox(key: Key('underneath'), width: 100, height: 60),
          ),
        ),
        Positioned.fromRect(
          rect: _trigger,
          child: PopoverMenuAnchor(
            size: PopoverMenuSize.sm,
            semanticLabel: 'Post options',
            menuChildren: [
              PopoverMenuItem(label: 'Save', icon: MeetifyyIcons.bookmark, onSelected: widget.onSave),
              PopoverMenuItem(
                label: 'Delete post',
                icon: MeetifyyIcons.trash2,
                danger: true,
                onSelected: widget.onDelete,
              ),
              PopoverMenuItem(label: 'Report', icon: MeetifyyIcons.flag, enabled: false, onSelected: () {}),
            ],
            builder: (context, menu) => GestureDetector(
              key: const Key('trigger'),
              behavior: HitTestBehavior.opaque,
              onTap: menu.toggle,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> _app(WidgetTester tester, Widget home, {Brightness brightness = Brightness.light}) async {
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      pageRouteBuilder: <T>(settings, builder) =>
          PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
      builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.of(brightness), child: child!),
      home: home,
    ),
  );
}

Rect _menuRect(WidgetTester tester) => tester.getRect(
  find.ancestor(of: find.byType(SingleChildScrollView), matching: find.byType(CustomPaint)).first,
);

void main() {
  setUpAll(loadInter);

  group('a card about its trigger', () {
    const card = Size(240, 60);
    const screen = Size(_width, _height);
    ({Offset position, Offset origin}) place(Offset badge) => placePopoverCard(
          anchor: Rect.fromCenter(center: badge, width: 18, height: 18),
          card: card,
          viewport: screen,
          safeTop: 30,
        );

    test('sits centred above it and grows out of it', () {
      final p = place(const Offset(200, 400));
      expect(p.position, const Offset(200 - 120, 391 - 6 - 60));
      expect(p.origin, const Offset(120, 60));
    });

    test('goes below where the status bar would cover it', () {
      final p = place(const Offset(200, 80));
      expect(p.position.dy, 89 + 6);
      expect(p.origin.dy, 0);
    });

    test('stays on the screen at either side, still pointing at the badge', () {
      final left = place(const Offset(20, 400));
      expect(left.position.dx, 8);
      expect(left.position.dx + left.origin.dx, 20);
      final right = place(const Offset(_width - 20, 400));
      expect(right.position.dx + card.width, closeTo(_width - 8, 0.01));
      expect(right.position.dx + right.origin.dx, closeTo(_width - 20, 0.01));
    });
  });

  group('placement (useMenuPosition)', () {
    test("the shipped app's post menu: left of the trigger's right edge, 6 px below, from its top-right", () {
      final placed = placePopoverMenu(
        point: Offset(_trigger.right - 6, _trigger.bottom),
        flipY: _trigger.top,
        menu: const Size(140, 94),
        viewport: const Size(_width, _height),
      );
      expect(placed.position.dx, closeTo(216.48, 0.02));
      expect(placed.position.dy, closeTo(299.47, 0.01));
      expect(placed.origin, const Offset(140, 0));
    });

    test('flips above a trigger near the bottom and grows from its bottom', () {
      final placed = placePopoverMenu(
        point: const Offset(362, 820),
        flipY: 790,
        menu: const Size(140, 94),
        viewport: const Size(_width, _height),
      );
      expect(placed.position.dy, 790 - 94 - 6);
      expect(placed.origin.dy, 94);
    });

    test('stays 8 px inside the screen', () {
      final placed = placePopoverMenu(
        point: const Offset(2, 100),
        menu: const Size(200, 94),
        viewport: const Size(_width, _height),
      );
      expect(placed.position.dx, 8);
    });
  });

  group('menu', () {
    testWidgets('opens under the trigger with the shipped geometry', (tester) async {
      _phone(tester);
      await _app(tester, _Harness(onSave: () {}, onDelete: () {}, onUnderneath: () {}));
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();
      final menu = _menuRect(tester);
      expect(menu.left, closeTo(216.48, 0.02));
      expect(menu.top, closeTo(299.47, 0.01));
      // Three rows of 42 + 4 padding + 1 border each side: as the capture's
      // two-row menu (94) plus a row.
      expect(menu.height, closeTo(94 + 42, 0.01));
      expect(menu.width, 140);
      final save = tester.getRect(find.text('Save'));
      expect(save.left, closeTo(258.67, 0.5));
      final icon = tester.getRect(find.byType(MeetifyyIcon).first);
      expect(icon.left, closeTo(231.88, 0.02));
      expect(icon.top, closeTo(316.47, 0.02));
    });

    testWidgets('choosing an item closes the menu and runs it; a disabled one does nothing', (tester) async {
      _phone(tester);
      var deleted = 0;
      await _app(tester, _Harness(onSave: () {}, onDelete: () => deleted++, onUnderneath: () {}));
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Report'), findsOneWidget);
      await tester.tap(find.text('Delete post'));
      expect(deleted, 1);
      await tester.pumpAndSettle();
      expect(find.text('Delete post'), findsNothing);
    });

    testWidgets('a press elsewhere closes it and still reaches what it landed on', (tester) async {
      _phone(tester);
      var underneath = 0;
      await _app(tester, _Harness(onSave: () {}, onDelete: () {}, onUnderneath: () => underneath++));
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('underneath')));
      await tester.pumpAndSettle();
      expect(underneath, 1);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('the trigger closes what it opened; Back closes it too', (tester) async {
      _phone(tester);
      await _app(tester, _Harness(onSave: () {}, onDelete: () {}, onUnderneath: () {}));
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('springs out of the trigger: small at first, a hair over size, then exact', (tester) async {
      _phone(tester);
      await _app(tester, _Harness(onSave: () {}, onDelete: () {}, onUnderneath: () {}));
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // Early: narrower and much shorter than its size, growing from the
      // trigger's corner (its top-right stays put).
      var menu = _menuRect(tester);
      expect(menu.width, lessThan(140));
      expect(menu.height / 136, lessThan(menu.width / 140));
      expect(menu.right, closeTo(216.48 + 140, 0.02));
      expect(menu.top, closeTo(299.47, 0.02));
      // Past the middle the spring is a hair over size.
      await tester.pump(const Duration(milliseconds: 230));
      menu = _menuRect(tester);
      expect(menu.width, greaterThan(140));
      await tester.pumpAndSettle();
      expect(_menuRect(tester).width, 140);
    });

    testWidgets('closing mid-open shrinks smoothly from the in-flight pose without snapping', (tester) async {
      _phone(tester);
      await _app(tester, _Harness(onSave: () {}, onDelete: () {}, onUnderneath: () {}));
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      final inFlight = _menuRect(tester);
      expect(inFlight.height, lessThan(136));

      // Dismiss mid-open by tapping outside: menu must not jump up to full height.
      await tester.tap(find.byKey(const Key('underneath')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final closing = _menuRect(tester);
      expect(closing.height, lessThanOrEqualTo(inFlight.height + 0.5));

      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
      expect(PopoverMenuRoute.hasActiveMenu, isFalse);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('text scale $scale: rows grow, labels never overflow', (tester) async {
        _phone(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _app(tester, _Harness(onSave: () {}, onDelete: () {}, onUnderneath: () {}), brightness: Brightness.dark);
        await tester.tap(find.byKey(const Key('trigger')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final menu = _menuRect(tester);
        expect(menu.left, greaterThanOrEqualTo(8));
        expect(menu.right, lessThanOrEqualTo(_width - 8));
      });
    }
  });

  testWidgets('a trigger that opens a menu on every tap toggles it, never stacks one on another', (tester) async {
    _phone(tester);
    await _app(
      tester,
      Builder(
        builder: (context) => Stack(
          children: [
            Positioned.fromRect(
              rect: _trigger,
              child: Builder(
                builder: (trigger) => GestureDetector(
                  key: const Key('badge'),
                  behavior: HitTestBehavior.opaque,
                  // As the campus representative badge does: open, every tap.
                  onTap: () {
                    final box = trigger.findRenderObject()! as RenderBox;
                    showPopoverMenu(
                      context: trigger,
                      anchor: box.localToGlobal(Offset.zero) & box.size,
                      children: const [Text('Representative')],
                    ).ignore();
                  },
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('badge')));
    await tester.pumpAndSettle();
    expect(find.text('Representative'), findsOneWidget);
    await tester.tap(find.byKey(const Key('badge')));
    await tester.pumpAndSettle();
    expect(find.text('Representative'), findsNothing, reason: 'the second tap closes it');
    await tester.tap(find.byKey(const Key('badge')));
    await tester.pumpAndSettle();
    expect(find.text('Representative'), findsOneWidget, reason: 'one menu, not a stack');
  });
}
