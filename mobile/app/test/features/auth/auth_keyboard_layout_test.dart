import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/auth/widgets/auth_button.dart';
import 'package:meetifyy/features/auth/widgets/auth_page.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';
import 'support/auth_harness.dart';

void main() {
  setUpAll(loadInter);

  Future<ValueNotifier<double>> pumpWithKeyboard(
    WidgetTester tester, {
    required String path,
    required Widget Function() page,
  }) async {
    usePhone(tester, top: I2208.statusBar, bottom: I2208.navigationBar);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final kb = ValueNotifier<double>(0);
    addTearDown(kb.dispose);

    final store = MemoryStore();
    final server = FakeServer();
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
      initialLocation: path,
      routes: [
        GoRoute(path: path, pageBuilder: (context, state) => MeetifyyPage.of(state, page())),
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
          builder: (context, child) => MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: KeyboardInset(inset: kb, child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return kb;
  }

  testWidgets('LoginScreen keeps header pinned and dynamically adjusts body for predicted keyboard',
      (tester) async {
    final kb = await pumpWithKeyboard(tester, path: '/login', page: () => const LoginScreen());

    final backRest = tester.getRect(find.bySemanticsLabel('Go back'));
    final headingRestY = tester.getTopLeft(find.text('Welcome back')).dy;
    final buttonRestY = tester.getBottomLeft(find.byType(AuthButton)).dy;

    // Mid-rise (160 px): header completely stationary; body adjusts smoothly upwards.
    kb.value = 160;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    final headingMidY = tester.getTopLeft(find.text('Welcome back')).dy;
    expect(headingMidY, lessThan(headingRestY));
    expect(headingMidY, greaterThan(backRest.bottom));

    // Full keyboard (320 px): header still stationary; entire form + button clear keyboard above 556 px.
    kb.value = 320;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    final forgotBottomY = tester.getBottomLeft(find.text('Forgot password?')).dy;
    final headingFullY = tester.getTopLeft(find.text('Welcome back')).dy;
    expect(headingFullY, greaterThan(backRest.bottom));
    expect(forgotBottomY, lessThanOrEqualTo(I2208.height - 320));
    expect(tester.takeException(), isNull);

    // Close (0 px): exact resting layout restored.
    kb.value = 0;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getTopLeft(find.text('Welcome back')).dy, closeTo(headingRestY, 0.01));
    expect(tester.getBottomLeft(find.byType(AuthButton)).dy, closeTo(buttonRestY, 0.01));
  });

  testWidgets('SignupScreen keeps back button and progress bar pinned while adjusting for keyboard',
      (tester) async {
    final kb = await pumpWithKeyboard(tester, path: '/signup', page: () => const SignupScreen());

    final backRest = tester.getRect(find.bySemanticsLabel('Go back'));
    final barRest = tester.getRect(find.byType(AuthProgressBar));
    final headingRestY = tester.getTopLeft(find.text("Let's get you started")).dy;

    kb.value = 160;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getRect(find.byType(AuthProgressBar)), barRest);
    expect(tester.getTopLeft(find.text("Let's get you started")).dy, lessThan(headingRestY));

    kb.value = 320;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getRect(find.byType(AuthProgressBar)), barRest);
    expect(tester.getTopLeft(find.text("Let's get you started")).dy, greaterThan(barRest.bottom));
    expect(tester.getBottomLeft(find.text('Log in')).dy, lessThanOrEqualTo(I2208.height - 320));
    expect(tester.takeException(), isNull);

    kb.value = 0;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getTopLeft(find.text("Let's get you started")).dy, closeTo(headingRestY, 0.01));
  });

  testWidgets('ForgotPasswordScreen keeps back button pinned and dynamically adjusts for keyboard',
      (tester) async {
    final kb = await pumpWithKeyboard(
      tester,
      path: '/forgot-password',
      page: () => const ForgotPasswordScreen(),
    );

    final backRest = tester.getRect(find.bySemanticsLabel('Go back'));
    final headingRestY = tester.getTopLeft(find.text('Reset your password')).dy;

    kb.value = 320;
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getTopLeft(find.text('Reset your password')).dy, lessThan(headingRestY));
    expect(tester.getBottomLeft(find.text('Back to login')).dy, lessThanOrEqualTo(I2208.height - 320));
    expect(tester.takeException(), isNull);

    kb.value = 0;
    await tester.pump();
    expect(tester.getTopLeft(find.text('Reset your password')).dy, closeTo(headingRestY, 0.01));
  });

  testWidgets('tapping AuthField opens keyboard, re-tapping focused field re-shows keyboard, and background tap unfocuses',
      (tester) async {
    await pumpWithKeyboard(tester, path: '/login', page: () => const LoginScreen());

    final userBox = find.bySemanticsLabel('Username or Email');
    final userEditable = tester.state<EditableTextState>(authField('Username or Email'));

    // First tap on the input box focuses the field and requests the soft keyboard.
    await tester.tap(userBox);
    await tester.pump();
    expect(userEditable.widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    // Simulate the user hiding the soft keyboard with Android Back (field stays focused).
    tester.testTextInput.hide();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(userEditable.widget.focusNode.hasFocus, isTrue);

    // Tapping the already-focused input box again must re-issue TextInput.show to reopen the keyboard.
    await tester.tap(userBox);
    await tester.pump();
    expect(userEditable.widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    // Tapping empty background area above the form unfocuses the field and hides the keyboard.
    await tester.tapAt(const Offset(200, 120));
    await tester.pump();
    expect(userEditable.widget.focusNode.hasFocus, isFalse);
  });
}
