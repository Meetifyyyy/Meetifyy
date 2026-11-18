import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'engine_packet.dart';

/// Opens a WebSocket (replaceable in tests).
typedef WebSocketConnector = Future<WebSocket> Function(Uri url, Map<String, String> headers);

Future<WebSocket> _dialWebSocket(Uri url, Map<String, String> headers) =>
    WebSocket.connect(url.toString(), headers: headers);

enum EngineState { opening, open, closing, closed }

/// One Engine.IO v4 connection (engine.io-client's `Socket`): a long-polling
/// handshake, then, when the server offers it and [upgrade] is on, a WebSocket
/// probe (`2probe` → `3probe`) that takes over only once it has answered;
/// until then, and for ever if it never answers, polling carries everything.
///
/// The server's ping is answered and timed: no ping within `pingInterval +
/// pingTimeout` closes the connection with "ping timeout".
class EngineSocket {
  EngineSocket({
    required this.base,
    this.path = '/socket.io/',
    this.headers = const {},
    this.upgrade = true,
    this.probeTimeout = const Duration(seconds: 10),
    HttpClient? httpClient,
    WebSocketConnector? connectWebSocket,
  })  : _http = httpClient ?? HttpClient(),
        _ownsHttp = httpClient == null,
        _connectWebSocket = connectWebSocket ?? _dialWebSocket;

  /// The API origin (`https://host`); [path] is appended.
  final Uri base;
  final String path;

  /// Sent with every request and the WebSocket handshake (native identity).
  final Map<String, String> headers;
  final bool upgrade;

  /// How long a WebSocket probe may take before polling is kept (the
  /// reference client has no limit; a middlebox that accepts the connection
  /// and never answers would otherwise hold a socket open for ever).
  final Duration probeTimeout;

  final HttpClient _http;
  final bool _ownsHttp;
  final WebSocketConnector _connectWebSocket;

  /// A message packet's payload (a Socket.IO packet).
  void Function(String data)? onMessage;

  /// The connection ended: "transport close", "transport error", "ping
  /// timeout", "parse error" or "forced close" (after [close]).
  void Function(String reason)? onClose;

  /// The WebSocket took over.
  void Function()? onUpgrade;

  /// The WebSocket probe failed; polling continues.
  void Function(Object error)? onUpgradeError;

  EngineState _state = EngineState.opening;
  EngineState get state => _state;

  String? _sid;
  String? get sid => _sid;

  Duration _pingInterval = const Duration(seconds: 25);
  Duration _pingTimeout = const Duration(seconds: 20);
  int _maxPayload = 0;
  List<String> _upgrades = const [];

  final Stopwatch _clock = Stopwatch()..start();
  Timer? _pingTimer;
  Duration? _pingDeadline;

  WebSocket? _ws;
  StreamSubscription<Object?>? _wsSubscription;
  WebSocket? _probing;

  /// 'polling' until the WebSocket has taken over.
  String get transport => _ws != null ? 'websocket' : 'polling';

  final List<EnginePacket> _writeBuffer = [];
  bool _postInFlight = false;
  bool _upgrading = false;
  final Set<HttpClientRequest> _requests = {};

  bool _pollInFlight = false;
  Completer<void>? _paused;
  Completer<void>? _postDone;
  int _cacheBuster = 0;

  /// Performs the handshake. Completes once the connection is open; throws
  /// when it cannot be opened (the caller applies its own timeout and then
  /// calls [close]).
  Future<void> open() async {
    final String body;
    try {
      body = await _request('GET', _pollingUrl());
    } on Object catch (error) {
      _onClose('transport error');
      throw SocketException('Engine.IO handshake failed: $error');
    }
    if (_state != EngineState.opening) throw const SocketException('Engine.IO connection closed during the handshake');
    final List<EnginePacket> packets;
    try {
      packets = decodePayload(body);
    } on FormatException catch (error) {
      _onClose('parse error');
      throw SocketException('Engine.IO handshake unreadable: ${error.message}');
    }
    if (packets.isEmpty || packets.first.type != EnginePacketType.open) {
      _onClose('parse error');
      throw const SocketException('Engine.IO handshake without an open packet');
    }
    _onHandshake(packets.first.data);
    for (final packet in packets.skip(1)) {
      _onPacket(packet);
    }
    if (_state != EngineState.open) throw const SocketException('Engine.IO connection closed during the handshake');
    unawaited(_pollLoop());
    if (upgrade && _upgrades.contains('websocket')) unawaited(_probe());
  }

