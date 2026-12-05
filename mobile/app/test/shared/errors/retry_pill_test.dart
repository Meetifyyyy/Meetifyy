import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/errors/retry_pill.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Future<void> _show(WidgetTester tester, Future<void> Function() onRetry) async {
  usePhone(tester, top: 0, bottom: 0);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => MeetifyyTheme(
        data: MeetifyyThemeData.light,
        child: Center(child: RetryPill(label: 'Try again', onRetry: onRetry)),
      ),
    ),
  );
}

void main() {
  testWidgets('a retry spins in place and takes no second tap while it runs', (tester) async {
    final gate = Completer<void>();
    var calls = 0;
    await _show(tester, () {
      calls++;
      return gate.future;
    });
    final size = tester.getSize(find.byType(RetryPill));

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.tap(find.byType(RetryPill), warnIfMissed: false);
    await tester.pump();

    expect(calls, 1);
    expect(find.byType(MeetifyySpinner), findsOneWidget);
    expect(tester.getSize(find.byType(RetryPill)), size, reason: 'the pill keeps its size');

    gate.complete();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(MeetifyySpinner), findsNothing);
  });

  testWidgets('a retry that answers at once still spins for the minimum time', (tester) async {
    await _show(tester, () async {});
    await tester.tap(find.text('Try again'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(MeetifyySpinner), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(MeetifyySpinner), findsNothing);
  });
}
