import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/push/push_controller.dart';
import 'package:meetifyy/core/push/push_platform.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

class _Store implements SessionStore {
  @override
  Future<SessionTokens?> read() async => SessionTokens(
        accessToken: 'a',
        refreshToken: 'r',
        sessionId: 's',
        accessExpiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
  @override
  Future<void> save(SessionTokens value) async {}
  @override
  Future<void> clear() async {}
  @override
  Future<Map<String, Object?>?> readProfile() async => null;
  @override
  Future<void> saveProfile(Map<String, Object?> value) async {}
  @override
  Future<void> clearProfile() async {}
}

class _Flags implements LocalFlagsStore {
  @override
  Future<String?> readString(String key) async => null;
  @override
  Future<void> writeString(String key, String value) async {}
  @override
  Future<void> remove(String key) async {}
}

class _Push implements PushPlatform {
  /// Google takes its time with a new token.
  Completer<String?> token = Completer<String?>();
  int deleted = 0;

  @override
  Future<bool> isConfigured() async => true;
  @override
  Future<PushPermissionStatus> getPermissionStatus() async => PushPermissionStatus.granted;
  @override
  Future<PushPermissionStatus> requestPermission() async => PushPermissionStatus.granted;
  @override
  Future<void> ensureChannels() async {}
  @override
  Future<String?> getToken() => token.future;
  @override
  Future<void> deleteToken() async => deleted++;
  @override
  Future<void> clearDelivered() async {}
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

/// Keeps the account's switch, as the server does.
class _Server implements HttpClientAdapter {
  bool enabled = false;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.path}');
    if (o.method == 'PATCH') enabled = (o.data as Map)['enabled'] as bool? ?? enabled;
    final answer = switch (o.path) {
      '/api/push/config' => {'enabled': true, 'android': true, 'web': false},
      '/api/push/preferences' => {'enabled': enabled, 'categories': const <String, Object?>{}},
      _ => {'registered': true, 'removed': true},
    };
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Push push;
  late _Server server;
  late ProviderContainer c;

  setUp(() {
    push = _Push();
    server = _Server();
    final store = _Store();
    c = ProviderContainer.test(
      overrides: [
        pushPlatformProvider.overrideWithValue(push),
        localFlagsProvider.overrideWithValue(_Flags()),
        sessionStoreProvider.overrideWithValue(store),
        initialSessionProvider.overrideWithValue(
          SessionState.signedIn(CurrentUser.fromJson(const {'id': 'u1', 'username': 'sam', 'displayName': 'Sam'})),
        ),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              adapter: server,
            ),
          ),
        ),
      ],
    );
  });

  PushController ctrl() => c.read(pushControllerProvider.notifier);
  bool on() => c.read(pushControllerProvider).preferences.enabled;

  test('the switch turns on at once, and a status read meanwhile does not move it back', () async {
    await ctrl().refreshStatus();
    expect(on(), isFalse);

    final done = ctrl().enablePush();
    await pumpEventQueue();
    expect(on(), isTrue, reason: 'before the device token or the server answered');
    expect(server.enabled, isFalse);

    await ctrl().refreshStatus();
    expect(on(), isTrue, reason: 'the server had not been told yet');

    push.token.complete('device-token');
    expect(await done, isTrue);
    expect(on(), isTrue);
    expect(server.enabled, isTrue);
    expect(server.calls, contains('PUT /api/push/devices'));
  });

  test('a failed turn-on moves the switch back', () async {
    await ctrl().refreshStatus();
    final done = ctrl().enablePush(silent: true);
    push.token.complete(null);
    expect(await done, isFalse);
    expect(on(), isFalse);
    expect(server.enabled, isFalse);
  });

  test('on then off quickly ends off, and the device token is kept for next time', () async {
    await ctrl().refreshStatus();
    final first = ctrl().enablePush();
    await pumpEventQueue();
    final second = ctrl().disablePush();
    expect(on(), isFalse);
    push.token.complete('device-token');
    await first;
    expect(on(), isFalse, reason: 'the late answer to "on" is ignored');
    await second;
    expect(on(), isFalse);
    expect(server.enabled, isFalse);
    expect(server.calls.last, 'POST /api/push/devices/unregister');
    expect(push.deleted, 0);
  });

  test('opening again asks only for the preferences; asking twice at once asks once', () async {
    await ctrl().refreshStatus();
    server.calls.clear();
    await Future.wait([ctrl().refreshStatus(), ctrl().refreshStatus()]);
    expect(server.calls, ['GET /api/push/preferences']);
  });
}
