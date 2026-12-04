import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/push/push_controller.dart';
import 'package:meetifyy/core/push/push_platform.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

class _MemoryStore implements SessionStore {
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
  _Adapter(this.handler);

  ResponseBody Function(RequestOptions options) handler;
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    paths.add(options.path);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

const _user = {'id': 'u1', 'username': 'sam', 'displayName': 'Sam'};

class _PushPlatform implements PushPlatform {
  int deleted = 0;
  int cleared = 0;
  @override
  Future<bool> isConfigured() async => true;
  @override
  Future<PushPermissionStatus> getPermissionStatus() async => PushPermissionStatus.granted;
  @override
  Future<PushPermissionStatus> requestPermission() async => PushPermissionStatus.granted;
  @override
  Future<void> ensureChannels() async {}
  @override
  Future<String?> getToken() async => 'device-token';
  @override
  Future<void> deleteToken() async => deleted++;
  @override
  Future<void> clearDelivered() async => cleared++;
  @override
  Future<void> openSettings() async {}
  @override
  Future<Map<String, Object?>?> takeInitialTap() async => null;
  @override
  Stream<Map<String, Object?>> get notificationTaps => const Stream.empty();
  @override
  Stream<String> get tokenRefreshes => const Stream.empty();
  @override
  void dispose() {}
}

Map<String, Object?> _session(String access, String refresh, {Map<String, Object?> user = _user}) =>
    {'accessToken': access, 'refreshToken': refresh, 'expiresIn': 3600, 'sessionId': 's1', 'user': user};

void main() {
  late _MemoryStore store;
  late _Adapter adapter;

  ProviderContainer container({SessionState initial = SessionState.signedOut, PushPlatform? push}) {
    late ProviderContainer c;
    c = ProviderContainer.test(
      overrides: [
        if (push != null) pushPlatformProvider.overrideWithValue(push),
        sessionStoreProvider.overrideWithValue(store),
        initialSessionProvider.overrideWithValue(initial),
        timezoneProvider.overrideWithValue(() async => 'Asia/Kolkata'),
        apiProvider.overrideWith((ref) {
          final client = ApiClient(
            config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
            credentials: store,
            onSessionExpired: () => c.read(sessionControllerProvider.notifier).sessionRefused(),
            adapter: adapter,
          );
          return MeetifyyApi(client);
        }),
      ],
    );
    return c;
  }

  setUp(() {
    store = _MemoryStore();
    adapter = _Adapter((o) => _json(404, {}));
  });

  SessionTokens storedTokens({Duration left = const Duration(hours: 1)}) => SessionTokens(
        accessToken: 'a0',
        accessExpiresAt: DateTime.now().add(left),
        refreshToken: 'r0',
        sessionId: 's0',
      );

  test('login stores tokens and profile, then signs in', () async {
    adapter.handler = (o) => _json(200, _session('a1', 'r1'));
    final c = container();
    await c.read(sessionControllerProvider.notifier).login(identifier: 'sam', password: 'pw');
    expect(c.read(sessionStatusProvider), SessionStatus.signedIn);
    expect(c.read(sessionControllerProvider).user!.shownName, 'Sam');
    expect(store.tokens!.refreshToken, 'r1');
    expect(store.profile!['id'], 'u1');
  });

  test('a failed login leaves the user signed out and throws the server message', () async {
    adapter.handler = (o) => _json(401, {'message': 'Invalid username or password'});
    final c = container();
    await expectLater(
      c.read(sessionControllerProvider.notifier).login(identifier: 'sam', password: 'bad'),
      throwsA(isA<HttpFailure>()),
    );
    expect(c.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(store.tokens, isNull);
  });

  test('logout ends the session even when the server cannot be reached', () async {
    store.tokens = storedTokens();
    store.profile = Map.of(_user);
    adapter.handler = (o) => throw const SocketException('offline');
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user)));
    await c.read(sessionControllerProvider.notifier).logout();
    expect(c.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(store.tokens, isNull);
    expect(store.profile, isNull);
  });

