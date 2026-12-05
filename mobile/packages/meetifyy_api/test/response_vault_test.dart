import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

/// A vault in memory that records what the client did to it.
class _Vault implements ResponseVault {
  @override
  String? owner = 'u1';

  bool keepsAll = true;
  final answers = <String, Object?>{};
  final log = <String>[];

  @override
  bool keeps(String path, Map<String, Object?>? query) => keepsAll && path.startsWith('/api/kept');

  @override
  Future<Object?> read(String owner, String key) async => answers['$owner|$key'];

  @override
  Object? peek(String owner, String key) => answers['$owner|$key'];

  @override
  void write(String owner, String key, Object? body, {bool force = false}) {
    log.add('write:$owner|$key');
    answers['$owner|$key'] = body;
  }

  @override
  void remove(String owner, String key) {
    log.add('remove:$owner|$key');
    answers.remove('$owner|$key');
  }
}

void main() {
  late _Vault vault;
  late FakeAdapter adapter;
  late ApiClient client;
  var online = true;
  final heard = <String>[];
  var lostChanges = 0;

  ApiClient build() => ApiClient(
        config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/2.0.0 (Linux; Android 14)'),
        credentials: MemoryCredentials(tokens('a1')),
        vault: vault,
        onAnswer: (path, {required saved}) => heard.add('$path:$saved'),
        onConnectionFailure: () => lostChanges++,
        adapter: adapter,
        clock: () => epoch,
      );

  setUp(() {
    online = true;
    heard.clear();
    lostChanges = 0;
    vault = _Vault();
    adapter = FakeAdapter((o) {
      if (!online) {
        throw DioException.connectionError(requestOptions: o, reason: 'offline');
      }
      return jsonResponse(200, {
        'items': [
          {'id': 'a'},
          {'id': 'b'},
        ],
      });
    });
    client = build();
  });

  Future<Map<String, Object?>> get([String path = '/api/kept/list']) => client.get(path, ApiClient.objectBody);

  test('a good answer is kept for the account that asked', () async {
    await get();
    expect(vault.log, ['write:u1|/api/kept/list']);
  });

  test('with no connection the kept answer stands in for it', () async {
    await get();
    online = false;
    final body = await get();
    expect(body['items']! as List, hasLength(2));
  });

  test('the screen is told whether an answer was the server\'s or the saved copy', () async {
    await get();
    online = false;
    await get();
    online = true;
    await get();
    await get('/api/other');
    expect(heard, ['/api/kept/list:false', '/api/kept/list:true', '/api/kept/list:false']);
  });

  test('only a change request that got no answer is reported as a lost connection', () async {
    online = false;
    await expectLater(get(), throwsA(isA<NetworkFailure>()));
    expect(lostChanges, 0, reason: 'a read is not a change');
    await expectLater(client.post('/api/anything', ApiClient.objectBody), throwsA(isA<NetworkFailure>()));
    expect(lostChanges, 1);
    online = true;
    await client.post('/api/anything', ApiClient.objectBody);
    expect(lostChanges, 1);
  });

  test('a server error is never replaced by a kept answer', () async {
    await get();
    adapter.handler = (o) => jsonResponse(500, {'message': 'down'});
    await expectLater(get(), throwsA(isA<HttpFailure>()));
  });

  test('a 401 or 403 is never replaced by a kept answer', () async {
    await get();
    adapter.handler = (o) => jsonResponse(403, {'message': 'no'});
    await expectLater(get(), throwsA(isA<HttpFailure>()));
  });

  test('nothing kept: the connection failure is the answer', () async {
    online = false;
    await expectLater(get(), throwsA(isA<NetworkFailure>()));
  });

  test('a request the vault does not keep is neither written nor served', () async {
    await get('/api/other');
    expect(vault.log, isEmpty);
    online = false;
    await expectLater(get('/api/other'), throwsA(isA<NetworkFailure>()));
  });

  test('nobody signed in: nothing is kept and nothing is served', () async {
    vault.owner = null;
    await get();
    expect(vault.log, isEmpty);
    vault.owner = 'u1';
    await get();
    vault.owner = null;
    online = false;
    await expectLater(get(), throwsA(isA<NetworkFailure>()));
  });

  test("another account never gets the first account's answer", () async {
    await get();
    vault.owner = 'u2';
    online = false;
    await expectLater(get(), throwsA(isA<NetworkFailure>()));
  });

  test('an answer that lands after an account switch is kept for the account that asked', () async {
    adapter.handler = (o) async {
      vault.owner = 'u2';
      return jsonResponse(200, {'items': <Object?>[]});
    };
    await get();
    expect(vault.log, ['write:u1|/api/kept/list']);
  });

  test('deleted content never comes back from a kept answer', () async {
    adapter.handler = (o) => jsonResponse(200, {
          'items': [
            {'id': 'a'},
            {'id': 'b'},
          ],
        });
    await get();
    online = false;
    adapter.handler = (o) => throw DioException.connectionError(requestOptions: o, reason: 'offline');
    await client.delete('/api/posts/a', ApiClient.ignoreBody).then((_) {}, onError: (_) {});
    // The delete failed, so nothing is hidden; a delete that went out is.
    expect(client.gone.contains('a'), isFalse);
    client.gone.add('a');
    final body = await get();
    expect([for (final i in body['items']! as List) (i as Map)['id']], ['b']);
  });

  test('a kept answer that no longer decodes is dropped, and the failure stays a network one', () async {
    await get();
    online = false;
    await expectLater(
      client.get<int>('/api/kept/list', (_) => throw const FormatException('old shape')),
      throwsA(isA<DecodeFailure>()),
    );
    expect(vault.log.last, 'remove:u1|/api/kept/list');
  });

  test('kept() answers from memory, takes out deleted content, and is null for nobody', () async {
    await get();
    client.gone.add('a');
    final items = client.kept('/api/kept/list', (data) => ((data! as Map)['items']! as List).length);
    expect(items, 1);
    vault.owner = null;
    expect(client.kept('/api/kept/list', (data) => 1), isNull);
    expect(client.kept('/api/other', (data) => 1), isNull);
  });

  test('keys are the path and the sorted query', () {
    expect(ResponseVault.keyFor('/api/x', null), '/api/x');
    expect(ResponseVault.keyFor('/api/x', {'b': 2, 'a': 1, 'c': null}), '/api/x?a=1&b=2');
  });
}
