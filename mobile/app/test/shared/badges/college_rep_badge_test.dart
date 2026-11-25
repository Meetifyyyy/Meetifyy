import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/badges/college_rep_badge.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Future<void> _pump(WidgetTester tester, Widget badge, {MeetifyyThemeData? theme}) async {
  usePhone(tester);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(settings: settings, pageBuilder: (c, _, _) => builder(c)),
      builder: (context, child) => MeetifyyTheme(data: theme ?? MeetifyyThemeData.light, child: child!),
      home: Align(alignment: Alignment.topLeft, child: Padding(padding: const EdgeInsets.all(40), child: badge)),
    ),
  );
  await tester.pump();
}

void main() {
  test('is the website\'s picture, byte for byte (frontend/public/icons/representative_badge.webp)', () {
    final web = File('../../frontend/public/icons/representative_badge.webp');
    final app = File('assets/images/badges/representative_badge.webp');
    expect(app.readAsBytesSync(), web.readAsBytesSync());
  });

  test('sizes are the module CSS sm / md / lg at the 0.97 zoom', () {
    expect(CollegeRepresentativeBadge.sm, closeTo(13.58, 0.001));
    expect(CollegeRepresentativeBadge.md, closeTo(17.46, 0.001));
    expect(CollegeRepresentativeBadge.lg, closeTo(23.28, 0.001));
  });

  for (final theme in [MeetifyyThemeData.light, MeetifyyThemeData.dark]) {
    testWidgets('a round picture of the asked size, 2.5 px in from the name and 1 px up (${theme.colors.isDark ? 'dark' : 'light'})', (tester) async {
      await _pump(tester, const CollegeRepresentativeBadge(), theme: theme);
      final image = find.byType(Image);
      expect(image, findsOneWidget);
      expect((tester.widget<Image>(image).image as ResizeImage).imageProvider, isA<AssetImage>());
      expect(find.byType(ClipOval), findsOneWidget, reason: 'border-radius: 50%');
      final rect = tester.getRect(image);
      expect(rect.size, const Size.square(CollegeRepresentativeBadge.md));
      expect(rect.left, closeTo(40 + CollegeRepresentativeBadge.inlineMargin, 0.01));
      expect(rect.top, closeTo(40 - CollegeRepresentativeBadge.inlineLift, 0.01));
    });
  }

  testWidgets('over an avatar (inline: false) it has neither margin nor nudge', (tester) async {
    await _pump(tester, const CollegeRepresentativeBadge(size: CollegeRepresentativeBadge.lg, inline: false));
    final rect = tester.getRect(find.byType(Image));
    expect(rect.topLeft, const Offset(40, 40));
    expect(rect.size, const Size.square(CollegeRepresentativeBadge.lg));
  });

  testWidgets('lift: false keeps the margin but not the nudge', (tester) async {
    await _pump(tester, const CollegeRepresentativeBadge(lift: false));
    final rect = tester.getRect(find.byType(Image));
    expect(rect.top, 40);
    expect(rect.left, closeTo(40 + CollegeRepresentativeBadge.inlineMargin, 0.01));
  });

  testWidgets('tap opens the popover: 32 px picture, title and the primary-coloured subtitle', (tester) async {
    await _pump(tester, const CollegeRepresentativeBadge(collegeName: 'IIT Delhi'));
    await tester.tap(find.byType(CollegeRepresentativeBadge));
    await tester.pumpAndSettle();
    expect(find.text('IIT Delhi Representative'), findsOneWidget);
    final sub = tester.widget<Text>(find.text('Verified campus representative'));
    expect(sub.style?.fontSize, 11);
    expect(sub.style?.color, MeetifyyThemeData.light.colors.primary);
    final big = tester.widgetList<Image>(find.byType(Image)).map((i) => i.width);
    expect(big, contains(32.0));
  });
}