  test('a launch with a good session reads the profile without renewing', () async {
    store.tokens = storedTokens();
    adapter.handler = (o) => _json(200, {'user': {..._user, 'displayName': 'Sam R'}});
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user)));
    await c.read(sessionControllerProvider.notifier).refreshOnLaunch();
    expect(adapter.paths, ['/api/auth/session']);
    expect(c.read(sessionControllerProvider).user!.displayName, 'Sam R');
    expect(store.tokens!.refreshToken, 'r0');
  });

  test('launch refresh replaces the saved profile with the server\'s', () async {
    store.tokens = storedTokens(left: Duration.zero);
    adapter.handler = (o) => _json(200, _session('a1', 'r1', user: {..._user, 'displayName': 'Sam R'}));
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user)));
    await c.read(sessionControllerProvider.notifier).refreshOnLaunch();
    expect(c.read(sessionControllerProvider).user!.displayName, 'Sam R');
    expect(store.profile!['displayName'], 'Sam R');
    expect(adapter.paths, ['/api/auth/session/refresh'], reason: 'the session read is answered from the refresh');
  });

  test('patchProfile keeps a saved profile unconfirmed', () async {
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user), fromCache: true));
    await c.read(sessionControllerProvider.notifier).patchProfile({'displayName': 'Sam R'});
    expect(c.read(sessionControllerProvider).fromCache, isTrue);
    expect(c.read(sessionControllerProvider).user!.displayName, 'Sam R');
  });

  test('refreshProfileIfNotVerified catches up a verification the socket missed', () async {
    final stale = CurrentUser.fromJson({..._user, 'verificationStatus': 'UNVERIFIED'});
    adapter.handler = (o) => _json(200, {'user': {..._user, 'verificationStatus': 'VERIFIED'}});
    final c = container(initial: SessionState.signedIn(stale, fromCache: true));
    await c.read(sessionControllerProvider.notifier).refreshProfileIfNotVerified();
    expect(c.read(sessionControllerProvider).user!.isVerified, isTrue);
    expect(c.read(sessionControllerProvider).fromCache, isFalse);
  });

  test('refreshProfileIfNotVerified does nothing for a verified account, and survives being offline', () async {
    final verified = CurrentUser.fromJson({..._user, 'verificationStatus': 'VERIFIED'});
    final c = container(initial: SessionState.signedIn(verified, fromCache: true));
    await c.read(sessionControllerProvider.notifier).refreshProfileIfNotVerified();
    expect(adapter.paths, isEmpty);

    adapter.handler = (o) => throw const SocketException('offline');
    final stale = CurrentUser.fromJson({..._user, 'verificationStatus': 'UNVERIFIED'});
    final d = container(initial: SessionState.signedIn(stale, fromCache: true));
    await d.read(sessionControllerProvider.notifier).refreshProfileIfNotVerified();
    expect(d.read(sessionControllerProvider).user!.verificationStatus, 'UNVERIFIED');
  });

  test('refreshProfileIfNotVerified never adopts another account\'s profile', () async {
    // The answer can land after a sign-out and a different sign-in.
    final stale = CurrentUser.fromJson({..._user, 'verificationStatus': 'UNVERIFIED'});
    adapter.handler = (o) => _json(200, {
          'user': {..._user, 'id': 'someone-else', 'verificationStatus': 'VERIFIED'},
        });
    final c = container(initial: SessionState.signedIn(stale, fromCache: true));
    await c.read(sessionControllerProvider.notifier).refreshProfileIfNotVerified();
    expect(c.read(sessionControllerProvider).user!.id, stale.id);
    expect(c.read(sessionControllerProvider).user!.verificationStatus, 'UNVERIFIED');
  });

  test('offline at launch keeps the cached account', () async {
    store.tokens = storedTokens();
    adapter.handler = (o) => throw const SocketException('offline');
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user)));
    await c.read(sessionControllerProvider.notifier).refreshOnLaunch();
    expect(c.read(sessionStatusProvider), SessionStatus.signedIn);
    expect(store.tokens, isNotNull);
  });

  test('a refused refresh signs out and clears the device', () async {
    store.tokens = storedTokens();
    store.profile = Map.of(_user);
    adapter.handler = (o) => _json(401, {});
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user)));
    await c.read(sessionControllerProvider.notifier).refreshOnLaunch();
    await Future<void>.delayed(Duration.zero);
    expect(c.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(store.tokens, isNull);
    expect(store.profile, isNull);
  });

  test('a refused refresh while push is running clears the device without a dependency cycle', () async {
    // Push watches the session, so the session reading push on sign-out was a
    // CircularDependencyError that aborted the clean-up half way (debug
    // builds, seen on the I2208 2026-11-25). Push now registers its clean-up.
    store.tokens = storedTokens();
    store.profile = Map.of(_user);
    adapter.handler = (o) => _json(401, {});
    final push = _PushPlatform();
    final c = container(initial: SessionState.signedIn(CurrentUser.fromJson(_user)), push: push);
    c.read(pushControllerProvider);
    final errors = <Object>[];
    await runZonedGuarded(() async {
      await c.read(sessionControllerProvider.notifier).refreshOnLaunch();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }, (e, _) => errors.add(e));
    expect(errors, isEmpty);
    expect(c.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(store.tokens, isNull);
    expect(push.deleted, 1, reason: 'the device token is dropped');
    expect(push.cleared, 1);
  });

  group('what bootstrap reads', () {
    test('tokens and profile: signed in at once', () async {
      store.tokens = storedTokens();
      store.profile = Map.of(_user);
      final state = await readStoredSession(store);
      expect(state.status, SessionStatus.signedIn);
      expect(state.user!.id, 'u1');
    });

    test('tokens without a profile: undecided until the launch refresh', () async {
      store.tokens = storedTokens();
      expect((await readStoredSession(store)).status, SessionStatus.initializing);
    });

    test('no tokens: signed out, and a stale profile is dropped', () async {
      store.profile = Map.of(_user);
      expect((await readStoredSession(store)).status, SessionStatus.signedOut);
      expect(store.profile, isNull);
    });
  });

  test('the config provider must come from bootstrap', () {
    final c = ProviderContainer.test();
    expect(() => c.read(appConfigProvider), throwsA(anything));
  });
}
