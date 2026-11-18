import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/app_idle.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/features/notifications/notifications.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

/// A socket whose state the test drives; records what the service asks of it.
class _FakeSocket implements SocketClient {
  _FakeSocket(this.auth);

  @override
  final SocketAuth auth;

  final _events = StreamController<SocketEvent>.broadcast();
  final _lifecycle = StreamController<SocketLifecycle>.broadcast();
  int connects = 0;
  int disconnects = 0;
  Map<String, Object?>? lastAuth;

  @override
  SocketStatus status = SocketStatus.disconnected;
  @override
  bool active = false;
  @override
  bool gaveUp = false;

  @override
  Stream<SocketEvent> get events => _events.stream;
  @override
  Stream<SocketLifecycle> get lifecycle => _lifecycle.stream;
  @override
  bool get connected => status == SocketStatus.connected;

  @override
  void connect() {
    connects++;
    active = true;
    gaveUp = false;
    status = SocketStatus.connecting;
    unawaited(Future.sync(auth).then((value) => lastAuth = value));
  }

  /// The server accepted the handshake.
  void accept() {
    status = SocketStatus.connected;
    _lifecycle.add(const SocketConnected('polling'));
  }

  @override
  void disconnect() {
    disconnects++;
    active = false;
    status = SocketStatus.disconnected;
  }

  void serverDisconnect() {
    active = false;
    status = SocketStatus.disconnected;
    _lifecycle.add(const SocketDisconnected('io server disconnect'));
  }

  void giveUp() {
    status = SocketStatus.disconnected;
    gaveUp = true;
    _lifecycle.add(const SocketReconnectFailed());
  }

  void push(String name, Object? data) => _events.add(SocketEvent(name, [data]));

  @override
  Future<void> dispose() async {
    await _events.close();
    await _lifecycle.close();
  }

  @override
  void emit(String event, [List<Object?> args = const []]) {}

  @override
  Future<List<Object?>> emitWithAck(String event, [List<Object?> args = const [], Duration? timeout]) async => const [];

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError(invocation.memberName.toString());
}

class _Store implements SessionStore {
  SessionTokens? tokens;

  @override
  Future<SessionTokens?> read() async => tokens;
  @override
  Future<void> save(SessionTokens value) async => tokens = value;
  @override
  Future<void> clear() async => tokens = null;
  @override
  Future<Map<String, Object?>?> readProfile() async => null;
  @override
  Future<void> saveProfile(Map<String, Object?> value) async {}
  @override
  Future<void> clearProfile() async {}
}

class _Adapter implements HttpClientAdapter {
  final paths = <String>[];
  ResponseBody Function(RequestOptions o) handler = (o) => _json(404, {});

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    paths.add('${options.method} ${options.path}');
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

class _Connectivity implements Connectivity {
  final changes = StreamController<List<ConnectivityResult>>.broadcast();

