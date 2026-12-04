import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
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
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/session/signup_in_progress.dart';
import 'package:meetifyy/features/auth/application/signup_controller.dart';
import 'package:meetifyy/features/auth/application/signup_resume.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/auth/domain/signup_draft.dart';
import 'package:meetifyy/features/auth/widgets/mascot_speech_bubble.dart';
import 'package:meetifyy/features/auth/widgets/signup/signup_finishing.dart';
import 'package:meetifyy/features/auth/widgets/signup/signup_mascot_companion.dart';
import 'package:meetifyy/shared/academics/academic_catalog.dart';
import 'package:meetifyy/shared/academics/academic_selection.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';

class _MemSessionStore implements SessionStore {
  SessionTokens? tokens;
  Map<String, Object?>? profile;

  @override
  Future<SessionTokens?> read() async => tokens;
  @override
  Future<void> save(SessionTokens value) async => tokens = value;
  @override
  Future<void> clear() async => tokens = null;
  @override
  Future<Map<String, Object?>?> readProfile() async => profile;
  @override
  Future<void> saveProfile(Map<String, Object?> value) async => profile = value;
  @override
  Future<void> clearProfile() async => profile = null;
}

class _MemResumeStore implements SignupResumeStore {
  SignupResume? value;
  int clears = 0;

  @override
  Future<void> save(SignupResume resume) async => value = resume;
  @override
  Future<SignupResume?> take() async {
    final v = value;
    value = null;
    return v;
  }

