import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy_test_support/phone.dart';

/// The accessibility pass (P12): every signed-in screen as TalkBack meets
/// it. Every tappable thing must have a label TalkBack can read
/// (labeledTapTargetGuideline); a whole-page tap catcher (tap outside to close
/// the keyboard) is excluded from semantics, not labelled.
///
/// Android's 48×48 dp tap-target guideline is not asserted: the app draws
/// the website's sizes (38 px header buttons, 36 px back buttons), and
/// enlarging them is the owner's design decision (P12 report, 2026-11-26).
///
/// The app runs with no server here, so screens show their loading, empty
/// or error states; their chrome (headers, tabs, nav, actions) is what is
/// checked. Content rows are checked in each feature's own tests.
void main() {
  const screens = [
    Routes.home,
    Routes.campus,
    Routes.messages,
    Routes.crew,
    Routes.profile,
    Routes.search,
    Routes.saved,
    Routes.communities,
    Routes.communitySearch,
    Routes.notifications,
    Routes.campusDirectory,
    Routes.campusCommunities,
    Routes.campusEvents,
    Routes.confessions,
    Routes.crewCreate,
    Routes.settings,
  ];

  for (final path in screens) {
    testWidgets('$path: every tappable thing is labelled for TalkBack', (tester) async {
      usePhone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final semantics = tester.ensureSemantics();
      final container = ProviderContainer(
        overrides: [
          sessionStatusProvider.overrideWithValue(SessionStatus.signedIn),
          appConfigProvider.overrideWithValue(
            AppConfig.parse(const {
              'MEETIFYY_ENV': 'development',
              'MEETIFYY_API_URL': 'https://api.example.test',
              'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
              'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
              'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
            }),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));
      await tester.pumpAndSettle();
      container.read(appRouterProvider).go(path);
      await tester.pumpAndSettle();

      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  }
}
