import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'backoff.dart';
import 'engine_socket.dart';
import 'socket_packet.dart';

/// The credentials sent with every connect, read afresh each time (a token
/// refreshed between reconnects is the one presented). Null values are left
/// out, as `JSON.stringify` drops `undefined`.
typedef SocketAuth = FutureOr<Map<String, Object?>> Function();

/// Builds the Engine.IO connection for one attempt (replaceable in tests).
typedef EngineFactory = EngineSocket Function();

enum SocketStatus { disconnected, connecting, connected }

/// What happened to the connection.
@immutable
sealed class SocketLifecycle {
  const SocketLifecycle();
}

/// Connected (again); the app runs its catch-up sync on every one.
final class SocketConnected extends SocketLifecycle {
  const SocketConnected(this.transport);

  final String transport;
}

/// The connection ended. [reason] is socket.io-client's: "io server
/// disconnect" and "io client disconnect" are not redialled; "ping timeout",
/// "transport close" and "transport error" are.
final class SocketDisconnected extends SocketLifecycle {
  const SocketDisconnected(this.reason);

  final String reason;

  bool get willReconnect => reason != 'io server disconnect' && reason != 'io client disconnect';
}

/// A connection attempt failed (handshake, timeout) or the server refused the
/// namespace connect (CONNECT_ERROR, not redialled).
final class SocketConnectError extends SocketLifecycle {
  const SocketConnectError(this.error);

  final Object error;
}

/// The n-th reconnection attempt is starting.
final class SocketReconnectAttempt extends SocketLifecycle {
  const SocketReconnectAttempt(this.attempt);

  final int attempt;
}

/// Every reconnection attempt failed; nothing more is tried until [SocketClient.connect].
final class SocketReconnectFailed extends SocketLifecycle {
  const SocketReconnectFailed();
}

/// The connection moved from long-polling to WebSocket.
final class SocketUpgraded extends SocketLifecycle {
  const SocketUpgraded();
}

/// One event from the server.
@immutable
class SocketEvent {
  const SocketEvent(this.name, this.args);

  final String name;
  final List<Object?> args;

  /// The first argument, the payload of every Meetifyy event.
  Object? get data => args.isEmpty ? null : args.first;

  @override
  String toString() => 'SocketEvent($name, $args)';
}

/// An emitted event's acknowledgement did not come: the connection dropped
/// after it was sent, or [SocketClient.emitWithAck]'s timeout passed.
class SocketAckFailure implements Exception {
  const SocketAckFailure(this.message);

  final String message;

  @override
  String toString() => 'SocketAckFailure: $message';
}

/// A Socket.IO client for the default namespace: socket.io-client's Manager
/// and Socket in one, with its connection options as the Meetifyy app sets
/// them (shared/stores/useGlobalSocketStore.js): long-polling first with the
/// WebSocket upgrade, an 8 s handshake timeout, 15 reconnection attempts
/// 1–10 s apart (±50 %), auth read on every connect.
///
/// Events emitted while not connected wait in a buffer and go out on the next
/// connect. After [reconnectionAttempts] failures it stops
/// ([SocketReconnectFailed], [gaveUp]); [connect] starts again. A disconnect
/// the server sent is not redialled.
class SocketClient {
  SocketClient({
    required this.base,
    required this.auth,
    this.path = '/socket.io/',
    this.headers = const {},
    this.timeout = const Duration(seconds: 8),
    this.reconnectionAttempts = 15,
    Duration reconnectionDelay = const Duration(seconds: 1),
    Duration reconnectionDelayMax = const Duration(seconds: 10),
    double randomizationFactor = 0.5,
    this.upgrade = true,
    EngineFactory? engineFactory,
    math.Random? random,
  }) : _backoff = Backoff(min: reconnectionDelay, max: reconnectionDelayMax, jitter: randomizationFactor, random: random) {
    _engineFactory = engineFactory ?? () => EngineSocket(base: base, path: path, headers: headers, upgrade: upgrade);
  }

  final Uri base;
  final String path;
  final Map<String, String> headers;
  final SocketAuth auth;
  final Duration timeout;
  final int reconnectionAttempts;
  final bool upgrade;
  final Backoff _backoff;
  late final EngineFactory _engineFactory;

  // Asynchronous delivery (in order): a listener that reacts by calling back
  // into the client (disconnect on an event) must not re-enter the dispatch.
  final _events = StreamController<SocketEvent>.broadcast();
  final _lifecycle = StreamController<SocketLifecycle>.broadcast();

  /// Every event from the server, in order.
  Stream<SocketEvent> get events => _events.stream;

  /// Connects, disconnects, attempts and failures.
  Stream<SocketLifecycle> get lifecycle => _lifecycle.stream;

  final _connection = StreamController<bool>.broadcast();

  /// [connected] each time it changes, and only then. A transport upgrade, a
  /// reconnection attempt, or an attempt that fails while already down is
  /// not a change. Anything that shows "connected" or "reconnecting" reads
  /// this (or [connected]) rather than working it out from [lifecycle]
  /// events: Instant Match once did, and showed "Reconnecting" after every
  /// polling → WebSocket upgrade.
  Stream<bool> get connectionChanges => _connection.stream;

