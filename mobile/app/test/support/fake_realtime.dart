import 'dart:async';

import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

/// The one test double for [RealtimeService]. Feature tests extend it for
/// their own acks and pushes rather than writing a fake of their own.
///
/// It behaves like the real client (packages/meetifyy_realtime,
/// interop_test.dart): a connect comes up on long-polling and is followed by
/// a separate [SocketUpgraded], while [connected] and [connectionChanges]
/// stay true through it. Every hand-written fake used to start on
/// 'websocket' and never upgrade, so no test saw the sequence that left
/// Instant Match on "Reconnecting".
///
/// It starts connected, as the app is for nearly every screen under test;
/// pass `connected: false` to start down.
class FakeRealtime implements RealtimeService {
  FakeRealtime({bool connected = true})
      : _connected = connected,
        _transport = connected ? 'websocket' : null;

  final StreamController<SocketEvent> _events = StreamController<SocketEvent>.broadcast();
  final StreamController<SocketLifecycle> _lifecycle = StreamController<SocketLifecycle>.broadcast();
  final StreamController<bool> _connection = StreamController<bool>.broadcast();

  /// Every `emit`, in order.
  final List<(String, List<Object?>)> emitted = <(String, List<Object?>)>[];

  /// Every `emitWithAck`, in order.
  final List<(String, List<Object?>)> acked = <(String, List<Object?>)>[];

  bool _connected;
  String? _transport;

  @override
  bool get connected => _connected;

  @override
  String? get transport => _transport;

  @override
  Stream<SocketEvent> get events => _events.stream;

  @override
  Stream<SocketLifecycle> get lifecycle => _lifecycle.stream;

  @override
  Stream<bool> get connectionChanges => _connection.stream;

  /// Every [holdInBackground] call, in order.
  final List<bool> holds = <bool>[];

  @override
  void holdInBackground(bool hold) => holds.add(hold);

  @override
  void emit(String event, [List<Object?> args = const []]) {
    emitted.add((event, args));
  }

  @override
  Future<List<Object?>> emitWithAck(
    String event, [
    List<Object?> args = const [],
    Duration? timeout,
  ]) async {
    acked.add((event, args));
    return ack(event, args);
  }

  /// The server's answer to [emitWithAck]; override per feature.
  FutureOr<List<Object?>> ack(String event, List<Object?> args) => const [];

  /// A server event.
  void pushEvent(String name, [List<Object?> args = const []]) {
    _events.add(SocketEvent(name, args));
  }

  // ── the connection, as the real client reports it ──────────────────────

  /// Comes up as the real client does: connected on polling, then upgraded.
  /// With `upgrade: false` it stays on polling (a proxy held the upgrade).
  void connect({bool upgrade = true}) {
    _setConnected(true);
    _transport = 'polling';
    _lifecycle.add(const SocketConnected('polling'));
    if (upgrade) this.upgrade();
  }

  /// The polling → WebSocket upgrade: not a connect or a drop.
  void upgrade() {
    _transport = 'websocket';
    _lifecycle.add(const SocketUpgraded());
  }

  /// The connection drops; the client will redial ([reconnectAttempt]).
  void drop([String reason = 'transport close']) {
    _setConnected(false);
    _transport = null;
    _lifecycle.add(SocketDisconnected(reason));
  }

  /// A redial starting while down; it does not change [connected].
  void reconnectAttempt(int attempt) {
    _lifecycle.add(SocketReconnectAttempt(attempt));
  }

  void _setConnected(bool next) {
    if (next == _connected) return;
    _connected = next;
    _connection.add(next);
  }

  void dispose() {
    unawaited(_events.close());
    unawaited(_lifecycle.close());
    unawaited(_connection.close());
  }
}
