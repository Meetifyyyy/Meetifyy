import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/errors/load_failed_state.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Future<void> _show(WidgetTester tester, Object? error, {VoidCallback? onRetry}) async {
  usePhone(tester, top: 0, bottom: 0);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => MeetifyyTheme(
        data: MeetifyyThemeData.light,
        child: loadFailedState(error, offlineMessage: 'Activities will load when you are back online.', onRetry: onRetry ?? () {}),
      ),
    ),
  );
}

void main() {
  testWidgets('a failed connection is the offline state, not an error', (tester) async {
    for (final error in <Object>[const NetworkFailure('no route'), const TimeoutFailure()]) {
      await _show(tester, error);
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Activities will load when you are back online.'), findsOneWidget);
      expect(find.text('Something went wrong'), findsNothing);
    }
  });

  testWidgets('a server or decoding failure is still Something went wrong, with Try Again', (tester) async {
    var retried = 0;
    for (final error in <Object>[const HttpFailure(status: 500, message: 'x'), const DecodeFailure('shape')]) {
      await _show(tester, error, onRetry: () => retried++);
      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.text("You're offline"), findsNothing);
    }
    await tester.tap(find.text('Try Again'));
    expect(retried, 1);
  });
}