  SocketStatus _status = SocketStatus.disconnected;
  SocketStatus get status => _status;
  bool get connected => _status == SocketStatus.connected;

  /// The one place [_status] changes.
  void _setStatus(SocketStatus next) {
    final was = connected;
    _status = next;
    if (connected != was && !_connection.isClosed) _connection.add(connected);
  }

  /// Will connect, or reconnect after a drop, without being asked again.
  bool get active => !_skipReconnect;

  /// The reconnection attempts ran out; only [connect] tries again.
  bool get gaveUp => _gaveUp;

  /// 'polling' or 'websocket' while connected.
  String? get transport => _engine?.transport;

  /// The Socket.IO session id of the current connection.
  String? get id => _id;

  EngineSocket? _engine;
  String? _id;
  bool _skipReconnect = true;
  bool _reconnecting = false;
  bool _gaveUp = false;
  Timer? _reconnectTimer;
  Timer? _openTimer;
  int _attempt = 0;
  bool _disposed = false;

  int _nextAckId = 0;
  final Map<int, _PendingAck> _acks = {};
  final List<SocketPacket> _sendBuffer = [];

  /// Starts connecting (also after [gaveUp], or after the server closed the
  /// connection). Does nothing while connected or connecting.
  void connect() {
    if (_disposed || _status != SocketStatus.disconnected || _reconnecting) return;
    _skipReconnect = false;
    _gaveUp = false;
    _backoff.reset();
    _open(onResult: null);
  }

