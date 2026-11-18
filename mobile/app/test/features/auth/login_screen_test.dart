import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/auth/widgets/auth_button.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';

class _Store implements SessionStore {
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
  ResponseBody Function(RequestOptions o) handler = (o) => ResponseBody.fromString('{}', 404);
  final sent = <Object?>[];
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    sent.add(options.data);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

void main() {
  setUpAll(loadInter);
  late _Store store;
  late _Adapter adapter;
  late ProviderContainer container;

  Future<void> pumpLogin(WidgetTester tester, {double statusInset = 0, double navInset = 0}) async {
    tester.view.physicalSize = const Size(1080.75, 2409);
    tester.view.devicePixelRatio = 2.75;
    tester.view.padding = FakeViewPadding(top: statusInset * 2.75, bottom: navInset * 2.75);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    store = _Store();
    adapter = _Adapter();
    late ProviderContainer c;
    c = ProviderContainer(
      overrides: [
        sessionStoreProvider.overrideWithValue(store),
        timezoneProvider.overrideWithValue(() async => 'Asia/Kolkata'),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () => c.read(sessionControllerProvider.notifier).sessionRefused(),
              adapter: adapter,
            ),
          ),
        ),
      ],
    );
    container = c;
    addTearDown(c.dispose);
    final router = GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(path: '/', pageBuilder: (context, state) => MeetifyyPage.of(state, const SizedBox())),
        GoRoute(path: '/login', pageBuilder: (context, state) => MeetifyyPage.of(state, const LoginScreen())),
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

  testWidgets('layout matches the measured reference (no insets, 393 × 876)', (tester) async {
    await pumpLogin(tester);
    expect(tester.getTopLeft(find.text('Welcome back')).dy, closeTo(266.8, 0.5));
    expect(tester.getTopLeft(find.byType(AuthButton)).dy, closeTo(487.2, 0.5));
    expect(tester.getSize(find.byType(AuthButton)).height, 52);
    expect(tester.getTopLeft(find.text('Create account')).dy, greaterThan(812));
  });

  testWidgets('layout with system bars matches the reference (status 30, navigation 48)', (tester) async {
    await pumpLogin(tester, statusInset: 30, navInset: 48);
    expect(tester.getTopLeft(find.text('Welcome back')).dy, closeTo(242.8, 0.5));
    expect(tester.getTopLeft(find.bySemanticsLabel('Go back')).dy, closeTo(43.6, 0.5));
  });

  testWidgets('Log in stays disabled until both fields have text', (tester) async {
    await pumpLogin(tester);
    expect(tester.widget<AuthButton>(find.byType(AuthButton)).onPressed, isNull);
    await tester.enterText(field('Username or Email'), 'sam');
    await tester.pump();
    expect(tester.widget<AuthButton>(find.byType(AuthButton)).onPressed, isNull);
    await tester.enterText(field('Password'), 'pw');
    await tester.pump();
    expect(tester.widget<AuthButton>(find.byType(AuthButton)).onPressed, isNotNull);
  });

  testWidgets('usernames are lower-cased as typed; email addresses are not', (tester) async {
    await pumpLogin(tester);
    await tester.enterText(field('Username or Email'), 'SamR');
    await tester.pump();
    expect(tester.widget<EditableText>(field('Username or Email')).controller.text, 'samr');
    await tester.enterText(field('Username or Email'), 'Sam@Example.com');
    await tester.pump();
    expect(tester.widget<EditableText>(field('Username or Email')).controller.text, 'Sam@Example.com');
  });

  testWidgets('a refused login shows the server\'s message in the alert, which hides after 4 s', (tester) async {
    await pumpLogin(tester);
    adapter.handler = (o) => _json(401, {'message': 'Invalid username or password'});
    await tester.enterText(field('Username or Email'), 'sam');
    await tester.enterText(field('Password'), 'bad');
    await tester.pump();
    await tester.tap(find.byType(AuthButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Couldn't log in"), findsOneWidget);
    expect(find.text('Invalid username or password'), findsOneWidget);
    expect(adapter.sent.single, {'identifier': 'sam', 'password': 'bad', 'timezone': 'Asia/Kolkata'});
    expect(container.read(sessionStatusProvider), SessionStatus.signedOut);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final opacity = tester.widget<AnimatedOpacity>(
      find.ancestor(of: find.text("Couldn't log in"), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(opacity.opacity, 0);
  });

  testWidgets('no connection reads as the friendly network message', (tester) async {
    await pumpLogin(tester);
    adapter.handler = (o) => throw const SocketException('offline');
    await tester.enterText(field('Username or Email'), 'sam');
    await tester.enterText(field('Password'), 'pw');
    await tester.pump();
    await tester.tap(find.byType(AuthButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining("couldn't reach Meetifyy"), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('one sign-in at a time: a second submit while loading sends nothing', (tester) async {
    await pumpLogin(tester);
    adapter.handler = (o) => _json(200, {
          'accessToken': 'a1',
          'refreshToken': 'r1',
          'expiresIn': 3600,
          'sessionId': 's1',
          'user': {'id': 'u1', 'username': 'sam'},
        });
    await tester.enterText(field('Username or Email'), 'sam');
    await tester.enterText(field('Password'), 'pw');
    await tester.pump();
    // The keyboard's action twice (one Enter on the phone did this), then the
    // button, all before the first answer.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.tap(find.byType(AuthButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(adapter.sent, hasLength(1));
    expect(container.read(sessionStatusProvider), SessionStatus.signedIn);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a good login signs in and stores the session', (tester) async {
    await pumpLogin(tester);
    adapter.handler = (o) => _json(200, {
          'accessToken': 'a1',
          'refreshToken': 'r1',
          'expiresIn': 3600,
          'sessionId': 's1',
          'user': {'id': 'u1', 'username': 'sam'},
        });
    await tester.enterText(field('Username or Email'), ' sam ');
    await tester.enterText(field('Password'), 'pw');
    await tester.pump();
    await tester.tap(find.byType(AuthButton));
    // The button keeps spinning until the router leaves the page (no guard
    // here), so wait for the request rather than for everything to settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(sessionStatusProvider), SessionStatus.signedIn);
    expect(store.tokens!.refreshToken, 'r1');
    expect((adapter.sent.single! as Map)['identifier'], 'sam', reason: 'trimmed');
    expect(tester.widget<AuthButton>(find.byType(AuthButton)).loading, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
