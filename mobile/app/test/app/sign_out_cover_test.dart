import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/session/redirect_intent.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/session/sign_out_flow.dart';
import 'package:meetifyy/core/storage/app_directories.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';

// The "Logging out" cover (SignOutOverlay.jsx + signOutFlow.js in the web):
// up while the session is torn down, lands on /login, never on the previous
// user's page, and does not wait on a server that does not answer.

const _user = {'id': 'u1', 'username': 'sam', 'displayName': 'Sam'};

void main() {
  late _Adapter adapter;
  late ProviderContainer container;

  Future<ProviderContainer> pumpSignedIn(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('sign_out_cover_');
    addTearDown(() => dir.deleteSync(recursive: true));
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final store = _MemoryStore()
      ..tokens = SessionTokens(
        accessToken: 'a0',
        accessExpiresAt: DateTime.now().add(const Duration(hours: 1)),
        refreshToken: 'r0',
        sessionId: 's0',
      );
    final c = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(SessionState.signedIn(CurrentUser.fromJson(_user))),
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
        // The sign-out clears the real file stores (feed snapshot, drafts,
        // messages, outbox, flags) in a scratch directory.
        appSupportDirectoryProvider.overrideWithValue(() async => dir),
        // The feed puts pictures for later in the media cache (feed warm-up).
        appCacheDirectoryProvider.overrideWithValue(() async => dir),
        onlineProvider.overrideWith(_Online.new),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () {},
              adapter: adapter,
            ),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    container = c;
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const MeetifyyApp()));
    await tester.pumpAndSettle();
    c.read(appRouterProvider).go('/settings');
    await tester.pumpAndSettle();
    return c;
  }

  /// Advances the fake clock by [total] in frames, letting the stores' real
  /// file I/O finish between them (it cannot complete inside fake time).
  ///
  /// While the flow is clearing (waiting on that I/O) the fake clock does not
  /// move: real time is given until the clearing ends, up to 2 s, so a slow
  /// disk (a CI runner) cannot make the cover look stuck. Every timing the
  /// tests assert (fade, minimum time shown, the 2.5 s server cap) is on the
  /// fake clock and unaffected.
  Future<void> advance(WidgetTester tester, Duration total) async {
    const step = Duration(milliseconds: 50);
    for (var t = Duration.zero; t < total; t += step) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      for (var i = 0; i < 100 && container.read(signOutFlowProvider) == SignOutPhase.clearing; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pump(step);
    }
  }

  int logouts() => adapter.paths.where((p) => p == '/api/auth/session/logout').length;

  setUp(() => adapter = _Adapter());

  testWidgets('covers the page, signs out once, lands on /login with nothing remembered', (tester) async {
    final c = await pumpSignedIn(tester);
    final controller = c.read(sessionControllerProvider.notifier);

    unawaited(controller.logout());
    unawaited(controller.logout()); // a double tap
    await tester.pump();
    expect(find.text('Logging out…'), findsOneWidget);
    expect(c.read(signOutFlowProvider), SignOutPhase.covering);

    await advance(tester, const Duration(milliseconds: 1200));

    expect(find.text('Logging out…'), findsNothing);
    expect(c.read(signOutFlowProvider), SignOutPhase.idle);
    expect(c.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(c.read(appRouterProvider).state.uri.path, '/login');
    expect(c.read(redirectIntentProvider).pending, isNull, reason: 'the next user must not land on /settings');
    expect(logouts(), 1, reason: 'one revocation for a double tap');
  });

  testWidgets('a server that never answers holds the cover for at most the wait cap', (tester) async {
    adapter.hangLogout = true;
    final c = await pumpSignedIn(tester);

    unawaited(c.read(sessionControllerProvider.notifier).logout());
    await tester.pump();
    await advance(tester, const Duration(seconds: 2));
    expect(find.text('Logging out…'), findsOneWidget, reason: 'still waiting inside the 2.5 s cap');

    await advance(tester, const Duration(milliseconds: 1500));
    expect(find.text('Logging out…'), findsNothing);
    expect(c.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(find.byType(LoginScreen), findsOneWidget);
    adapter.release();
  });

  testWidgets('the cover takes every tap while it is up', (tester) async {
    final c = await pumpSignedIn(tester);
    unawaited(c.read(sessionControllerProvider.notifier).logout());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final card = tester.getCenter(find.byKey(const ValueKey('sign-out-card')));
    final hits = tester.hitTestOnBinding(card + const Offset(0, 200));
    expect(
      hits.path.any((e) => e.target is RenderBox && (e.target as RenderBox).hasSize),
      isTrue,
    );
    expect(find.text('Logging out…').hitTestable(), findsOneWidget);
    await advance(tester, const Duration(milliseconds: 1200));
  });
}

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

class _MemoryStore implements SessionStore {
  SessionTokens? tokens;
  Map<String, Object?>? profile = Map.of(_user);
  @override
  Future<SessionTokens?> read() async => tokens;
  @override
  Future<void> save(SessionTokens t) async => tokens = t;
  @override
  Future<void> clear() async => tokens = null;
  @override
  Future<Map<String, Object?>?> readProfile() async => profile;
  @override
  Future<void> saveProfile(Map<String, Object?> p) async => profile = p;
  @override
  Future<void> clearProfile() async => profile = null;
}

class _Adapter implements HttpClientAdapter {
  final paths = <String>[];
  bool hangLogout = false;
  final _hung = Completer<void>();

  void release() {
    if (!_hung.isCompleted) _hung.complete();
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    if (hangLogout && options.uri.path == '/api/auth/session/logout') await _hung.future;
    return ResponseBody.fromString(
      jsonEncode({}),
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}
