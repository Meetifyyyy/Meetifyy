import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/share/share_picker.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The share sheet's geometry and colours, from `ShareSheet.module.css` and
/// `ShareTargets.module.css` (CSS px = logical px). Each value below names the
/// rule it was taken from.

Widget _app(Brightness brightness, Widget child, {double side = 12}) {
  final theme = MeetifyyThemeData.of(brightness);
  return ProviderScope(
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: MeetifyyTheme(
        data: theme,
        child: Builder(
          builder: (context) => MediaQuery.fromView(
            view: View.of(context),
            child: ColoredBox(
              color: theme.colors.bgWhite,
              child: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

List<SharePickerPerson> _people(int n, {Set<String> groups = const {}}) => [
  for (var i = 0; i < n; i++)
    SharePickerPerson(
      key: 'p$i',
      label: 'Person $i',
      group: groups.contains('p$i'),
    ),
];

BoxDecoration _decorationOf(WidgetTester tester, Finder finder) =>
    tester.widget<DecoratedBox>(finder.first).decoration as BoxDecoration;

void main() {
  for (final brightness in Brightness.values) {
    final colors = MeetifyyThemeData.of(brightness).colors;
    final mode = brightness.name;

    group('picker ($mode)', () {
      testWidgets(
        'grid: four columns, 8 px between them, 18 px between rows, 60 px avatars',
        (tester) async {
          usePhone(tester);
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                height: 600,
                width: 369,
                child: SharePickerGrid(
                  people: _people(5),
                  selected: const {},
                  onToggle: (_) {},
                ),
              ),
            ),
          );
          await tester.pump();
          final avatars = find.byType(MeetifyyAvatar);
          expect(tester.getSize(avatars.first), const Size(60, 60));
          // Column width (369 - 3 * 8) / 4 = 86.25; avatars are centred in it.
          final a0 = tester.getCenter(avatars.at(0));
          final a1 = tester.getCenter(avatars.at(1));
          final a4 = tester.getCenter(avatars.at(4));
          expect(a1.dx - a0.dx, closeTo(86.25 + 8, 0.01));
          // Row height: avatar 60 + 7 + name line 12.48 * 1.25, then the 18 gap.
          expect(a4.dy - a0.dy, closeTo(60 + 7 + 12.48 * 1.25 + 18, 0.5));
          expect(a4.dx, a0.dx);
          // 4 px above the first row.
          expect(tester.getTopLeft(avatars.first).dy, 5);
          final name = tester.widget<Text>(find.text('Person 0'));
          expect(name.style!.fontSize, 12.48);
          expect(name.style!.color, colors.textMain);
          expect(name.maxLines, 1);
        },
      );

      testWidgets(
        'a picked person has the 2.5 px gap / 2 px ring (ring 4.5 under gap 2.5) and a 22 px check badge; a group ring follows its square',
        (tester) async {
          usePhone(tester);
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                height: 400,
                width: 369,
                child: SharePickerGrid(
                  people: _people(2, groups: {'p1'}),
                  selected: const {'p0', 'p1'},
                  onToggle: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final rings = find.descendant(
            of: find.byType(AnimatedContainer),
            matching: find.byType(DecoratedBox),
          );
          final round = _decorationOf(tester, rings.at(0));
          expect(round.shape, BoxShape.circle);
          expect(round.boxShadow!.map((s) => s.spreadRadius), [4.5, 2.5]);
          // Ring first, gap painted over it (Flutter paints in list order).
          expect(round.boxShadow!.map((s) => s.color), [
            colors.primaryInk,
            colors.bgWhite,
          ]);
          final group = _decorationOf(tester, rings.at(1));
          expect(group.borderRadius, BorderRadius.circular(60 * 0.24));
          final badges = find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 22 && w.height == 22,
          );
          expect(badges, findsNWidgets(2));
          final badge = tester.widget<DecoratedBox>(
            find
                .ancestor(of: badges.first, matching: find.byType(DecoratedBox))
                .first,
          );
          final badgeDecoration = badge.decoration as BoxDecoration;
          expect(badgeDecoration.color, colors.primary);
          expect((badgeDecoration.border! as Border).top.color, colors.bgWhite);
          expect((badgeDecoration.border! as Border).top.width, 2);
          final check = tester.widget<MeetifyyIcon>(
            find.byType(MeetifyyIcon).first,
          );
          expect(check.size, 13);
          expect(check.strokeWidth, 3);
          // A picked name is bolder.
          expect(
            tester.widget<Text>(find.text('Person 0')).style!.fontWeight,
            FontWeight.w600,
          );
        },
      );

      testWidgets(
        'someone who cannot be picked is dimmed to 45 %, shows its state line and ignores taps',
        (tester) async {
          usePhone(tester);
          final tapped = <String>[];
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                height: 400,
                width: 369,
                child: SharePickerGrid(
                  people: const [
                    SharePickerPerson(
                      key: 'a',
                      label: 'Aarav',
                      disabled: true,
                      stateLabel: 'Joined',
                    ),
                    SharePickerPerson(
                      key: 'b',
                      label: 'Bina',
                      stateLabel: 'Not sent',
                      stateFailed: true,
                    ),
                  ],
                  selected: const {},
                  onToggle: (p) => tapped.add(p.key),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.widget<Text>(find.text('Aarav')).style!.color,
            colors.textMuted,
          );
          final joined = tester.widget<Text>(find.text('Joined'));
          expect(joined.style!.fontSize, 11.2);
          expect(joined.style!.color, colors.textMuted);
          expect(
            tester.widget<Text>(find.text('Not sent')).style!.color,
            colors.danger,
          );
          final dimmed = tester.widget<Opacity>(
            find
                .ancestor(
                  of: find.byType(MeetifyyAvatar).first,
                  matching: find.byType(Opacity),
                )
                .first,
          );
          expect(dimmed.opacity, 0.45);
          await tester.tap(find.text('Aarav'));
          await tester.tap(find.text('Bina'));
          expect(tapped, ['b']);
        },
      );

      testWidgets(
        'busy grid ignores taps; an empty grid shows its sentence at 14.4 px muted',
        (tester) async {
          usePhone(tester);
          final tapped = <String>[];
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                height: 300,
                width: 369,
                child: SharePickerGrid(
                  people: _people(1),
                  selected: const {},
                  busy: true,
                  onToggle: (p) => tapped.add(p.key),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Person 0'));
          expect(tapped, isEmpty);

          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                height: 300,
                width: 369,
                child: SharePickerGrid(
                  people: const [],
                  selected: const {},
                  onToggle: (_) {},
                  message: const SharePickerMessage('No chats yet.'),
                ),
              ),
            ),
          );
          final text = tester.widget<Text>(find.text('No chats yet.'));
          expect(text.textSpan!.style!.fontSize, 14.4);
          expect(text.textSpan!.style!.color, colors.textMuted);
          // 4 px grid padding, then 24 px above the sentence.
          expect(tester.getTopLeft(find.byType(SharePickerMessage)).dy, 5);
          expect(
            tester.getSize(find.byType(SharePickerMessage)).height,
            closeTo(24 + 14.4 * 1.21 + 24, 2),
          );
        },
      );

      testWidgets(
        'search: 42 px pill in bg-soft with an 18 px magnifier; focus draws the 2 px ring at 35 %',
        (tester) async {
          usePhone(tester);
          final controller = TextEditingController();
          final focus = FocusNode();
          addTearDown(controller.dispose);
          addTearDown(focus.dispose);
          final changes = <String>[];
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                width: 369,
                child: SharePickerSearch(
                  controller: controller,
                  focusNode: focus,
                  onChanged: changes.add,
                ),
              ),
            ),
          );
          // 42 px, and 14 px under it.
          expect(
            tester.getSize(find.byType(SharePickerSearch)).height,
            42 + 14,
          );
          final pill = _decorationOf(
            tester,
            find.descendant(
              of: find.byType(SharePickerSearch),
              matching: find.byType(DecoratedBox),
            ),
          );
          expect(pill.color, colors.bgSoft);
          expect(pill.borderRadius, BorderRadius.circular(Radii.full));
          expect(pill.boxShadow, isEmpty);
          expect(
            tester.widget<MeetifyyIcon>(find.byType(MeetifyyIcon)).size,
            18,
          );
          expect(
            tester.widget<MeetifyyIcon>(find.byType(MeetifyyIcon)).color,
            colors.textMuted,
          );
          expect(find.text('Search'), findsOneWidget);
          expect(
            tester.widget<Text>(find.text('Search')).style!.fontSize,
            15.2,
          );

          await tester.tap(find.byType(SharePickerSearch));
          await tester.pump();
          final focused = _decorationOf(
            tester,
            find.descendant(
              of: find.byType(SharePickerSearch),
              matching: find.byType(DecoratedBox),
            ),
          );
          expect(focused.boxShadow!.single.spreadRadius, 2);
          expect(
            focused.boxShadow!.single.color,
            colors.primaryInk.withValues(alpha: 0.35),
          );

          await tester.enterText(find.byType(EditableText), 'ana');
          await tester.pump();
          expect(changes, ['ana']);
          expect(find.text('Search'), findsNothing);
        },
      );

      testWidgets(
        'send button: 50 px, 14 px corners, primary, 16 px semibold white; 70 % when disabled',
        (tester) async {
          usePhone(tester);
          var taps = 0;
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                width: 369,
                child: SharePickerSendButton(
                  label: 'Send to 2',
                  onTap: () => taps++,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.getSize(find.byType(SharePickerSendButton)),
            const Size(369, 50),
          );
          final box = _decorationOf(
            tester,
            find.descendant(
              of: find.byType(SharePickerSendButton),
              matching: find.byType(DecoratedBox),
            ),
          );
          expect(box.color, colors.primary);
          expect(box.borderRadius, BorderRadius.circular(14));
          final label = tester.widget<Text>(find.text('Send to 2'));
          expect(label.style!.fontSize, 16);
          expect(label.style!.fontWeight, FontWeight.w600);
          expect(label.style!.color, const Color(0xFFFFFFFF));
          await tester.tap(find.text('Send to 2'));
          expect(taps, 1);

          await tester.pumpWidget(
            _app(
              brightness,
              const SizedBox(
                width: 369,
                child: SharePickerSendButton(label: 'Sending…', onTap: null),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final dim = tester.widgetList<Opacity>(
            find.descendant(
              of: find.byType(SharePickerSendButton),
              matching: find.byType(Opacity),
            ),
          );
          expect(dim.map((o) => o.opacity), contains(0.7));
        },
      );

      testWidgets(
        'destinations: 76 px tiles, 56 px bg-soft circle with a 26 px icon, 11 px muted label; Copy shows Copied! for 2.4 s',
        (tester) async {
          usePhone(tester);
          final copied = <String>[];
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied.add((call.arguments as Map)['text'] as String);
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          await tester.pumpWidget(
            _app(
              brightness,
              SizedBox(
                width: 369,
                child: ShareDestinationsRow(
                  destinations: [
                    ShareDestination(
                      id: 'copy',
                      label: 'Copy link',
                      icon: MeetifyyIcons.link,
                      onTap: () async {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: 'https://meetifyy.app/post/1',
                          ),
                        );
                        return const ShareFeedback(label: 'Copied!', ok: true);
                      },
                    ),
                    ShareDestination(
                      id: 'x',
                      label: 'X',
                      icon: MeetifyyIcons.xPlatform,
                      onTap: () async => null,
                    ),
                  ],
                ),
              ),
            ),
          );
          final tiles = find.byType(Pressable);
          expect(tester.getSize(tiles.at(0)).width, 76);
          // 4 px between tiles, 2 px above the row.
          expect(
            tester.getTopLeft(tiles.at(1)).dx -
                tester.getTopLeft(tiles.at(0)).dx,
            76 + 4,
          );
          final circle = find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 56 && w.height == 56,
          );
          expect(circle, findsNWidgets(2));
          final disc = tester.widget<DecoratedBox>(
            find
                .ancestor(of: circle.first, matching: find.byType(DecoratedBox))
                .first,
          );
          expect((disc.decoration as BoxDecoration).color, colors.bgSoft);
          expect((disc.decoration as BoxDecoration).shape, BoxShape.circle);
          final icon = tester.widget<MeetifyyIcon>(
            find.byType(MeetifyyIcon).first,
          );
          expect(icon.size, 26);
          expect(icon.color, colors.textMain);
          final label = tester.widget<Text>(find.text('Copy link'));
          expect(label.style!.fontSize, 11);
          expect(label.style!.color, colors.textMuted);

          await tester.tap(find.text('Copy link'));
          await tester.pump();
          expect(copied, ['https://meetifyy.app/post/1']);
          expect(find.text('Copied!'), findsOneWidget);
          expect(find.text('Copy link'), findsNothing);
          expect(
            tester.widget<MeetifyyIcon>(find.byType(MeetifyyIcon).first).icon,
            MeetifyyIcons.check,
          );
          await tester.pump(const Duration(milliseconds: 2399));
          expect(find.text('Copied!'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 2));
          expect(find.text('Copy link'), findsOneWidget);
        },
      );

      testWidgets('note: 13 px muted, 1.4 high, centred', (tester) async {
        usePhone(tester);
        await tester.pumpWidget(
          _app(
            brightness,
            const SizedBox(
              width: 369,
              child: SharePickerNote(
                'Only students on your campus can open a confession.',
              ),
            ),
          ),
        );
        final text = tester.widget<Text>(find.textContaining('Only students'));
        expect(text.style!.fontSize, 13);
        expect(text.style!.height, 1.4);
        expect(text.style!.color, colors.textMuted);
        expect(text.textAlign, TextAlign.center);
      });
    });
  }

  group('frame', () {
    testWidgets(
      'a phone sheet is 78 % of the screen, less the handle, the 8 px footer and the navigation bar',
      (tester) async {
        usePhone(tester, bottom: 42.18);
        await tester.pumpWidget(
          _app(
            Brightness.light,
            const SharePickerFrame(child: SizedBox.expand()),
            side: 0,
          ),
        );
        // 0.78 * 876 - (8 + 22 + 8 handle) - 8 - 42.18
        expect(
          tester.getSize(find.byType(SharePickerFrame)).height,
          closeTo(0.78 * 876 - 38 - 8 - 42.18, 0.01),
        );
      },
    );

    testWidgets(
      'the keyboard covers the navigation bar: the sheet may use its room',
      (tester) async {
        usePhone(tester, bottom: 42.18, keyboard: 300);
        await tester.pumpWidget(
          _app(
            Brightness.light,
            const SharePickerFrame(child: SizedBox.expand()),
            side: 0,
          ),
        );
        expect(
          tester.getSize(find.byType(SharePickerFrame)).height,
          closeTo(0.78 * 876 - 38 - 8, 0.01),
        );
      },
    );

    testWidgets(
      'the search starts 10 px into the frame (48 px below the sheet top), a titled frame 50 px later',
      (tester) async {
        usePhone(tester);
        await tester.pumpWidget(
          _app(
            Brightness.light,
            const SharePickerFrame(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(key: Key('c'), height: 5, width: 5),
              ),
            ),
            side: 0,
          ),
        );
        expect(tester.getTopLeft(find.byKey(const Key('c'))).dy, 10);
        await tester.pumpWidget(
          _app(
            Brightness.light,
            const SharePickerFrame(
              title: 'Invite friends',
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(key: Key('c'), height: 5, width: 5),
              ),
            ),
            side: 0,
          ),
        );
        // 38 px title row + 12 px = 50; the sheet's 38 px above makes the website's 88.
        expect(tester.getTopLeft(find.byKey(const Key('c'))).dy, 50);
        final title = tester.widget<Text>(find.text('Invite friends'));
        expect(title.style!.fontSize, 16.32);
        expect(title.style!.fontWeight, FontWeight.w700);
      },
    );
  });
}
