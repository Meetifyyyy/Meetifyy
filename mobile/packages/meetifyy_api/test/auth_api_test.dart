import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MemoryCredentials credentials;
  late MeetifyyApi api;
  var now = epoch;
  var canSign = true;

  const user = {'id': 'u1', 'username': 'sam', 'displayName': 'Sam', 'avatar': 'https://cdn.example.test/a.webp', 'meta': {'x': 1}};

  setUp(() {
    now = epoch;
    canSign = true;
    credentials = MemoryCredentials();
    adapter = FakeAdapter((o) => jsonResponse(404, {}));
    final client = ApiClient(
      config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/2.0.0 (Android)'),
      credentials: credentials,
      adapter: adapter,
      clock: () => now,
      prove: (subject) async => canSign ? 'signed:$subject' : null,
    );
    api = MeetifyyApi(client, clock: () => now);
  });

  test('login stores the session before returning the profile', () async {
    adapter.handler = (o) => jsonResponse(200, sessionBody('a1', 'r1', sessionId: 's9', user: user));
    final profile = await api.auth.login(identifier: 'sam', password: 'pw', timezone: 'Asia/Kolkata');
    final sent = adapter.requests.single;
    expect(sent.path, '/api/auth/login');
    expect(sent.data, {'identifier': 'sam', 'password': 'pw', 'timezone': 'Asia/Kolkata'});
    expect(sent.headers.containsKey('Authorization'), isFalse);
    expect(profile.user.id, 'u1');
    expect(profile.user.shownName, 'Sam');
    expect(profile.user.avatar, 'https://cdn.example.test/a.webp');
    expect(profile.meta, {'x': 1});
    expect(profile.sessionId, 's9');
    expect(credentials.tokens!.refreshToken, 'r1');
    expect(credentials.tokens!.sessionId, 's9');
    expect(credentials.tokens!.accessExpiresAt, epoch.add(const Duration(hours: 1)));
  });

  test('sign-in and renewal are signed by this device', () async {
    adapter.handler = (o) => jsonResponse(200, sessionBody('a1', 'r1', user: user));
    await api.auth.login(identifier: 'sam', password: 'pw');
    await api.auth.adoptSession(refreshToken: 'p1', bearer: 'b1');
    await api.auth.refresh();
    expect(adapter.requests.map((r) => r.headers['x-device-proof']), ['signed:sign-in', 'signed:sign-in', 'signed:r1']);
  });

  test('a device that cannot sign right now stays signed in', () async {
    credentials.tokens = tokens('a0');
    canSign = false;
    adapter.handler = (o) => jsonResponse(428, {'message': 'Device proof required'});
    expect(await api.auth.refresh(), RefreshOutcome.unavailable);
    expect(adapter.requests.single.headers.containsKey('x-device-proof'), isFalse);
    expect(credentials.tokens!.refreshToken, 'r1');
  });

  test('a device that can never sign is asked to sign in again', () async {
    credentials.tokens = tokens('a0');
    canSign = false;
    adapter.handler = (o) => jsonResponse(428, {'message': 'Device proof required'});
    for (var i = 0; i < 3; i++) {
      expect(await api.auth.refresh(), RefreshOutcome.unavailable);
    }
    now = now.add(const Duration(minutes: 2));
    expect(await api.auth.refresh(), RefreshOutcome.expired);
    expect(credentials.tokens, isNull);
  });

  test('a login answered without native tokens stores nothing', () async {
    adapter.handler = (o) => jsonResponse(200, {'user': user, 'csrfToken': 'c'});
    await expectLater(api.auth.login(identifier: 'sam', password: 'pw'), throwsA(isA<DecodeFailure>()));
    expect(credentials.tokens, isNull);
  });

  test('wrong credentials surface as the server says them', () async {
    adapter.handler = (o) => jsonResponse(401, {'message': 'Invalid username or password'});
    await expectLater(
      api.auth.login(identifier: 'sam', password: 'bad'),
      throwsA(isA<HttpFailure>().having((f) => f.message, 'message', 'Invalid username or password')),
    );
    expect(adapter.requests, hasLength(1), reason: 'a public 401 never triggers a refresh');
  });

  test('a launch refresh with profile answers the next session read once', () async {
    credentials.tokens = tokens('a0');
    adapter.handler = (o) => switch (o.path) {
          '/api/auth/session/refresh' => jsonResponse(200, sessionBody('a1', 'r2', user: user)),
          '/api/auth/session' => jsonResponse(200, {'user': {...user, 'displayName': 'From server'}}),
          _ => jsonResponse(404, {}),
        };
    expect(await api.auth.refresh(includeProfile: true), RefreshOutcome.renewed);
    expect(adapter.to('/api/auth/session/refresh').single.data, {'refreshToken': 'r1', 'includeProfile': true});
    expect((await api.auth.session()).user.displayName, 'Sam');
    expect(adapter.to('/api/auth/session'), isEmpty);
    expect((await api.auth.session()).user.displayName, 'From server');
  });

  test('the boot profile expires after 15 s', () async {
    credentials.tokens = tokens('a0');
    adapter.handler = (o) => switch (o.path) {
          '/api/auth/session/refresh' => jsonResponse(200, sessionBody('a1', 'r2', user: user)),
          _ => jsonResponse(200, {'user': user}),
        };
    await api.auth.refresh(includeProfile: true);
    now = now.add(const Duration(seconds: 16));
    await api.auth.session();
    expect(adapter.to('/api/auth/session'), hasLength(1));
  });

  test('logout sends the stored refresh token', () async {
    credentials.tokens = tokens('a1', refresh: 'r7');
    adapter.handler = (o) => jsonResponse(200, {'success': true});
    await api.auth.logout();
    expect(adapter.requests.single.path, '/api/auth/session/logout');
    expect(adapter.requests.single.data, {'refreshToken': 'r7'});
  });

  test('version policy reads both platforms; missing values are null', () async {
    adapter.handler = (o) => jsonResponse(200, {
          'android': {'minimumVersion': '1.1.0', 'latestVersion': '2.0.0', 'updateUrl': null},
          'ios': <String, Object?>{},
        });
    final policy = await api.app.version();
    expect(policy.android.minimumVersion, '1.1.0');
    expect(policy.android.latestVersion, '2.0.0');
    expect(policy.android.updateUrl, isNull);
    expect(policy.ios.minimumVersion, isNull);
  });
}
