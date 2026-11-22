import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../config/app_config.dart';
import '../network/api_error_hooks.dart';
import '../network/api_provider.dart';
import '../network/connectivity.dart';
import '../session/session_controller.dart';

/// Builds the socket for a signed-in session (overridable in tests).
final socketFactoryProvider = Provider<SocketClient Function(SocketAuth auth)>((ref) {
  final config = ref.watch(appConfigProvider);
  final userAgent = ref.watch(userAgentProvider);
  return (auth) => SocketClient(
        base: config.apiUrl,
        auth: auth,
        headers: {'Origin': ApiConfig.nativeOrigin, 'User-Agent': userAgent},
      );
});

/// The realtime connection while a user is signed in; null otherwise. A new
/// user is a new connection (useGlobalSocketStore + SocketManager.jsx).
final realtimeProvider = Provider<RealtimeService?>((ref) {
  final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
  if (userId == null) return null;
  final service = RealtimeService._(ref);
  ref.onDispose(service._dispose);
  service._start();
  return service;
});

/// One signed-in user's socket and the rules around it:
///
/// - the handshake presents the current access token (renewed first when it
///   has under 30 s left, which the web does not do) and session id, read on
///   every (re)connect;
/// - 30 s after the app is hidden the socket is closed; showing the app opens
///   it again (mobile/backgroundSocket.js);
/// - after the client gives up, showing the app or regaining the network
///   tries once more; a socket the server closed is redialled only if the
///   session id has changed since (a refresh rotated it), never for the
///   session the server judged;
/// - `session:revoked` is not taken on the socket's word: one signed-in
///   request asks the server, and its 401 signs the app out.
///
/// Features listen to [events] for their own updates and to [lifecycle] for
/// the reconnects after which they refetch what pushes may have carried.
class RealtimeService {
  RealtimeService._(this._ref);

  static const backgroundGrace = Duration(seconds: 30);
  static const _tokenMargin = Duration(seconds: 30);

  final Ref _ref;
  late final SocketClient _client;
  AppLifecycleListener? _appLifecycle;
  ProviderSubscription<bool>? _online;
  StreamSubscription<SocketLifecycle>? _lifecycleSubscription;
  StreamSubscription<SocketEvent>? _eventSubscription;
  Timer? _backgroundTimer;
  bool _released = false;
  bool _disposed = false;
  bool _hidden = false;

  /// The session id presented by the latest handshake, and by the connection
  /// that is (or was last) up.
  String? _presentedSessionId;
  String? _connectedSessionId;

  /// Every server event, in order.
  Stream<SocketEvent> get events => _client.events;

  /// Connects, drops and attempts.
  Stream<SocketLifecycle> get lifecycle => _client.lifecycle;

  bool get connected => _client.connected;

  /// 'polling' or 'websocket' while connected.
  String? get transport => _client.transport;

  void emit(String event, [List<Object?> args = const []]) => _client.emit(event, args);

  Future<List<Object?>> emitWithAck(String event, [List<Object?> args = const [], Duration? timeout]) =>
      _client.emitWithAck(event, args, timeout);

  void _start() {
    _client = _ref.read(socketFactoryProvider)(_auth);
    _lifecycleSubscription = _client.lifecycle.listen((event) {
      if (event is SocketConnected) _connectedSessionId = _presentedSessionId;
    });
    _eventSubscription = _client.events.listen(_handleServerEvent);
    _appLifecycle = AppLifecycleListener(onHide: _onHidden, onShow: _onShown);
    _online = _ref.listen<bool>(onlineProvider, (previous, online) {
      if (previous == false && online) unawaited(_revive());
    });
    _client.connect();
  }

  Future<Map<String, Object?>> _auth() async {
    final store = _ref.read(sessionStoreProvider);
    var tokens = await store.read();
    if (tokens != null && !tokens.isAccessUsable(DateTime.now(), margin: _tokenMargin) && !_disposed) {
      // The same rule as every API request: renew rather than present a token
      // the gateway would refuse (and then never redial).
      await _ref.read(apiProvider).client.refresh.refresh();
      tokens = await store.read();
    }
    _presentedSessionId = tokens?.sessionId;
    return {'token': tokens?.accessToken, 'sessionId': tokens?.sessionId};
  }

  void _onHidden() {
    _hidden = true;
    if (_backgroundTimer != null || _released) return;
    _backgroundTimer = Timer(backgroundGrace, () {
      _backgroundTimer = null;
      if (!_client.connected) return;
      _released = true;
      _client.disconnect();
    });
  }

  void _onShown() {
    _hidden = false;
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
    if (_released) {
      _released = false;
      _client.connect();
      return;
    }
    unawaited(_revive());
  }

  /// One more try for a socket that gave up, or that the server closed under
  /// a session id that has since been replaced.
  Future<void> _revive() async {
    if (_disposed || _hidden || _released || _client.status != SocketStatus.disconnected) return;
    if (_client.gaveUp) {
      _client.connect();
      return;
    }
    if (_client.active) return;
    final sessionId = (await _ref.read(sessionStoreProvider).read())?.sessionId;
    if (_disposed || _client.status != SocketStatus.disconnected) return;
    if (sessionId != null && sessionId != _connectedSessionId) {
      _connectedSessionId = sessionId;
      _client.connect();
    }
  }

  void _handleServerEvent(SocketEvent event) {
    if (_disposed) return;
    switch (event.name) {
      case 'session:revoked':
        unawaited(_checkSession());
      case 'account:unavailable':
        final data = event.data;
        if (data is Map) {
          final code = data['code']?.toString().trim();
          if (code != null && code.isNotEmpty) {
            handleForbiddenCode(_ref, code);
          }
        }
      case 'user:verification_changed':
        final data = event.data;
        if (data is Map) {
          final self = _ref.read(sessionControllerProvider).user;
          if (self == null) return;
          final subjectId = data['userId']?.toString();
          if (subjectId != null && subjectId.isNotEmpty && subjectId != self.id) return;
          final status = data['verificationStatus']?.toString().trim();
          if (status != null && status.isNotEmpty && status != self.verificationStatus) {
            unawaited(
              _ref.read(sessionControllerProvider.notifier).patchProfile({'verificationStatus': status}),
            );
          }
        }
      case 'user:campus_changed':
        final data = event.data;
        if (data is Map && data.containsKey('campusAffiliation')) {
          final self = _ref.read(sessionControllerProvider).user;
          if (self == null) return;
          unawaited(_handleCampusChanged(data['campusAffiliation']));
        }
    }
  }

  Future<void> _handleCampusChanged(Object? campusAffiliation) async {
    if (_disposed) return;
    await _ref
        .read(sessionControllerProvider.notifier)
        .patchProfile({'campusAffiliation': campusAffiliation});
    if (_disposed) return;
    try {
      final profile = await _ref.read(apiProvider).auth.session();
      if (!_disposed) {
        await _ref.read(sessionControllerProvider.notifier).profileUpdated(profile.user);
      }
    } on ApiFailure {
      // Best-effort refresh for server-derived fields (e.g. profileCompletion).
    }
  }

  Future<void> _checkSession() async {
    try {
      await _ref.read(apiProvider).auth.verify();
    } on ApiFailure {
      // A refused session has already signed the app out (the client's 401
      // path); anything else (offline, 5xx) leaves it alone.
    }
  }

  void _dispose() {
    _disposed = true;
    _backgroundTimer?.cancel();
    _appLifecycle?.dispose();
    _online?.close();
    unawaited(_lifecycleSubscription?.cancel());
    unawaited(_eventSubscription?.cancel());
    unawaited(_client.dispose());
  }
}
