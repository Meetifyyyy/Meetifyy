@Tags(['interop'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meetifyy_realtime/meetifyy_realtime.dart';
import 'package:test/test.dart';

/// The real Socket.IO server the backend runs (its own socket.io from
/// backend/node_modules), started per test by test/support/server.mjs.
class _Server {
  _Server(this.process, this.port);

  final Process process;
  final int port;

  Uri get base => Uri.parse('http://127.0.0.1:$port');
}

final _socketIoInstalled = File('../../../backend/node_modules/socket.io/package.json').existsSync();

bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Future<_Server> _start([List<String> flags = const []]) async {
  final process = await Process.start('node', ['test/support/server.mjs', ...flags]);
  unawaited(process.stderr.drain<void>());
  final line = await process.stdout.transform(utf8.decoder).transform(const LineSplitter()).first.timeout(
        const Duration(seconds: 15),
      );
  final port = (jsonDecode(line) as Map<String, Object?>)['port']! as int;
  addTearDown(process.kill);
  return _Server(process, port);
}

const _identity = {'Origin': 'https://localhost', 'User-Agent': 'Meetifyy/test (Linux; Android)'};

SocketClient _client(
  Uri base, {
  String token = 'good',
  void Function()? onAuth,
  Duration probeTimeout = const Duration(seconds: 10),
  int attempts = 15,
}) {
  final client = SocketClient(
    base: base,
    headers: _identity,
    auth: () {
      onAuth?.call();
      return {'token': token, 'deviceId': 'device-1', 'sessionId': null};
    },
    reconnectionAttempts: attempts,
    reconnectionDelay: const Duration(milliseconds: 50),
    reconnectionDelayMax: const Duration(milliseconds: 200),
    engineFactory: () => EngineSocket(base: base, headers: _identity, probeTimeout: probeTimeout),
  );
  addTearDown(client.dispose);
  return client;
}

Future<T> _next<T extends SocketLifecycle>(SocketClient client, {Duration within = const Duration(seconds: 10)}) =>
    client.lifecycle.where((e) => e is T).cast<T>().first.timeout(within);

void main() {
  final skip = !_socketIoInstalled
      ? 'backend/node_modules/socket.io is not installed'
      : !_hasNode()
          ? 'node is not available'
          : null;

  group('against the real Socket.IO server', skip: skip, () {
    test('connects on long-polling, then upgrades to WebSocket; acks on both', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      final upgraded = _next<SocketUpgraded>(client);
      client.connect();
      expect((await connected).transport, 'polling');
      final first = await client.emitWithAck('echo', ['hi'], const Duration(seconds: 5));
      expect((first.first! as Map)['echo'], 'hi');
      await upgraded;
      expect(client.transport, 'websocket');
      final second = await client.emitWithAck('echo', ['again'], const Duration(seconds: 5));
      expect(second.first, {'echo': 'again', 'transport': 'websocket'});
    });

    test('sends the auth object and the native identity headers', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      final who = (await client.emitWithAck('whoami', const [], const Duration(seconds: 5))).first! as Map;
      expect(who['auth'], {'token': 'good', 'deviceId': 'device-1'}, reason: 'null values left out');
      expect(who['origin'], 'https://localhost');
      expect(who['userAgent'], 'Meetifyy/test (Linux; Android)');
    });

    test('a WebSocket upgrade held by a middlebox leaves the connection on polling', () async {
      final server = await _start(['--hang-upgrade']);
      final client = _client(server.base, probeTimeout: const Duration(milliseconds: 800));
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(client.transport, 'polling');
      expect(client.connected, isTrue);
      final ack = await client.emitWithAck('echo', ['still here'], const Duration(seconds: 5));
      expect(ack.first, {'echo': 'still here', 'transport': 'polling'});
    });

    test('a refused upgrade leaves the connection on polling', () async {
      final server = await _start(['--reject-upgrade']);
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final ack = await client.emitWithAck('echo', ['ok'], const Duration(seconds: 5));
      expect(ack.first, {'echo': 'ok', 'transport': 'polling'});
    });

    test('a handshake the server refuses is not redialled', () async {
      final server = await _start();
      final client = _client(server.base, token: 'bad');
      final attempts = <SocketLifecycle>[];
      client.lifecycle.listen(attempts.add);
      final disconnected = _next<SocketDisconnected>(client);
      client.connect();
      final reason = (await disconnected).reason;
      expect(reason, 'io server disconnect');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(attempts.whereType<SocketReconnectAttempt>(), isEmpty);
      expect(client.active, isFalse);
      expect(client.status, SocketStatus.disconnected);
    });

    test('a server-side disconnect is not redialled', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      final disconnected = _next<SocketDisconnected>(client);
      client.emit('kick');
      final event = await disconnected;
      expect((event.reason, event.willReconnect), ('io server disconnect', false));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(client.status, SocketStatus.disconnected);
    });

    test('a dropped connection reconnects, presenting fresh credentials', () async {
      final server = await _start();
      var authCalls = 0;
      final client = _client(server.base, onAuth: () => authCalls++);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      expect(authCalls, 1);
      final dropped = _next<SocketDisconnected>(client);
      final reconnected = client.lifecycle.where((e) => e is SocketConnected).skip(0).first.timeout(const Duration(seconds: 10));
      client.emit('drop');
      final event = await dropped;
      expect(event.willReconnect, isTrue);
      await reconnected;
      expect(authCalls, 2);
      final ack = await client.emitWithAck('echo', ['back'], const Duration(seconds: 5));
      expect((ack.first! as Map)['echo'], 'back');
    });

    test('connectionChanges reports connect and drop, never the upgrade', () async {
      final server = await _start();
      final client = _client(server.base);
      final changes = <bool>[];
      final sub = client.connectionChanges.listen(changes.add);
      addTearDown(sub.cancel);
      final lifecycle = <SocketLifecycle>[];
      final lifeSub = client.lifecycle.listen(lifecycle.add);
      addTearDown(lifeSub.cancel);

      final upgraded = _next<SocketUpgraded>(client);
      client.connect();
      await upgraded;
      // The real order: connected on polling, then the upgrade.
      expect(lifecycle.whereType<SocketConnected>().single.transport, 'polling');
      expect(changes, [true]);
      expect(client.connected, isTrue);

      final reconnected = client.lifecycle.where((e) => e is SocketConnected).first.timeout(const Duration(seconds: 10));
      client.emit('drop');
      await reconnected;
      await Future<void>.delayed(Duration.zero);
      expect(changes, [true, false, true]);
    });

    test('events from the server arrive in order', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      final received = client.events.where((e) => e.name == 'news').take(5).map((e) => (e.data! as Map)['n']).toList();
      client.emit('news-please', [5]);
      expect(await received.timeout(const Duration(seconds: 5)), [0, 1, 2, 3, 4]);
    });

    test('events emitted before connecting go out once connected', () async {
      final server = await _start();
      final client = _client(server.base);
      final early = client.emitWithAck('echo', ['early'], const Duration(seconds: 10));
      client.connect();
      expect(((await early).first! as Map)['echo'], 'early');
    });

    test('an unanswered ack times out', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      await expectLater(
        client.emitWithAck('silent', const [], const Duration(milliseconds: 300)),
        throwsA(isA<SocketAckFailure>()),
      );
    });

    test('an ack still owed when the connection drops fails at once', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      final owed = client.emitWithAck('silent');
      client.emit('drop');
      await expectLater(owed.timeout(const Duration(seconds: 5)), throwsA(isA<SocketAckFailure>()));
    });

    test('the heartbeat keeps a quiet connection alive', () async {
      final server = await _start(['--ping-interval', '200', '--ping-timeout', '200']);
      final client = _client(server.base);
      final events = <SocketLifecycle>[];
      client.lifecycle.listen(events.add);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(events.whereType<SocketDisconnected>(), isEmpty);
      expect(client.connected, isTrue);
    });

    test('gives up after its attempts; connect() starts again', () async {
      // A port nothing listens on.
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final dead = Uri.parse('http://127.0.0.1:${probe.port}');
      await probe.close();
      final server = await _start();
      var target = dead;
      final client = SocketClient(
        base: dead,
        auth: () => {'token': 'good'},
        reconnectionAttempts: 2,
        reconnectionDelay: const Duration(milliseconds: 20),
        reconnectionDelayMax: const Duration(milliseconds: 40),
        engineFactory: () => EngineSocket(base: target, headers: _identity),
      );
      addTearDown(client.dispose);
      final failed = _next<SocketReconnectFailed>(client);
      client.connect();
      await failed;
      expect(client.gaveUp, isTrue);
      target = server.base;
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      expect(client.gaveUp, isFalse);
    });

    test('disconnect() closes and stays closed', () async {
      final server = await _start();
      final client = _client(server.base);
      final connected = _next<SocketConnected>(client);
      client.connect();
      await connected;
      final events = <SocketLifecycle>[];
      client.lifecycle.listen(events.add);
      client.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(events.whereType<SocketDisconnected>().single.reason, 'io client disconnect');
      expect(events.whereType<SocketReconnectAttempt>(), isEmpty);
      expect(client.status, SocketStatus.disconnected);
    });
  });
}