  /// Disconnects and stays disconnected until [connect].
  void disconnect() {
    final wasConnected = connected;
    _skipReconnect = true;
    _reconnecting = false;
    _reconnectTimer?.cancel();
    _openTimer?.cancel();
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      if (wasConnected) engine.send(const SocketPacket(SocketPacketType.disconnect).encode());
      engine
        ..onClose = null
        ..onMessage = null
        ..close();
    }
    _setStatus(SocketStatus.disconnected);
    _id = null;
    if (wasConnected) _onDisconnected('io client disconnect');
  }

  /// Disconnects for good and closes the streams.
  Future<void> dispose() async {
    disconnect();
    _disposed = true;
    _failAcks(includeBuffered: true);
    await _events.close();
    await _lifecycle.close();
    await _connection.close();
  }

  /// Sends an event now when connected, else after the next connect.
  void emit(String event, [List<Object?> args = const []]) {
    _send(SocketPacket(SocketPacketType.event, data: [event, ...args]));
  }

  /// Sends an event and waits for the server's acknowledgement (its argument
  /// list). Fails with [SocketAckFailure] after [timeout], or when the
  /// connection drops after the event was sent; an event still waiting in the
  /// buffer keeps waiting for the next connect.
  Future<List<Object?>> emitWithAck(String event, [List<Object?> args = const [], Duration? timeout]) {
    final id = _nextAckId++;
    final pending = _PendingAck(Completer<List<Object?>>());
    _acks[id] = pending;
    if (timeout != null) {
      pending.timer = Timer(timeout, () {
        _acks.remove(id);
        _sendBuffer.removeWhere((p) => p.id == id);
        if (!pending.completer.isCompleted) {
          pending.completer.completeError(const SocketAckFailure('operation has timed out'));
        }
      });
    }
    _send(SocketPacket(SocketPacketType.event, id: id, data: [event, ...args]));
    return pending.completer.future;
  }

  void _send(SocketPacket packet) {
    final engine = _engine;
    if (connected && engine != null && !engine.pingExpired) {
      engine.send(packet.encode());
    } else {
      _sendBuffer.add(packet);
    }
  }

  // ── connecting ──────────────────────────────────────────────────────────

  /// One attempt: the Engine.IO handshake within [timeout], then the
  /// namespace connect with fresh credentials.
  void _open({required void Function(Object? error)? onResult}) {
    _setStatus(SocketStatus.connecting);
    final engine = _engine = _engineFactory();
    var settled = false;
    void fail(Object error) {
      if (settled) return;
      settled = true;
      _openTimer?.cancel();
      engine
        ..onClose = null
        ..onMessage = null
        ..close();
      if (!identical(_engine, engine)) return;
      _engine = null;
      _setStatus(SocketStatus.disconnected);
      _lifecycle.add(SocketConnectError(error));
      if (onResult != null) {
        onResult(error);
      } else if (!_reconnecting && !_skipReconnect && _backoff.attempts == 0) {
        _reconnect();
      }
    }

    engine.onMessage = (data) => _onMessage(engine, data);
    engine.onClose = (reason) {
      if (!settled) {
        fail(SocketException('Connection closed: $reason'));
      } else {
        _onEngineClose(engine, reason);
      }
    };
    engine.onUpgrade = () {
      if (identical(_engine, engine)) _lifecycle.add(const SocketUpgraded());
    };
    _openTimer = Timer(timeout, () => fail(TimeoutException('Connection timed out', timeout)));
    unawaited(
      engine.open().then(
        (_) async {
          if (settled) return;
          settled = true;
          _openTimer?.cancel();
          onResult?.call(null);
          await _sendConnect(engine);
        },
        onError: fail,
      ),
    );
  }

  Future<void> _sendConnect(EngineSocket engine) async {
    Map<String, Object?> credentials;
    try {
      credentials = await auth();
    } on Object catch (error) {
      _lifecycle.add(SocketConnectError(error));
      credentials = const {};
    }
    if (!identical(_engine, engine) || engine.state != EngineState.open) return;
    final data = {
      for (final entry in credentials.entries)
        if (entry.value != null) entry.key: entry.value,
    };
    engine.send(SocketPacket(SocketPacketType.connect, data: data).encode());
  }

  void _reconnect() {
    if (_reconnecting || _skipReconnect || _disposed) return;
    if (_backoff.attempts >= reconnectionAttempts) {
      _backoff.reset();
      _reconnecting = false;
      _gaveUp = true;
      _lifecycle.add(const SocketReconnectFailed());
      return;
    }
    final delay = _backoff.next();
    _attempt = _backoff.attempts;
    _reconnecting = true;
    _setStatus(SocketStatus.connecting);
    _reconnectTimer = Timer(delay, () {
      if (_skipReconnect) return;
      _lifecycle.add(SocketReconnectAttempt(_attempt));
      if (_skipReconnect) return;
      _open(
        onResult: (error) {
          if (error != null) {
            _reconnecting = false;
            _reconnect();
          } else {
            _reconnecting = false;
            _backoff.reset();
          }
        },
      );
    });
  }

  // ── packets ─────────────────────────────────────────────────────────────

  void _onMessage(EngineSocket engine, String data) {
    if (!identical(_engine, engine)) return;
    final SocketPacket packet;
    try {
      packet = SocketPacket.decode(data);
    } on FormatException {
      return;
    }
    if (packet.namespace != '/') return;
    switch (packet.type) {
      case SocketPacketType.connect:
        final payload = packet.data;
        _id = payload is Map && payload['sid'] is String ? payload['sid'] as String : null;
        _setStatus(SocketStatus.connected);
        _gaveUp = false;
        _lifecycle.add(SocketConnected(engine.transport));
        _flushBuffer(engine);
      case SocketPacketType.event:
        final list = packet.data! as List;
        final name = list.first as String;
        final args = list.sublist(1);
        if (_events.hasListener) _events.add(SocketEvent(name, List.unmodifiable(args)));
      case SocketPacketType.ack:
        final pending = _acks.remove(packet.id);
        if (pending != null) {
          pending.timer?.cancel();
          if (!pending.completer.isCompleted) {
            pending.completer.complete(List.unmodifiable(packet.data! as List));
          }
        }
      case SocketPacketType.disconnect:
        _onServerDisconnect(engine);
      case SocketPacketType.connectError:
        _skipReconnect = true;
        _lifecycle.add(SocketConnectError(SocketException('Connection refused: ${packet.data}')));
        _closeEngine(engine);
        _setStatus(SocketStatus.disconnected);
      case SocketPacketType.binaryEvent:
      case SocketPacketType.binaryAck:
        break;
    }
  }

  void _flushBuffer(EngineSocket engine) {
    final pending = List.of(_sendBuffer);
    _sendBuffer.clear();
    for (final packet in pending) {
      engine.send(packet.encode());
    }
  }

  void _onServerDisconnect(EngineSocket engine) {
    _skipReconnect = true;
    _closeEngine(engine);
    _setStatus(SocketStatus.disconnected);
    _id = null;
    _onDisconnected('io server disconnect');
  }

  void _onEngineClose(EngineSocket engine, String reason) {
    if (!identical(_engine, engine)) return;
    final wasConnected = connected;
    _engine = null;
    _setStatus(SocketStatus.disconnected);
    _id = null;
    if (wasConnected) _onDisconnected(reason);
    _backoff.reset();
    if (!_skipReconnect) _reconnect();
  }

  void _closeEngine(EngineSocket engine) {
    if (identical(_engine, engine)) _engine = null;
    engine
      ..onClose = null
      ..onMessage = null
      ..close();
  }

  void _onDisconnected(String reason) {
    _failAcks(includeBuffered: false);
    _lifecycle.add(SocketDisconnected(reason));
  }

  /// Acks for events already sent will never come once the connection is
  /// gone; those still in the buffer wait for the next connect.
  void _failAcks({required bool includeBuffered}) {
    final buffered = {for (final p in _sendBuffer) if (p.id != null) p.id};
    for (final id in List.of(_acks.keys)) {
      if (!includeBuffered && buffered.contains(id)) continue;
      final pending = _acks.remove(id)!;
      pending.timer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(const SocketAckFailure('socket has been disconnected'));
      }
    }
    if (includeBuffered) _sendBuffer.clear();
  }
}

class _PendingAck {
  _PendingAck(this.completer);

  final Completer<List<Object?>> completer;
  Timer? timer;
}