  @override
  Future<void> clear() async {
    clears++;
    value = null;
  }
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

AppConfig _testConfig() => AppConfig.parse(const {
      'MEETIFYY_ENV': 'development',
      'MEETIFYY_API_URL': 'https://api.example.test',
      'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
      'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
      'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
    });

void main() {
  setUpAll(loadInter);

  late _MemSessionStore sessionStore;
  late _MemResumeStore resumeStore;
  late _Adapter apiAdapter;
  late _Adapter supaAdapter;
  late GoRouter router;
  late ProviderContainer container;

  Future<void> pumpFlow(
    WidgetTester tester, {
    String initialLocation = Routes.signup,
    bool disableAnimations = true,
  }) async {
    usePhone(tester, top: 30, bottom: 48);
    if (disableAnimations) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    sessionStore = _MemSessionStore();
    apiAdapter = _Adapter((o) {
      if (o.uri.path == '/api/auth/check-email' || o.uri.path == '/api/auth/check-username') {
        return _json(200, {'available': true});
      }
      if (o.uri.path == '/api/auth/signup') {
        return _json(200, {'ok': true});
      }
      if (o.uri.path == '/api/users/me') {
        return _json(200, {
          'id': 'u1',
          'username': 'samlee',
          'displayName': 'Sam Lee',
          'email': 'sam@example.edu',
        });
      }
      if (o.uri.path == '/api/auth/session/adopt') {
        return _json(200, {
          'accessToken': 'a1',
          'refreshToken': 'r1',
          'expiresIn': 3600,
          'sessionId': 's1',
          'user': {
            'id': 'u1',
            'username': 'samlee',
            'displayName': 'Sam Lee',
            'email': 'sam@example.edu',
          },
        });
      }
      return _json(200, {});
    });
    supaAdapter = _Adapter((o) => _json(200, {
          'access_token': 'sa1',
          'refresh_token': 'sr1',
          'user': {'id': 'u1', 'email': 'sam@example.edu'},
        }));

    final refreshTick = ValueNotifier<int>(0);
    addTearDown(refreshTick.dispose);

    late ProviderContainer c;
    c = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(_testConfig()),
        sessionStoreProvider.overrideWithValue(sessionStore),
        signupResumeStoreProvider.overrideWithValue(resumeStore),
        academicCatalogProvider.overrideWith(
          (ref) async => const [
            Course('btech', 'B.Tech', [Branch('cse', 'Computer Science')]),
          ],
        ),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: sessionStore,
              onSessionExpired: () => c.read(sessionControllerProvider.notifier).sessionRefused(),
              adapter: apiAdapter,
            ),
          ),
        ),
        supabaseAuthProvider.overrideWith(
          (ref) => SupabaseAuthApi(
            baseUrl: Uri.parse('https://supabase.example.test'),
            anonKey: 'anon',
            adapter: supaAdapter,
          ),
        ),
      ],
    );
    container = c;
    addTearDown(c.dispose);
    c.listen(sessionStatusProvider, (_, _) => refreshTick.value++);
    c.listen(signupInProgressProvider, (_, _) => refreshTick.value++);

    router = GoRouter(
      initialLocation: initialLocation,
      refreshListenable: refreshTick,
      redirect: (context, state) {
        final signedIn = c.read(sessionStatusProvider) == SessionStatus.signedIn;
        final inSignup = c.read(signupInProgressProvider);
        if (signedIn && state.uri.path == Routes.signup && inSignup) return null;
        if (signedIn && state.uri.path == Routes.signup) return Routes.home;
        return null;
      },
      routes: [
        GoRoute(
          path: Routes.opening,
          pageBuilder: (context, state) => MeetifyyPage.of(state, const AppOpenScreen()),
        ),
        GoRoute(
          path: Routes.signup,
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            const SignupScreen(
              finishingMessageDuration: Duration(milliseconds: 20),
              finishingDoneHoldDuration: Duration(milliseconds: 20),
            ),
          ),
        ),
        GoRoute(
          path: Routes.home,
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            const Center(child: Text('HOME_DESTINATION', textDirection: TextDirection.ltr)),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: WidgetsApp.router(
          routerConfig: router,
          color: const Color(0xFF5C47FA),
          localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
          builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.descendant(of: find.bySemanticsLabel(label), matching: find.byType(EditableText));

  testWidgets('full 6-step walk-through -> Finishing -> /home, with Back rules enforced', (tester) async {
    resumeStore = _MemResumeStore();
    await pumpFlow(tester);

    // Step 1: Intro
    expect(find.text("Let's get you started"), findsOneWidget);
    await tester.enterText(field('Your name'), 'Sam Lee');
    await tester.enterText(field('Email'), 'sam@example.edu');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 2: Profile -> test Back to Step 1 then Continue again
    expect(find.text('Nice to meet you, Sam'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Go back'));
    await tester.pumpAndSettle();
    expect(find.text("Let's get you started"), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    await tester.enterText(field('Username'), 'samlee');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jun'));
    await tester.pumpAndSettle();

    await tester.enterText(field('Day'), '15');
    await tester.enterText(field('Year'), '2003');
    await tester.tap(find.text('Select gender'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Male'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 3: College
    expect(find.text('What are you studying?'), findsOneWidget);
    await tester.tap(find.text('Select Course'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B.Tech'));
    await tester.pumpAndSettle();

    final currentYear = '${DateTime.now().year}';
    await tester.tap(find.text('Select Passing Year'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(currentYear));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select Branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Computer Science'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 4: Password
    expect(find.text('Create a password'), findsOneWidget);
    await tester.enterText(field('Password'), 'password123');
    await tester.enterText(field('Confirm password'), 'password123');
    await tester.tap(find.textContaining('I agree to the'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    // Step 5: Verify OTP
    expect(find.text('Check your inbox'), findsOneWidget);
    final otpBoxes = find.descendant(of: find.byType(OtpCodeInput), matching: find.byType(EditableText));
    expect(otpBoxes, findsNWidgets(6));
    await tester.enterText(otpBoxes.first, '123456');
    await tester.pump();
    await tester.pumpAndSettle();

    // Step 6: Photo — Back button is gone and system back cannot leave Step 6.
    expect(find.text('Add a profile photo'), findsOneWidget);
    expect(find.bySemanticsLabel('Go back'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Add a profile photo'), findsOneWidget);

    await tester.tap(find.text('Skip for now'));
    await tester.pump();
    expect(find.byType(SignupFinishing), findsOneWidget);

    // Wait for short completion timers to navigate to /home.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('HOME_DESTINATION'), findsOneWidget);
    expect(container.read(signupInProgressProvider), isFalse);
  });

  testWidgets('Back on Step 1 leaves signup and clears stored resume', (tester) async {
    resumeStore = _MemResumeStore();
    await pumpFlow(tester);
    expect(find.text("Let's get you started"), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Go back'));
    await tester.pumpAndSettle();
    expect(find.byType(AppOpenScreen), findsOneWidget);
    expect(resumeStore.clears, greaterThanOrEqualTo(1));
  });

  testWidgets('cold-start resume from AppOpenScreen opens Step 2 with draft intact', (tester) async {
    resumeStore = _MemResumeStore()
      ..value = const SignupResume(
        step: 2,
        draft: SignupDraft(
          firstName: 'Maya',
          lastName: 'Rao',
          email: 'maya@example.edu',
          username: 'mayarao',
        ),
      );
    await pumpFlow(tester, initialLocation: Routes.opening);
    await tester.pumpAndSettle();

    expect(find.text('Nice to meet you, Maya'), findsOneWidget);
    expect(tester.widget<EditableText>(field('Username')).controller.text, 'mayarao');
  });

  testWidgets('preview menu opens the picked screen even though the controller is created later', (tester) async {
    // On the phone, "5 Verify code" opened step 1: the controller is
    // auto-disposed, so a step set on it from the opening screen was lost.
    resumeStore = _MemResumeStore();
    await pumpFlow(tester, initialLocation: Routes.opening);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign-up screens'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6 Photo'));
    await tester.pumpAndSettle();
    expect(find.text('Add a profile photo'), findsOneWidget);
    expect(container.read(signupPreviewProvider), isNull, reason: 'read once, then cleared');
  });

  testWidgets('mascot persists smoothly across all 6 signup steps with contextual messages and zero overlap',
      (tester) async {
    resumeStore = _MemResumeStore();
    await pumpFlow(tester, disableAnimations: false);

    // Step 1: Mascot mounts once above heading with greeting.
    expect(find.byType(SignupMascotCompanion), findsOneWidget);
    final mascotElement = tester.element(find.byType(MeetifyyMascot));
    expect(find.text("Hey! What's your name?"), findsOneWidget);

    final mascotRect1 = tester.getRect(find.byType(MeetifyyMascot));
    final bubbleRect1 = tester.getRect(find.byType(MascotSpeechBubble));
    final headingRect1 = tester.getRect(find.text("Let's get you started"));
    expect(mascotRect1.bottom, lessThanOrEqualTo(headingRect1.top));
    expect(bubbleRect1.bottom, lessThanOrEqualTo(headingRect1.top));

    // Tapping the mascot plays an interactive reaction without crashing.
    await tester.tap(find.byType(MeetifyyMascot));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    // Focus Email -> contextual email prompt; typing '@' mid-entry must not show premature error.
    await tester.tap(find.bySemanticsLabel('Email'));
    await tester.pumpAndSettle();
    expect(find.text("Any email works. We'll send you a code."), findsOneWidget);
    await tester.enterText(field('Email'), 'sam@');
    await tester.pumpAndSettle();
    expect(find.text('Please enter a valid email address.'), findsNothing);
    expect(find.text("Any email works. We'll send you a code."), findsOneWidget);

    // Blurring an incomplete email reveals the validation error: a red border, the same fill.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('Please enter a valid email address.'), findsOneWidget);
    final emailBox = tester.widget<AnimatedContainer>(
      find.ancestor(of: find.bySemanticsLabel('Email'), matching: find.byType(AnimatedContainer)).first,
    );
    final emailDecoration = emailBox.decoration! as BoxDecoration;
    expect(emailDecoration.color, const Color(0xFFD9E0EA));
    expect((emailDecoration.border! as Border).top.color, const Color(0xFFEF4444));

    await tester.enterText(field('Your name'), 'Sam Lee');
    await tester.enterText(field('Email'), 'sam@example.edu');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 2: Same mascot element persists; username prompt -> birthday prompt.
    expect(tester.element(find.byType(MeetifyyMascot)), same(mascotElement));
    expect(find.text('Pick a username that feels like you.'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Day'));
    await tester.pumpAndSettle();
    expect(find.text("When's your birthday? Month, day and year."), findsOneWidget);

    await tester.enterText(field('Username'), 'samlee');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jun'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Day'), '15');
    await tester.enterText(field('Year'), '2003');
    await tester.tap(find.text('Select gender'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Male'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 3: Same mascot element persists; guides course -> year -> branch -> class celebration.
    expect(tester.element(find.byType(MeetifyyMascot)), same(mascotElement));
    expect(find.text("What are you studying? Let's find your batch."), findsOneWidget);

    await tester.tap(find.text('Select Course'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B.Tech'));
    await tester.pumpAndSettle();
    expect(find.text('Nice! Which year do you graduate?'), findsOneWidget);

    final currentYear = '${DateTime.now().year}';
    await tester.tap(find.text('Select Passing Year'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(currentYear));
    await tester.pumpAndSettle();
    expect(find.text('Cool, now pick your branch.'), findsOneWidget);

    await tester.tap(find.text('Select Branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Computer Science'));
    await tester.pumpAndSettle();
    expect(find.text("Class of $currentYear! You'll fit right in."), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 4: Mascot closes eyes & looks away on password step, then opens when done.
    expect(tester.element(find.byType(MeetifyyMascot)), same(mascotElement));
    expect(tester.widget<MeetifyyMascot>(find.byType(MeetifyyMascot)).eyesClosed, isTrue);
    expect(tester.widget<MeetifyyMascot>(find.byType(MeetifyyMascot)).lookAwaySide, lessThan(0));

    await tester.tap(find.bySemanticsLabel('Password'));
    await tester.pumpAndSettle();
    expect(find.text('Not looking! Use 8+ characters.'), findsOneWidget);
    await tester.enterText(field('Password'), 'password123');
    await tester.enterText(field('Confirm password'), 'password123');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.widget<MeetifyyMascot>(find.byType(MeetifyyMascot)).eyesClosed, isFalse);
    expect(find.text('They match! Now tick the terms box.'), findsOneWidget);

    await tester.tap(find.textContaining('I agree to the'));
    await tester.pumpAndSettle();
    expect(find.text('All good! Tap Create account.'), findsOneWidget);

    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    // Step 5: Same mascot persists with inbox verification cue.
    expect(tester.element(find.byType(MeetifyyMascot)), same(mascotElement));
    expect(find.text('I sent you a 6-digit code. Enter it below.'), findsOneWidget);
    final otpBoxes = find.descendant(of: find.byType(OtpCodeInput), matching: find.byType(EditableText));
    await tester.enterText(otpBoxes.first, '123456');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    // Step 6: Same mascot persists with photo cue.
    expect(tester.element(find.byType(MeetifyyMascot)), same(mascotElement));
    expect(find.text('Verified! Add a photo or pick a character.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SignupMascotCompanion adapts cleanly on compact 360x600 screen without overlap', (tester) async {
    resumeStore = _MemResumeStore();
    await pumpFlow(tester);
    usePhone(tester, width: 360, height: 600, top: 24, bottom: 24);
    await tester.pumpAndSettle();

    final mascotRect = tester.getRect(find.byType(MeetifyyMascot));
    final bubbleRect = tester.getRect(find.byType(MascotSpeechBubble));
    final headingRect = tester.getRect(find.text("Let's get you started"));
    expect(mascotRect.bottom, lessThanOrEqualTo(headingRect.top));
    expect(bubbleRect.bottom, lessThanOrEqualTo(headingRect.top));
    expect(mascotRect.right, lessThanOrEqualTo(bubbleRect.left + 1));
    expect(tester.takeException(), isNull);
  });
}
