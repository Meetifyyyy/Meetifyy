import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MemoryCredentials credentials;
  late int expiredCalls;
  late List<String> forbiddenCodes;
  late ApiClient client;
  var now = epoch;

  ApiClient build() => ApiClient(
        config: ApiConfig(
          baseUrl: Uri.parse('https://api.example.test'),
          userAgent: 'Meetifyy/2.0.0 (Linux; Android 14; I2208)',
        ),
        credentials: credentials,
        onSessionExpired: () => expiredCalls++,
        onForbiddenCode: forbiddenCodes.add,
        adapter: adapter,
        clock: () => now,
      );

  setUp(() {
    now = epoch;
    expiredCalls = 0;
    forbiddenCodes = [];
    credentials = MemoryCredentials(tokens('a1'));
    adapter = FakeAdapter((o) => jsonResponse(200, {'ok': true}));
    client = build();
  });

  Future<Map<String, Object?>> getMe() => client.get('/api/users/me', ApiClient.objectBody);

  test('every request identifies the installed app', () async {
    await getMe();
    final h = adapter.requests.single.headers;
    expect(h['Origin'], 'https://localhost');
    expect(h['User-Agent'], contains('Android'));
    expect(h['Accept'], 'application/json');
  });

  test('a deleted comment never comes back in an older response', () async {
    adapter = FakeAdapter(
      (o) => jsonResponse(200, {
        'comments': [
          {'id': 'a', 'text': 'secret'},
          {'id': 'b', 'text': 'reply', 'parentId': 'a'},
          {'id': 'c', 'text': 'secret'},
          {'id': 'd', 'text': 'kept'},
        ],
      }),
    );
    client = build();
    await client.delete('/api/posts/comments/a', ApiClient.ignoreBody);
    await client.delete('/api/posts/comments/c', ApiClient.ignoreBody);
    final body = await client.get('/api/posts/p', ApiClient.objectBody);
    final comments = (body['comments']! as List).cast<Map<String, Object?>>();
    expect([for (final c in comments) c['id']], ['a', 'b', 'd']);
    expect(comments.first['text'], isNull);
    expect(comments.first['isDeleted'], isTrue);
  });

  test('a deleted community takes its posts with it, and is remembered', () async {
    adapter = FakeAdapter(
      (o) => jsonResponse(200, {
        'posts': [{'id': 'a', 'communityId': 'com'}, {'id': 'b'}],
      }),
    );
    client = build();
    final remembered = <String>[];
    client.gone.onDeletedHere = remembered.add;
    await client.delete('/api/communities/com', ApiClient.ignoreBody);
    // Confessions are never kept on the device.
    await client.delete('/api/confessions/x', ApiClient.ignoreBody);
    expect(remembered, ['com']);
    final body = await client.get('/api/posts', ApiClient.objectBody);
    expect(body['posts'], hasLength(1));
  });

  test('a delete that failed hides nothing', () async {
    adapter = FakeAdapter(
      (o) => o.method == 'DELETE'
          ? jsonResponse(500, {'message': 'x'})
          : jsonResponse(200, {'posts': [{'id': 'a'}]}),
    );
    client = build();
    await expectLater(
      client.delete('/api/posts/a', ApiClient.ignoreBody),
      throwsA(isA<HttpFailure>()),
    );
    final body = await client.get('/api/posts', ApiClient.objectBody);
    expect(body['posts'], hasLength(1));
  });

  test('a session call carries the bearer and the session id', () async {
    await getMe();
    final h = adapter.requests.single.headers;
    expect(h['Authorization'], 'Bearer a1');
    expect(h['x-session-id'], 's1');
  });

  test('public calls carry no credentials; an explicit bearer replaces the session', () async {
    await client.get('/api/app/version', ApiClient.objectBody, flags: const RequestFlags(public: true));
    expect(adapter.requests.last.headers.containsKey('Authorization'), isFalse);
    await client.post('/api/users/me', ApiClient.objectBody, flags: const RequestFlags(bearer: 'handover'));
    expect(adapter.requests.last.headers['Authorization'], 'Bearer handover');
    expect(adapter.requests.last.headers.containsKey('x-session-id'), isFalse);
  });

  test('401 → one refresh (body token) → stored → one retry with the new token', () async {
    adapter.handler = (o) {
      if (o.path == '/api/auth/session/refresh') return jsonResponse(200, sessionBody('a2', 'r2'));
      return o.headers['Authorization'] == 'Bearer a2' ? jsonResponse(200, {'me': 1}) : jsonResponse(401, {'message': 'expired'});
    };
    expect(await getMe(), {'me': 1});
    final refresh = adapter.to('/api/auth/session/refresh').single;
    expect(refresh.data, {'refreshToken': 'r1'});
    expect(refresh.headers['Origin'], 'https://localhost');
    expect(credentials.log, ['save:a2']);
    expect(credentials.tokens!.refreshToken, 'r2');
    expect(adapter.to('/api/users/me').last.headers['x-session-id'], 's2');
  });

  test('concurrent 401s share one rotation', () async {
    final gate = Completer<void>();
    adapter.handler = (o) async {
      if (o.path == '/api/auth/session/refresh') {
        await gate.future;
        return jsonResponse(200, sessionBody('a2', 'r2'));
      }
      return o.headers['Authorization'] == 'Bearer a2' ? jsonResponse(200, {'ok': 1}) : jsonResponse(401, {});
    };
    final calls = [getMe(), getMe(), getMe()];
    await Future<void>.delayed(const Duration(milliseconds: 10));
    gate.complete();
    await Future.wait(calls);
    expect(adapter.to('/api/auth/session/refresh'), hasLength(1));
  });

  test('a refused refresh ends the session: cleared, app told once, caller gets the 401', () async {
    adapter.handler = (o) => o.path == '/api/auth/session/refresh' ? jsonResponse(401, {}) : jsonResponse(401, {});
    await expectLater(getMe(), throwsA(isA<HttpFailure>().having((f) => f.status, 'status', 401)));
    expect(credentials.tokens, isNull);
    expect(expiredCalls, 1);
    expect(adapter.to('/api/users/me'), hasLength(1), reason: 'no retry after an expired refresh');
  });

  test('a session still refused after a renewal signs out; any other 401 does not', () async {
    var code = 'SESSION_ENDED';
    adapter.handler = (o) => o.path == '/api/auth/session/refresh'
        ? jsonResponse(200, sessionBody('a2', 'r2'))
        : jsonResponse(401, {'message': 'no', 'code': code});
    code = 'WRONG_PASSWORD';
    await expectLater(getMe(), throwsA(isA<HttpFailure>()));
    expect(credentials.tokens, isNotNull);
    code = 'SESSION_ENDED';
    await expectLater(getMe(), throwsA(isA<HttpFailure>()));
    expect(credentials.tokens, isNull);
  });

  test('an unreachable refresh keeps the session (offline is not signed out)', () async {
    adapter.handler = (o) {
      if (o.path == '/api/auth/session/refresh') throw const SocketException('offline');
      return jsonResponse(401, {});
    };
    await expectLater(getMe(), throwsA(isA<HttpFailure>()));
    expect(credentials.tokens!.accessToken, 'a1');
    expect(expiredCalls, 0);
  });

  test('a known-expired access token is refreshed before sending', () async {
    credentials.tokens = tokens('a1', life: const Duration(seconds: 10));
    adapter.handler = (o) => o.path == '/api/auth/session/refresh'
        ? jsonResponse(200, sessionBody('a2', 'r2'))
        : jsonResponse(200, {'ok': 1});
    await getMe();
    expect(adapter.requests.map((r) => r.path), ['/api/auth/session/refresh', '/api/users/me']);
    expect(adapter.requests.last.headers['Authorization'], 'Bearer a2');
  });

  test('if that refresh is refused, the call fails without going out', () async {
    credentials.tokens = tokens('a1', life: Duration.zero);
    adapter.handler = (o) => jsonResponse(401, {});
    await expectLater(getMe(), throwsA(isA<SessionExpiredFailure>()));
    expect(adapter.to('/api/users/me'), isEmpty);
  });

  group('failures', () {
    test('403 codes reach the gates and the failure', () async {
      adapter.handler = (o) => jsonResponse(403, {'message': 'Accept the new terms', 'code': 'LEGAL_CONSENT_REQUIRED'});
      await expectLater(getMe(), throwsA(isA<HttpFailure>().having((f) => f.code, 'code', 'LEGAL_CONSENT_REQUIRED')));
      expect(forbiddenCodes, ['LEGAL_CONSENT_REQUIRED']);
    });

    test('429 reads Retry-After; validation lists read their first message', () async {
      adapter.handler = (o) => jsonResponse(429, {'message': 'Slow down'}, headers: {'retry-after': ['7']});
      await expectLater(
        getMe(),
        throwsA(isA<HttpFailure>()
            .having((f) => f.code, 'code', 'rate_limited')
            .having((f) => f.retryAfter, 'retryAfter', const Duration(seconds: 7))),
      );
      adapter.handler = (o) => jsonResponse(400, {'message': ['identifier should not be empty', 'x']});
      await expectLater(getMe(), throwsA(isA<HttpFailure>().having((f) => f.message, 'message', 'identifier should not be empty')));
    });

    test('no connection is a network failure; a deadline is a timeout', () async {
      adapter.handler = (o) => throw const SocketException('no route');
      await expectLater(getMe(), throwsA(isA<NetworkFailure>()));
      adapter.handler = (o) => throw DioException.receiveTimeout(timeout: const Duration(seconds: 1), requestOptions: o);
      await expectLater(getMe(), throwsA(isA<TimeoutFailure>()));
    });

    test('a body of the wrong shape is a decode failure', () async {
      adapter.handler = (o) => jsonResponse(200, [1, 2]);
      await expectLater(getMe(), throwsA(isA<DecodeFailure>()));
    });
  });

  group('idempotency', () {
    final uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

    test('keys are UUID v4', () {
      for (var i = 0; i < 50; i++) {
        expect(newIdempotencyKey(), matches(uuid));
      }
    });

    test('flagged creates always carry a key, and keep it across the refresh retry', () async {
      await client.post('/api/posts', ApiClient.objectBody);
      expect(adapter.requests.last.headers.containsKey('Idempotency-Key'), isFalse);

      adapter.handler = (o) {
        if (o.path == '/api/auth/session/refresh') return jsonResponse(200, sessionBody('a2', 'r2'));
        return o.headers['Authorization'] == 'Bearer a2' ? jsonResponse(200, {'ok': 1}) : jsonResponse(401, {});
      };
      await client.post('/api/posts', ApiClient.objectBody, flags: const RequestFlags(idempotent: true));
      final posts = adapter.to('/api/posts').skip(1).toList();
      expect(posts, hasLength(2));
      expect(posts.first.headers['Idempotency-Key'], matches(uuid));
      expect(posts.last.headers['Idempotency-Key'], posts.first.headers['Idempotency-Key']);
    });

    test('an explicit key is sent as given, and is never dropped for want of the flag', () async {
      await client.post('/api/support/requests/mine', ApiClient.objectBody,
          flags: const RequestFlags(idempotencyKey: 'support-key-123'));
      expect(adapter.requests.last.headers['Idempotency-Key'], 'support-key-123');
    });

    test('a submission key stays while the payload is unchanged and renews when it changes', () {
      final key = SubmissionKey();
      final first = key.keyFor({'body': 'hello', 'mediaKeys': <String>[]});
      expect(first, matches(uuid));
      expect(key.keyFor({'body': 'hello', 'mediaKeys': <String>[]}), first);
      final edited = key.keyFor({'body': 'hello!', 'mediaKeys': <String>[]});
      expect(edited, isNot(first));
      expect(key.keyFor({'body': 'hello!', 'mediaKeys': <String>[]}), edited);
      key.done();
      expect(key.keyFor({'body': 'hello!', 'mediaKeys': <String>[]}), isNot(edited));
    });
  });
}
