import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/widgets/auth_button.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The loading spinner sits at the button's centre, also when the arrow puck
/// pads the label box off centre (owner, 2026-11-26: it sat ~26 px right).
void main() {
  for (final puck in [true, false]) {
    testWidgets('spinner centred on the button (puck: $puck)', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(
        MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 340,
                child: AuthButton(
                  label: 'Log in',
                  onPressed: () {},
                  loading: true,
                  icon: MeetifyyIcons.arrowRight,
                  puckColor: puck ? const Color(0xFF2563EB) : null,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final button = tester.getRect(find.byType(AuthButton));
      final spinner = tester.getCenter(find.byWidgetPredicate((w) => w is RotationTransition));
      expect(spinner.dx, closeTo(button.center.dx, 0.5));
    });
  }
}
