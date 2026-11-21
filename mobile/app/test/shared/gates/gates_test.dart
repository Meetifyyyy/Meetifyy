import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/core/network/api_error_hooks.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/shared/gates/gate_host.dart';
import 'package:meetifyy/shared/gates/profile_completion_sheet.dart';
import 'package:meetifyy/shared/gates/verification_gate.dart';
import 'package:meetifyy/shared/gates/verified_welcome.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';

class _MemFlags implements LocalFlagsStore {
  final map = <String, String>{};

  @override
  Future<String?> readString(String key) async => map[key];
  @override
  Future<void> writeString(String key, String value) async => map[key] = value;
  @override
  Future<void> remove(String key) async => map.remove(key);
}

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

class _Adapter implements HttpClientAdapter {
  _Adapter([ResponseBody Function(RequestOptions o)? handler])
      : handler = handler ?? ((_) => ResponseBody.fromString('{}', 200));

  ResponseBody Function(RequestOptions o) handler;
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _OnlineOverride extends OnlineStatus {
  _OnlineOverride(this.initialOnline);
  final bool initialOnline;
  @override
  bool build() => initialOnline;
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

CurrentUser _user({
  String verificationStatus = 'UNVERIFIED',
  bool needsGender = false,
  bool needsPersonalEmail = false,
  bool promptSnoozed = false,
}) =>
    CurrentUser.fromJson({
      'id': 'u1',
      'username': 'sam',
      'displayName': 'Sam',
      'verificationStatus': verificationStatus,
      'profileCompletion': {
        'needsGender': needsGender,
        'needsPersonalEmail': needsPersonalEmail,
        'promptSnoozed': promptSnoozed,
      },
    });

void main() {
  setUpAll(loadInter);

  test('resolveVerificationCelebration only celebrates transition into VERIFIED', () {
    expect(resolveVerificationCelebration(null, 'VERIFIED'), (celebrate: false, nextStored: 'VERIFIED'));
    expect(resolveVerificationCelebration('', 'VERIFIED'), (celebrate: false, nextStored: 'VERIFIED'));
    expect(resolveVerificationCelebration('VERIFIED', 'VERIFIED'), (celebrate: false, nextStored: null));
    expect(resolveVerificationCelebration('UNVERIFIED', 'PENDING'), (celebrate: false, nextStored: 'PENDING'));
    expect(resolveVerificationCelebration('PENDING', 'VERIFIED'), (celebrate: true, nextStored: 'VERIFIED'));
    expect(resolveVerificationCelebration('UNVERIFIED', 'VERIFIED'), (celebrate: true, nextStored: 'VERIFIED'));
  });

  group('GateHost & VerificationGate', () {
    late _MemFlags flags;
    late _MemSessionStore sessionStore;
    late _Adapter adapter;
    late ProviderContainer container;
    late GoRouter router;
    late GlobalKey<NavigatorState> navKey;

    Future<void> pumpHost(
      WidgetTester tester, {
      required SessionState initialSession,
      bool online = true,
      String initialLocation = '/home',
      Widget? pageChild,
    }) async {
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      flags = _MemFlags();
      sessionStore = _MemSessionStore();
      adapter = _Adapter((o) => _json(200, {'snoozed': true}));
      navKey = GlobalKey<NavigatorState>();

      late ProviderContainer c;
      c = ProviderContainer(
        overrides: [
          localFlagsProvider.overrideWithValue(flags),
          sessionStoreProvider.overrideWithValue(sessionStore),
          initialSessionProvider.overrideWithValue(initialSession),
          onlineProvider.overrideWith(() => _OnlineOverride(online)),
          apiProvider.overrideWith(
            (ref) => MeetifyyApi(
              ApiClient(
                config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
                credentials: sessionStore,
                onSessionExpired: () => c.read(sessionControllerProvider.notifier).sessionRefused(),
                onForbiddenCode: (code) => handleForbiddenCode(ref, code),
                adapter: adapter,
              ),
            ),
          ),
        ],
      );
      container = c;
      addTearDown(c.dispose);

      router = GoRouter(
        navigatorKey: navKey,
        initialLocation: initialLocation,
        routes: [
          GoRoute(
            path: '/home',
            pageBuilder: (context, state) => MeetifyyPage.of(
              state,
              pageChild ?? const Center(child: Text('HOME_BODY', textDirection: TextDirection.ltr)),
            ),
          ),
          GoRoute(
            path: '/signup',
            pageBuilder: (context, state) => MeetifyyPage.of(
              state,
              const Center(child: Text('SIGNUP_BODY', textDirection: TextDirection.ltr)),
            ),
          ),
          GoRoute(
            path: '/settings/verification',
            pageBuilder: (context, state) => MeetifyyPage.of(
              state,
              const Center(child: Text('VERIFY_PANEL', textDirection: TextDirection.ltr)),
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
            builder: (context, child) => MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: GateHost(
                navigatorKey: navKey,
                router: router,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('ProfileCompletionHost suppresses offline, fromCache, and /signup; snoozes 10 days on Later',
        (tester) async {
      // Offline -> suppressed.
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(needsGender: true)),
        online: false,
      );
      expect(find.text('How do you identify?'), findsNothing);

      // Cached session -> suppressed.
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(needsGender: true), fromCache: true),
        online: true,
      );
      expect(find.text('How do you identify?'), findsNothing);

      // /signup -> suppressed.
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(needsGender: true)),
        online: true,
        initialLocation: '/signup',
      );
      expect(find.text('How do you identify?'), findsNothing);

      // Online + fresh + multi-step -> shows step dots and Later snoozes locally + server-side.
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(needsGender: true, needsPersonalEmail: true)),
        online: true,
      );
      expect(find.text('How do you identify?'), findsOneWidget);
      expect(find.bySemanticsLabel('Step 1 of 2'), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text('How do you identify?'), findsNothing);
      expect(flags.map.containsKey(profileCompletionDismissedFlagKey('u1')), isTrue);
      expect(adapter.paths, contains('/api/users/me/profile-prompt/later'));
      expect(container.read(sessionControllerProvider).user?.profileCompletion?.promptSnoozed, isTrue);
    });

    testWidgets('VerificationSheetHost opens on 403 VERIFICATION_REQUIRED hook and reflects pending state',
        (tester) async {
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'UNVERIFIED')),
      );
      adapter.handler = (_) => _json(403, {'message': 'Verify first', 'code': 'VERIFICATION_REQUIRED'});

      // Trigger an API call that returns 403 VERIFICATION_REQUIRED.
      Object? caught;
      await tester.runAsync(() async {
        try {
          await container.read(apiProvider).users.updateMe({'bio': 'hi'});
        } catch (error) {
          caught = error;
        }
      });
      expect(caught, isA<HttpFailure>());
      await tester.pumpAndSettle();
      expect(find.text('Account Verification Required'), findsOneWidget);
      expect(find.text('Verify with live selfie'), findsOneWidget);

      await tester.tap(find.text('Maybe Later'));
      await tester.pumpAndSettle();
      expect(find.text('Account Verification Required'), findsNothing);

      // Pending user opening verification prompt sees review banner.
      await container.read(sessionControllerProvider.notifier).patchProfile({'verificationStatus': 'PENDING'});
      container.read(verificationPromptProvider.notifier).open('Review needed');
      await tester.pumpAndSettle();
      expect(find.text('Verification Under Review'), findsOneWidget);
      expect(find.text('Check Verification Status'), findsOneWidget);
    });

    testWidgets('VerificationGate renders fullPage card, compact banner, or verified child', (tester) async {
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'UNVERIFIED')),
        pageChild: const VerificationGate(
          fullPage: true,
          child: Text('UNLOCKED_CONTENT'),
        ),
      );
      expect(find.text('Account Verification Required'), findsOneWidget);
      expect(find.text('UNLOCKED_CONTENT'), findsNothing);

      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'PENDING')),
        pageChild: const Center(
          child: VerificationGate(
            child: Text('UNLOCKED_CONTENT'),
          ),
        ),
      );
      expect(find.byType(VerificationBanner), findsOneWidget);
      expect(find.text('Under review'), findsOneWidget);

      await container.read(sessionControllerProvider.notifier).patchProfile({'verificationStatus': 'VERIFIED'});
      await tester.pumpAndSettle();
      expect(find.text('UNLOCKED_CONTENT'), findsOneWidget);
    });

    testWidgets('VerificationBanner omits Verify button, renders dotted gradient, triggers tap on full card, and handles 1.3x text scale',
        (tester) async {
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'UNVERIFIED')),
        pageChild: const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: VerificationGate(
              child: Text('UNLOCKED_CONTENT'),
            ),
          ),
        ),
      );
      expect(find.byType(VerificationBanner), findsOneWidget);
      expect(find.text('Verify with selfie'), findsNothing);
      expect(
        find.descendant(of: find.byType(VerificationBanner), matching: find.byType(CustomPaint)),
        findsAtLeastNWidgets(1),
      );

      // Tapping anywhere on the banner navigates to /settings/verification.
      await tester.tap(find.byType(VerificationBanner));
      await tester.pumpAndSettle();
      expect(find.text('VERIFY_PANEL'), findsOneWidget);

      // Pending banner triggers onVerify on tap and holds cleanly at 1.3x text scale.
      var pendingTapped = false;
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'PENDING')),
        pageChild: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: VerificationBanner(
                  isPending: true,
                  onVerify: () => pendingTapped = true,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Under review'), findsOneWidget);
      expect(find.text('Verify with selfie'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(VerificationBanner));
      await tester.pumpAndSettle();
      expect(pendingTapped, isTrue);
    });

    testWidgets('VerifiedWelcomeHost does not celebrate initial VERIFIED, only PENDING -> VERIFIED once',
        (tester) async {
      // Already VERIFIED on first observation -> silent.
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'VERIFIED')),
      );
      expect(find.text('Your account has been verified'), findsNothing);
      expect(flags.map[verifiedCelebrationFlagKey('u1')], 'VERIFIED');

      // Transition from PENDING -> VERIFIED celebrates once.
      await pumpHost(
        tester,
        initialSession: SessionState.signedIn(_user(verificationStatus: 'PENDING')),
      );
      expect(flags.map[verifiedCelebrationFlagKey('u1')], 'PENDING');
      expect(find.text('Your account has been verified'), findsNothing);

      await container.read(sessionControllerProvider.notifier).patchProfile({'verificationStatus': 'VERIFIED'});
      await tester.pumpAndSettle();
      expect(find.text('Your account has been verified'), findsOneWidget);
      expect(flags.map[verifiedCelebrationFlagKey('u1')], 'VERIFIED');

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Your account has been verified'), findsNothing);
    });
  });
}