  void _onHandshake(String? json) {
    final Object? decoded;
    try {
      decoded = json == null ? null : jsonDecode(json);
    } on FormatException {
      _onClose('parse error');
      return;
    }
    if (decoded is! Map || decoded['sid'] is! String) {
      _onClose('parse error');
      return;
    }
    _sid = decoded['sid'] as String;
    final interval = decoded['pingInterval'];
    final timeout = decoded['pingTimeout'];
    final maxPayload = decoded['maxPayload'];
    final upgrades = decoded['upgrades'];
    if (interval is int) _pingInterval = Duration(milliseconds: interval);
    if (timeout is int) _pingTimeout = Duration(milliseconds: timeout);
    if (maxPayload is int) _maxPayload = maxPayload;
    _upgrades = upgrades is List ? [for (final u in upgrades) if (u is String) u] : const [];
    _state = EngineState.open;
    _resetPingTimeout();
  }

  /// Sends a message packet. Returns false when the connection cannot carry it
  /// (closed, or its heartbeat has expired, which closes it now).
  bool send(String data) {
    if (_state != EngineState.open) return false;
    if (pingExpired) return false;
    _writeBuffer.add(EnginePacket(EnginePacketType.message, data));
    _flush();
    return true;
  }

  /// The heartbeat deadline has passed although its timer has not fired (a
  /// timer held back while the app was suspended). Closes the connection.
  bool get pingExpired {
    final deadline = _pingDeadline;
    if (deadline == null || _clock.elapsed <= deadline) return false;
    _onClose('ping timeout');
    return true;
  }

  /// Closes the connection (sends a close packet, best effort).
  void close() {
    if (_state == EngineState.closed) return;
    if (_state == EngineState.open) {
      _state = EngineState.closing;
      final close = const EnginePacket(EnginePacketType.close).encode();
      final ws = _ws;
      if (ws != null) {
        ws.add(close);
      } else if (_sid != null) {
        // Fire-and-forget: the server also ends the session on its own when
        // the client stops polling.
        unawaited(_request('POST', _pollingUrl(), body: close).then((_) {}, onError: (Object _) {}));
      }
    }
    _onClose('forced close');
  }

  // ── polling ──────────────────────────────────────────────────────────────

  Uri _pollingUrl() => base.replace(
        path: path,
        queryParameters: {
          'EIO': '4',
          'transport': 'polling',
          't': '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_cacheBuster++).toRadixString(36)}',
          'sid': ?_sid,
        },
      );

  Future<void> _pollLoop() async {
    while (_state == EngineState.open && _ws == null) {
      if (_paused != null) {
        if (!_paused!.isCompleted) _paused!.complete();
        return;
      }
      _pollInFlight = true;
      final String body;
      try {
        body = await _request('GET', _pollingUrl());
      } on Object {
        _pollInFlight = false;
        _onClose('transport error');
        return;
      } finally {
        _pollInFlight = false;
      }
      final List<EnginePacket> packets;
      try {
        packets = decodePayload(body);
      } on FormatException {
        _onClose('parse error');
        return;
      }
      for (final packet in packets) {
        _onPacket(packet);
        if (_state == EngineState.closed) return;
      }
    }
  }

  void _flush() {
    if (_state == EngineState.closed || _upgrading || _writeBuffer.isEmpty) return;
    final ws = _ws;
    if (ws != null) {
      for (final packet in _writeBuffer) {
        ws.add(packet.encode());
      }
      _writeBuffer.clear();
      return;
    }
    if (_postInFlight || _sid == null) return;
    final packets = _writablePackets();
    _writeBuffer.removeRange(0, packets.length);
    _postInFlight = true;
    _postDone = Completer<void>();
    unawaited(
      _request('POST', _pollingUrl(), body: encodePayload(packets)).then(
        (_) {
          _postInFlight = false;
          _postDone?.complete();
          _flush();
        },
        onError: (Object _) {
          _postInFlight = false;
          _postDone?.complete();
          _onClose('transport error');
        },
      ),
    );
  }

  /// As many buffered packets as fit the server's `maxPayload` (at least one).
  List<EnginePacket> _writablePackets() {
    if (_maxPayload <= 0 || _writeBuffer.length < 2) return List.of(_writeBuffer);
    var size = 1;
    for (var i = 0; i < _writeBuffer.length; i++) {
      final data = _writeBuffer[i].data;
      if (data != null) size += utf8.encode(data).length;
      if (i > 0 && size > _maxPayload) return _writeBuffer.sublist(0, i);
      size += 2;
    }
    return List.of(_writeBuffer);
  }

