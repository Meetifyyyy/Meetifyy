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

/// Whether the socket is connected right now, for anything that shows it.
/// It changes only on a real connect or drop (never on the transport
/// upgrade), so screens never have to work it out from [RealtimeService.lifecycle]
/// events. False while signed out.
final socketConnectedProvider = NotifierProvider<SocketConnectedNotifier, bool>(SocketConnectedNotifier.new);

class SocketConnectedNotifier extends Notifier<bool> {
  @override
  bool build() {
    final rt = ref.watch(realtimeProvider);
    if (rt == null) return false;
    final subscription = rt.connectionChanges.listen((connected) => state = connected);
    ref.onDispose(subscription.cancel);
    return rt.connected;
  }
}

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
/// - a socket the server shut, or one the client gave up on, is redialled
///   with growing gaps (2, 5, 15, 30, then every 60 s) while the app is shown,
///   online and signed in. A one-off refusal (a handshake whose token renewal
///   failed, an auth-check blip, the connect rate limit) used to leave it down
///   until the app restarted: everything on plain requests kept working while
///   Instant Match sat on "Reconnecting". Only a revoked session or an
///   unavailable account stops the redialling;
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

  /// Something running in the background needs the connection (an Instant
  /// Match search, with its foreground service keeping the process alive).
  bool _heldInBackground = false;

  /// Keeps the socket up while the app is in the background, instead of
  /// releasing it after [backgroundGrace]. Releasing the hold while hidden
  /// starts the grace from then.
  void holdInBackground(bool hold) {
    if (_disposed || hold == _heldInBackground) return;
    _heldInBackground = hold;
    if (hold) {
      _backgroundTimer?.cancel();
      _backgroundTimer = null;
      if (_released) {
        _released = false;
        _client.connect();
      }
    } else if (_hidden) {
      _hidden = false;
      _onHidden();
    }
  }

  /// Redials a socket that is down for good (see the class notes).
  Timer? _reviveTimer;
  int _reviveAttempt = 0;
  static const _reviveDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  /// The server refused this session or account: no redialling.
  bool _refused = false;

  /// The session id presented by the latest handshake, and by the connection
  /// that is (or was last) up.
  String? _presentedSessionId;
  String? _connectedSessionId;

  /// Every server event, in order.
  Stream<SocketEvent> get events => _client.events;

  /// Connects, drops and attempts.
  Stream<SocketLifecycle> get lifecycle => _client.lifecycle;

  bool get connected => _client.connected;

  /// [connected] each time it changes (see [SocketClient.connectionChanges]).
  Stream<bool> get connectionChanges => _client.connectionChanges;

  /// 'polling' or 'websocket' while connected.
  String? get transport => _client.transport;

  void emit(String event, [List<Object?> args = const []]) => _client.emit(event, args);

  Future<List<Object?>> emitWithAck(String event, [List<Object?> args = const [], Duration? timeout]) =>
      _client.emitWithAck(event, args, timeout);

  void _start() {
    _client = _ref.read(socketFactoryProvider)(_auth);
    _lifecycleSubscription = _client.lifecycle.listen((event) {
      switch (event) {
        case SocketConnected():
          _connectedSessionId = _presentedSessionId;
          unawaited(_ref.read(sessionControllerProvider.notifier).refreshProfileIfNotVerified());
          _reviveAttempt = 0;
          _reviveTimer?.cancel();
          _reviveTimer = null;
        case SocketDisconnected(willReconnect: false, reason: 'io server disconnect'):
        case SocketReconnectFailed():
          _scheduleRevive();
        case SocketConnectError():
          // A refused handshake leaves the client idle; a failed token
          // renewal reports here too, before the handshake goes out.
          if (!_client.active) _scheduleRevive();
        default:
          break;
      }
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
      // the gateway would refuse. A renewal that fails (a blip) must not send
      // a handshake with no token at all: present what is stored, and the
      // redial below covers a refusal.
      try {
        await _ref.read(apiProvider).client.refresh.refresh();
      } on Object {
        // Kept: the stored token.
      }
      tokens = await store.read() ?? tokens;
    }
    _presentedSessionId = tokens?.sessionId;
    return {'token': tokens?.accessToken, 'sessionId': tokens?.sessionId};
  }

  void _onHidden() {
    _hidden = true;
    if (_heldInBackground) return;
    if (_backgroundTimer != null || _released) return;
    _backgroundTimer = Timer(backgroundGrace, () {
      _backgroundTimer = null;
      if (!_client.connected) return;
      _released = true;
      _client.disconnect();
    });
  }

  /// Redials after a growing gap while the socket stays down for good.
  void _scheduleRevive() {
    if (_disposed || _refused || _reviveTimer != null) return;
    final delay = _reviveDelays[_reviveAttempt.clamp(0, _reviveDelays.length - 1)];
    _reviveAttempt++;
    _reviveTimer = Timer(delay, () {
      _reviveTimer = null;
      if (_disposed || _refused || (_hidden && !_heldInBackground) || _released) return;
      if (!_ref.read(onlineProvider)) return; // Regaining the network redials.
      if (_client.status != SocketStatus.disconnected || _client.active) return;
      _client.connect();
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
    if (_disposed || (_hidden && !_heldInBackground) || _released || _client.status != SocketStatus.disconnected) return;
    if (_client.gaveUp || (!_refused && !_client.active)) {
      // Given up, or shut by a refusal that was not about the session.
      _client.connect();
      return;
    }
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
      case 'domainEvent':
        _noteDeletion(event.data);
      case 'session:revoked':
        _refused = true;
        unawaited(_checkSession());
      case 'account:unavailable':
        _refused = true;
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

  /// Content somebody deleted: no older response may bring it back here.
  void _noteDeletion(Object? envelope) {
    if (envelope is! Map) return;
    final data = envelope['data'];
    final key = switch (envelope['type']) {
      'post.deleted' => 'postId',
      'comment.deleted' => 'commentId',
      'community.deleted' => 'communityId',
      _ => null,
    };
    if (key == null || data is! Map) return;
    final id = data[key]?.toString();
    if (id != null) _ref.read(apiProvider).client.gone.add(id);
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
      // The session is fine after all (a refresh rotated it): redial.
      if (!_disposed) {
        _refused = false;
        _scheduleRevive();
      }
    } on ApiFailure {
      // A refused session has already signed the app out (the client's 401
      // path); anything else (offline, 5xx) leaves it alone.
    }
  }

  void _dispose() {
    _disposed = true;
    _backgroundTimer?.cancel();
    _reviveTimer?.cancel();
    _appLifecycle?.dispose();
    _online?.close();
    unawaited(_lifecycleSubscription?.cancel());
    unawaited(_eventSubscription?.cancel());
    unawaited(_client.dispose());
  }
}