  Future<void> dispose() => changes.close();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [ConnectivityResult.wifi];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;
}

const _user = {'id': 'u1', 'username': 'sam', 'displayName': 'Sam'};

void main() {
  late _Store store;
  late _Adapter adapter;
  late _Connectivity connectivity;
  late _FakeSocket socket;
  late ProviderContainer container;

  SessionTokens tokens({String session = 's1', Duration life = const Duration(hours: 1)}) => SessionTokens(
        accessToken: 'a-$session',
        accessExpiresAt: DateTime.now().add(life),
        refreshToken: 'r-$session',
        sessionId: session,
      );

  /// Lets Dio's real asynchrony and its fake-zone timers both run.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> start(WidgetTester tester) async {
    store = _Store()..tokens = tokens();
    adapter = _Adapter();
    connectivity = _Connectivity();
    addTearDown(connectivity.dispose);
    container = ProviderContainer.test(
      overrides: [
        sessionStoreProvider.overrideWithValue(store),
        initialSessionProvider.overrideWithValue(SessionState.signedIn(CurrentUser.fromJson(_user))),
        connectivityProvider.overrideWithValue(connectivity),
        appIdleProvider.overrideWith((ref) async {}),
        socketFactoryProvider.overrideWithValue((auth) => socket = _FakeSocket(auth)),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () {},
              adapter: adapter,
            ),
          ),
        ),
      ],
    );
    container.listen(realtimeProvider, (_, _) {});
    container.listen(onlineProvider, (_, _) {});
    await settle(tester);
  }

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  const hide = [AppLifecycleState.inactive, AppLifecycleState.hidden];
  const show = [AppLifecycleState.inactive, AppLifecycleState.resumed];

  testWidgets('connects while signed in, presenting the token and session id', (tester) async {
    await start(tester);
    expect(socket.connects, 1);
    expect(socket.lastAuth, {'token': 'a-s1', 'sessionId': 's1'});
  });

  testWidgets('a token about to expire is renewed before the handshake', (tester) async {
    store = _Store();
    await start(tester);
    store.tokens = tokens(session: 's1', life: const Duration(seconds: 10));
    adapter.handler = (o) =>
        _json(200, {'accessToken': 'a-new', 'refreshToken': 'r-new', 'expiresIn': 3600, 'sessionId': 's2'});
    socket
      ..disconnect()
      ..connect();
    await settle(tester);
    expect(adapter.paths, contains('POST /api/auth/session/refresh'));
    expect(socket.lastAuth, {'token': 'a-new', 'sessionId': 's2'});
  });

  testWidgets('hidden for 30 s: released; shown again: reconnected', (tester) async {
    await start(tester);
    socket.accept();
    lifecycle(tester, hide);
    await tester.pump(const Duration(seconds: 29));
    expect(socket.disconnects, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(socket.disconnects, 1);
    lifecycle(tester, show);
    expect(socket.connects, 2);
  });

  testWidgets('back within 30 s: the connection is kept', (tester) async {
    await start(tester);
    socket.accept();
    lifecycle(tester, hide);
    await tester.pump(const Duration(seconds: 10));
    lifecycle(tester, show);
    await tester.pump(const Duration(seconds: 40));
    expect((socket.disconnects, socket.connects), (0, 1));
  });

  testWidgets('after giving up, showing the app or regaining the network tries again', (tester) async {
    await start(tester);
    socket.giveUp();
    lifecycle(tester, [...hide]);
    lifecycle(tester, show);
    await settle(tester);
    expect(socket.connects, 2);
    socket.giveUp();
    connectivity.changes.add([ConnectivityResult.none]);
    await settle(tester);
    connectivity.changes.add([ConnectivityResult.wifi]);
    await settle(tester);
    expect(socket.connects, 3);
  });

  testWidgets('a socket the server closed is redialled only under a new session id', (tester) async {
    await start(tester);
    socket.accept();
    socket.serverDisconnect();
    await settle(tester);
    lifecycle(tester, hide);
    lifecycle(tester, show);
    await settle(tester);
    expect(socket.connects, 1, reason: 'the same session: the server judged it');
    store.tokens = tokens(session: 's2');
    lifecycle(tester, hide);
    lifecycle(tester, show);
    await settle(tester);
    expect(socket.connects, 2, reason: 'a refresh rotated the session');
  });

  testWidgets('session:revoked asks the server instead of trusting the socket', (tester) async {
    await start(tester);
    socket.accept();
    adapter.handler = (o) => _json(200, {'user': _user});
    socket.push('session:revoked', null);
    await settle(tester);
    expect(adapter.paths, contains('GET /api/auth/session'));
  });

  testWidgets('the bell takes pushed counts and reads again after a reconnect', (tester) async {
    await start(tester);
    var reads = 0;
    adapter.handler = (o) {
      if (o.path.contains('unread-count')) reads++;
      return _json(200, {'count': 4});
    };
    container.listen(unreadNotificationsProvider, (_, _) {});
    await settle(tester);
    expect(container.read(unreadNotificationsProvider), 4);
    socket.accept();
    await settle(tester);
    socket.push('notification:count', {'count': 7});
    await settle(tester);
    expect(container.read(unreadNotificationsProvider), 7);
    socket.push('notifications:unread_count', {'count': -1});
    await settle(tester);
    expect(container.read(unreadNotificationsProvider), 7, reason: 'nonsense is ignored');
    final before = reads;
    socket.accept();
    await settle(tester);
    expect(reads, before + 1, reason: 'a reconnect reads the count again');
  });
}
