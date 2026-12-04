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
    double? height,
  }) async {
    usePhone(
      tester,
      height: height ?? I2208.height,
      top: I2208.statusBar,
      bottom: I2208.navigationBar,
    );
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

  for (final height in [640.0, I2208.height]) {
    testWidgets('LoginScreen scrolls to Create account above the keyboard, and no further ($height px tall)', (tester) async {
      final kb = await pumpWithKeyboard(tester, path: '/login', page: () => const LoginScreen(), height: height);
      final rest = tester.getRect(find.text('Create account'));
      await tester.tap(find.bySemanticsLabel('Username or Email'));
      await tester.pump();
      kb.value = 320;
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      final link = tester.getRect(find.text('Create account'));
      expect(link.bottom, lessThan(height - 320));
      expect(height - 320 - link.bottom, lessThan(48), reason: 'blank space under the last button');

      kb.value = 0;
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 900));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Create account')), rest);
    });
  }

  testWidgets('LoginScreen avoids unnecessary shift when unobstructed and shifts only by obscured pixels when covered',
      (tester) async {
    final kb = await pumpWithKeyboard(tester, path: '/login', page: () => const LoginScreen());

    final backRest = tester.getRect(find.bySemanticsLabel('Go back'));
    final headingRestY = tester.getTopLeft(find.text('Welcome back')).dy;
    final buttonRestY = tester.getBottomLeft(find.byType(AuthButton)).dy;
    final mascotRestY = tester.getTopLeft(find.byType(MeetifyyMascot)).dy;

    // A keyboard that leaves the form and its Log in button clear moves nothing.
    await tester.tap(find.bySemanticsLabel('Username or Email'));
    await tester.pump();
    kb.value = 200;
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getTopLeft(find.text('Welcome back')).dy, closeTo(headingRestY, 0.5));
    expect(tester.getBottomLeft(find.byType(AuthButton)).dy, closeTo(buttonRestY, 0.5));
    expect(tester.getTopLeft(find.byType(MeetifyyMascot)).dy, closeTo(mascotRestY, 0.5));

    // A taller one moves the page by just what it covers of the button.
    kb.value = 320;
    await tester.pump();
    await tester.pump();
    expect(tester.getBottomLeft(find.byType(AuthButton)).dy, closeTo(I2208.height - 320 - 16, 0.5));

    // Extreme keyboard (460 px) WOULD cover focused Password box -> scrolls
    // ONLY by the exact obscured pixels so Password stays clear above keyboard!
    await tester.tap(find.bySemanticsLabel('Password'));
    await tester.pump();
    kb.value = 460;
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    final passBottomExtreme = tester.getBottomLeft(find.bySemanticsLabel('Password')).dy;
    final headingTallKbY = tester.getTopLeft(find.text('Welcome back')).dy;
    expect(headingTallKbY, lessThan(headingRestY));
    expect(headingTallKbY, greaterThan(backRest.bottom));
    expect(passBottomExtreme, lessThanOrEqualTo(I2208.height - 460));
    expect(tester.takeException(), isNull);

    // Close (0 px): exact resting layout restored cleanly.
    kb.value = 0;
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(tester.getTopLeft(find.text('Welcome back')).dy, closeTo(headingRestY, 0.5));
    expect(tester.getBottomLeft(find.byType(AuthButton)).dy, closeTo(buttonRestY, 0.5));
  });

  testWidgets('LoginScreen scrolls smoothly on compact phones when keyboard covers focused Password field',
      (tester) async {
    const compactHeight = 600.0;
    final kb = await pumpWithKeyboard(
      tester,
      path: '/login',
      page: () => const LoginScreen(),
      height: compactHeight,
    );

    final backRest = tester.getRect(find.bySemanticsLabel('Go back'));
    await tester.tap(find.bySemanticsLabel('Password'));
    await tester.pump();
    kb.value = 280;
    await tester.pump();
    await tester.pump();

    final passRect = tester.getRect(find.bySemanticsLabel('Password'));
    expect(tester.getRect(find.bySemanticsLabel('Go back')), backRest);
    expect(passRect.top, greaterThanOrEqualTo(backRest.bottom));
    expect(passRect.bottom, lessThanOrEqualTo(compactHeight - 280));
    expect(tester.takeException(), isNull);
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

    // Switching directly to Password transfers focus cleanly with zero keyboard drop.
    final passBox = find.bySemanticsLabel('Password');
    final passEditable = tester.state<EditableTextState>(authField('Password'));
    await tester.tap(passBox);
    await tester.pump();
    expect(passEditable.widget.focusNode.hasFocus, isTrue);
    expect(userEditable.widget.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isTrue);

    // Toggling the password visibility eye ACTUALLY reveals password text while
    // keeping Password focused and keyboard visible!
    expect(passEditable.widget.obscureText, isTrue);
    await tester.tap(find.bySemanticsLabel('Show password'));
    await tester.pump();
    expect(passEditable.widget.obscureText, isFalse);
    expect(find.bySemanticsLabel('Hide password'), findsOneWidget);
    expect(passEditable.widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.bySemanticsLabel('Hide password'));
    await tester.pump();
    expect(passEditable.widget.obscureText, isTrue);
    expect(passEditable.widget.focusNode.hasFocus, isTrue);

    // Tapping empty background area above the form unfocuses the field and hides the keyboard.
    await tester.tapAt(const Offset(200, 120));
    await tester.pump();
    expect(passEditable.widget.focusNode.hasFocus, isFalse);
    expect(userEditable.widget.focusNode.hasFocus, isFalse);
  });
}
