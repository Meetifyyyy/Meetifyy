import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/auth/widgets/auth_back_button.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';
import 'support/auth_harness.dart';

void main() {
  setUpAll(loadInter);

  Future<({GoRouter router, FakeServer server})> pumpAuthRouter(
    WidgetTester tester, {
    String initial = Routes.login,
    bool disableAnimations = false,
  }) async {
    usePhone(tester, top: I2208.statusBar, bottom: I2208.navigationBar);
    if (disableAnimations) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }

    final store = MemoryStore();
    final server = FakeServer()
      ..handler = (o) {
        if (o.uri.path == '/api/auth/check-email') {
          return jsonReply(200, {'available': true});
        }
        return jsonReply(200, {});
      };

    late ProviderContainer container;
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig.parse(const {
            'MEETIFYY_ENV': 'development',
            'MEETIFYY_API_URL': 'https://api.example.test',
            'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
            'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
            'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
          }),
        ),
        sessionStoreProvider.overrideWithValue(store),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () => container.read(sessionControllerProvider.notifier).sessionRefused(),
              adapter: server,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: initial,
      routes: [
        GoRoute(path: Routes.opening, pageBuilder: (context, state) => MeetifyyPage.of(state, const AppOpenScreen())),
        GoRoute(path: Routes.login, pageBuilder: (context, state) => MeetifyyPage.of(state, const LoginScreen())),
        GoRoute(path: Routes.signup, pageBuilder: (context, state) => MeetifyyPage.of(state, const SignupScreen())),
        GoRoute(
          path: Routes.forgotPassword,
          pageBuilder: (context, state) => MeetifyyPage.of(state, const ForgotPasswordScreen()),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: WidgetsApp.router(
          routerConfig: router,
          color: const Color(0xFF5C47FA),
          localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
          builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return (router: router, server: server);
  }

  testWidgets('LoginScreen pushes ForgotPassword & Signup with PageEffect.slide, no double fade on pop',
      (tester) async {
    await pumpAuthRouter(tester);

    // Login -> ForgotPassword uses PageEffect.slide and omits BackdropFilter on solid ForgotPassword back button.
    await tester.tap(find.text('Forgot password?'));
    await tester.pump();
    expect(tester.widget<AuthBackButton>(find.byType(AuthBackButton).first).frosted, isTrue);
    await tester.pump(const Duration(milliseconds: 190));
    expect(find.text('Reset your password'), findsOneWidget);
    await tester.pumpAndSettle();

    expect(find.byType(BackdropFilter), findsNothing);

    // Pop back to Login: LoginScreen does not flash to opacity 0 on dismissal.
    await tester.tap(find.bySemanticsLabel('Go back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Welcome back'), findsOneWidget);
    final loginOpacity = tester.widget<Opacity>(
      find.ancestor(of: find.text('Welcome back'), matching: find.byType(Opacity)).first,
    );
    expect(loginOpacity.opacity, 1.0);

    // Login -> Create account slides in Signup; tapping "Log in" pops back cleanly without pushing a duplicate.
    await tester.tap(find.text('Create account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 190));
    expect(find.text("Let's get you started"), findsOneWidget);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Log in').last);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(tester.widgetList(find.byType(LoginScreen)), hasLength(1));
  });

  testWidgets('SignupScreen Step 1 -> Step 2 moves outgoing left while incoming slides from right', (tester) async {
    await pumpAuthRouter(tester, initial: Routes.signup);

    await tester.enterText(authField('Your name'), 'Sam Lee');
    await tester.enterText(authField('Email'), 'sam@example.edu');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final outgoingX = tester.getTopLeft(find.text("Let's get you started")).dx;
    final incomingX = tester.getTopLeft(find.text('Nice to meet you, Sam')).dx;
    expect(outgoingX, lessThan(16.0));
    expect(incomingX, greaterThan(16.0));

    await tester.pumpAndSettle();
    expect(find.text("Let's get you started"), findsNothing);
    expect(tester.getTopLeft(find.text('Nice to meet you, Sam')).dx, closeTo(16.0, 0.01));
  });

  testWidgets('MeetifyyPage completes slide immediately when disableAnimations is true', (tester) async {
    final res = await pumpAuthRouter(tester, initial: Routes.opening, disableAnimations: true);
    unawaited(res.router.push<void>(Routes.login, extra: const PageOpen(effect: PageEffect.slide)));
    await tester.pump();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Welcome back')).dx, closeTo(16.0, 0.01));
  });

  testWidgets('AppOpenScreen -> LoginScreen slide push and pop never unmount or recreate AppOpenScreen',
      (tester) async {
    await pumpAuthRouter(tester, initial: Routes.opening);
    await tester.pump(const Duration(milliseconds: 300));
    final openElementBefore = tester.element(find.byType(AppOpenScreen));

    await tester.tap(find.text('Get started'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.element(find.byType(AppOpenScreen)), same(openElementBefore));
    final loginElementFirst = tester.element(find.byType(LoginScreen));
    expect(find.byType(BackdropFilter), findsNothing);

    // Mid-flight (190 ms): mascot starts open-eyed while accompanying user onto LoginScreen!
    await tester.pump(const Duration(milliseconds: 174));
    expect(tester.element(find.byType(AppOpenScreen)), same(openElementBefore));
    expect(tester.element(find.byType(LoginScreen)), same(loginElementFirst));

    // Settled (420 ms): mascot greets you, eyes open (it looks away only for
    // the password).
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.element(find.byType(LoginScreen)), same(loginElementFirst));
    expect(find.text(LoginScreen.mascotHello), findsOneWidget);
    final loginMascot = tester.widget<MeetifyyMascot>(
      find.descendant(of: find.byType(LoginScreen), matching: find.byType(MeetifyyMascot)),
    );
    expect(loginMascot.eyesClosed, isFalse);

    // Pop back to AppOpenScreen: AppOpenScreen element is still the exact same instance.
    await tester.tap(find.bySemanticsLabel('Go back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    expect(tester.element(find.byType(AppOpenScreen)), same(openElementBefore));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.element(find.byType(AppOpenScreen)), same(openElementBefore));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}