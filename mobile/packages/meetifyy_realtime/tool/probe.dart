// Probes a Meetifyy API's realtime endpoint without signing in: the client
// connects with a token the server will refuse, so it shows whether the
// long-polling handshake works, whether the WebSocket upgrade completes on
// this network, and that the server's refusal arrives as a server disconnect.
// Sends no credentials of any kind.
//
//   dart run tool/probe.dart https://dev-api.example
import 'dart:async';
import 'dart:io';

import 'package:meetifyy_realtime/meetifyy_realtime.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/probe.dart <api origin>');
    exitCode = 64;
    return;
  }
  final base = Uri.parse(args.single);
  const headers = {'Origin': 'https://localhost', 'User-Agent': 'Meetifyy/probe (Linux; Android)'};
  final clock = Stopwatch()..start();
  String at() => '${clock.elapsedMilliseconds.toString().padLeft(5)} ms';

  // 1. Engine.IO only: the handshake and the upgrade, no namespace connect.
  stdout.writeln('probing ${base.origin}');
  final engine = EngineSocket(base: base, headers: headers);
  final upgraded = Completer<bool>();
  engine.onUpgrade = () => upgraded.complete(true);
  engine.onUpgradeError = (error) {
    stdout.writeln('${at()}  upgrade failed: $error');
    if (!upgraded.isCompleted) upgraded.complete(false);
  };
  try {
    await engine.open().timeout(const Duration(seconds: 8));
    stdout.writeln('${at()}  long-polling handshake ok (sid received)');
    final ok = await upgraded.future.timeout(const Duration(seconds: 12), onTimeout: () => false);
    stdout.writeln('${at()}  ${ok ? 'upgraded to WebSocket' : 'stayed on long-polling'}');
  } on Object catch (error) {
    stdout.writeln('${at()}  handshake failed: $error');
  } finally {
    engine.close();
  }

  // 2. The namespace connect with a token the server must refuse.
  final client = SocketClient(
    base: base,
    headers: headers,
    // Deliberately not a token: the server must refuse it.
    auth: () => {'token': 'probe-without-credentials'},
    reconnectionAttempts: 0,
    engineFactory: () {
      final engine = EngineSocket(base: base, headers: headers);
      engine.onUpgradeError = (error) => stdout.writeln('${at()}  upgrade failed, staying on polling: $error');
      return engine;
    },
  );
  final done = Completer<void>();
  client.lifecycle.listen((event) {
    switch (event) {
      case SocketConnected(:final transport):
        stdout.writeln('${at()}  namespace connected on $transport');
      case SocketUpgraded():
        stdout.writeln('${at()}  upgraded to WebSocket');
      case SocketDisconnected(:final reason):
        stdout.writeln('${at()}  disconnected: $reason (transport ${client.transport ?? 'closed'})');
        if (!done.isCompleted) done.complete();
      case SocketConnectError(:final error):
        stdout.writeln('${at()}  connect error: $error');
        if (!done.isCompleted) done.complete();
      case SocketReconnectAttempt():
      case SocketReconnectFailed():
        break;
    }
  });
  client.connect();
  await done.future.timeout(const Duration(seconds: 20), onTimeout: () => stdout.writeln('${at()}  no answer in 20 s'));
  await client.dispose();
}