  Future<String> _request(String method, Uri url, {String? body}) async {
    final request = await _http.openUrl(method, url);
    _requests.add(request);
    try {
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
        request.write(body);
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}: $text', uri: url);
      return text;
    } finally {
      _requests.remove(request);
    }
  }

  // ── upgrade ──────────────────────────────────────────────────────────────

  Uri _webSocketUrl() => base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: path,
        queryParameters: {'EIO': '4', 'transport': 'websocket', 'sid': _sid!},
      );

  Future<void> _probe() async {
    final WebSocket ws;
    try {
      ws = await _connectWebSocket(_webSocketUrl(), headers).timeout(probeTimeout);
    } on Object catch (error) {
      onUpgradeError?.call(error);
      return;
    }
    if (_state != EngineState.open) {
      unawaited(ws.close());
      return;
    }
    _probing = ws;
    final pong = Completer<bool>();
    _wsSubscription = ws.listen(
      (frame) {
        if (_ws == null) {
          if (!pong.isCompleted) pong.complete(frame is String && frame == '3probe');
          return;
        }
        if (frame is! String) return;
        final EnginePacket packet;
        try {
          packet = EnginePacket.decode(frame);
        } on FormatException {
          _onClose('parse error');
          return;
        }
        _onPacket(packet);
      },
      onError: (Object error) {
        if (!pong.isCompleted) pong.complete(false);
        if (identical(_ws, ws)) _onClose('transport error');
      },
      onDone: () {
        if (!pong.isCompleted) pong.complete(false);
        if (identical(_ws, ws)) _onClose('transport close');
      },
    );
    ws.add(const EnginePacket(EnginePacketType.ping, 'probe').encode());
    final bool answered;
    try {
      answered = await pong.future.timeout(probeTimeout);
    } on TimeoutException {
      _abandonProbe(ws, TimeoutException('WebSocket probe unanswered', probeTimeout));
      return;
    }
    if (!answered || _state != EngineState.open) {
      _abandonProbe(ws, const SocketException('WebSocket probe failed'));
      return;
    }
    _upgrading = true;
    await _pausePolling();
    if (_state != EngineState.open) {
      _abandonProbe(ws, const SocketException('Connection closed during the upgrade'));
      return;
    }
    _probing = null;
    _ws = ws;
    ws.add(const EnginePacket(EnginePacketType.upgrade).encode());
    _upgrading = false;
    onUpgrade?.call();
    _flush();
  }

  void _abandonProbe(WebSocket ws, Object error) {
    _upgrading = false;
    if (identical(_probing, ws)) _probing = null;
    unawaited(_wsSubscription?.cancel());
    _wsSubscription = null;
    unawaited(ws.close());
    if (_state == EngineState.open) {
      onUpgradeError?.call(error);
      _flush();
    }
  }

  /// Waits until no poll or write is in flight and stops polling (the server
  /// ends the pending poll with a noop when the probe arrives).
  Future<void> _pausePolling() async {
    final paused = _paused = Completer<void>();
    if (!_pollInFlight) paused.complete();
    await paused.future;
    if (_postInFlight) await _postDone?.future;
  }

  // ── packets and closing ─────────────────────────────────────────────────

  void _onPacket(EnginePacket packet) {
    if (_state == EngineState.closed) return;
    switch (packet.type) {
      case EnginePacketType.ping:
        _writeBuffer.add(const EnginePacket(EnginePacketType.pong));
        _resetPingTimeout();
        _flush();
      case EnginePacketType.message:
        onMessage?.call(packet.data ?? '');
      case EnginePacketType.close:
        _onClose('transport close');
      case EnginePacketType.open:
      case EnginePacketType.pong:
      case EnginePacketType.upgrade:
      case EnginePacketType.noop:
        break;
    }
  }

  void _resetPingTimeout() {
    _pingTimer?.cancel();
    final delay = _pingInterval + _pingTimeout;
    _pingDeadline = _clock.elapsed + delay;
    _pingTimer = Timer(delay, () => _onClose('ping timeout'));
  }

  void _onClose(String reason) {
    if (_state == EngineState.closed) return;
    _state = EngineState.closed;
    _pingTimer?.cancel();
    _pingDeadline = null;
    for (final request in List.of(_requests)) {
      request.abort();
    }
    _requests.clear();
    unawaited(_wsSubscription?.cancel());
    _wsSubscription = null;
    unawaited(_ws?.close());
    unawaited(_probing?.close());
    _ws = null;
    _probing = null;
    _writeBuffer.clear();
    if (_paused != null && !_paused!.isCompleted) _paused!.complete();
    if (_ownsHttp) _http.close(force: true);
    onClose?.call(reason);
  }
}
