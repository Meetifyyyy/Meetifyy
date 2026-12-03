import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/app_idle.dart';
import 'package:meetifyy/core/network/api_error_hooks.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/features/notifications/notifications.dart';
import 'package:meetifyy/features/posts/application/post_cache.dart';
import 'package:meetifyy/features/posts/application/post_detail_controller.dart';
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
  final emitted = <({String event, List<Object?> args})>[];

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
  void emit(String event, [List<Object?> args = const []]) {
    emitted.add((event: event, args: args));
  }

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

  testWidgets('held for a background search: kept while hidden, released after the hold ends', (tester) async {
    await start(tester);
    socket.accept();
    final rt = container.read(realtimeProvider)!;
    rt.holdInBackground(true);
    lifecycle(tester, hide);
    await tester.pump(const Duration(minutes: 10));
    expect(socket.disconnects, 0, reason: 'a search keeps its connection in the background');
    rt.holdInBackground(false);
    await tester.pump(const Duration(seconds: 29));
    expect(socket.disconnects, 0, reason: 'the grace starts when the hold ends');
    await tester.pump(const Duration(seconds: 2));
    expect(socket.disconnects, 1);
  });

  testWidgets('a hold taken after the release reconnects at once', (tester) async {
    await start(tester);
    socket.accept();
    lifecycle(tester, hide);
    await tester.pump(const Duration(seconds: 31));
    expect(socket.disconnects, 1);
    container.read(realtimeProvider)!.holdInBackground(true);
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

  testWidgets('a socket the server closed is redialled with a growing gap', (tester) async {
    // A one-off refusal (a handshake with no token after a failed renewal,
    // an auth-check blip, the connect rate limit) used to leave the socket
    // down until the app restarted.
    await start(tester);
    socket.accept();
    socket.serverDisconnect();
    await settle(tester);
    expect(socket.connects, 1, reason: 'not at once');
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(socket.connects, 2, reason: 'redialled after the first gap');
    socket.serverDisconnect();
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(socket.connects, 2, reason: 'the second gap is longer');
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(socket.connects, 3);
  });

  testWidgets('an unavailable account is never redialled', (tester) async {
    await start(tester);
    socket.accept();
    socket.push('account:unavailable', {'code': 'ACCOUNT_SUSPENDED'});
    await settle(tester);
    socket.serverDisconnect();
    await settle(tester);
    await tester.pump(const Duration(seconds: 70));
    await settle(tester);
    expect(socket.connects, 1);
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

  testWidgets('account:unavailable, user:verification_changed, and user:campus_changed dispatch cleanly', (tester) async {
    await start(tester);
    socket.accept();
    adapter.handler = (o) => _json(200, {
          'user': {
            ..._user,
            'verificationStatus': 'VERIFIED',
            'campusAffiliation': {'collegeId': 'c-1', 'active': true},
          },
        });

    socket.push('account:unavailable', {'code': 'LEGAL_ACKNOWLEDGEMENT_REQUIRED'});
    await settle(tester);
    expect(container.read(legalGateTriggerProvider).triggered, isTrue);

    socket.push('account:unavailable', {'code': 'ACCOUNT_SUSPENDED'});
    await settle(tester);
    expect(container.read(suspensionGateTriggerProvider).triggered, isTrue);
    expect(container.read(sessionControllerProvider).user?.accountStatus, 'SUSPENDED');

    socket.push('account:unavailable', {'code': 'ACCOUNT_PENDING_DELETION'});
    await settle(tester);
    expect(container.read(accountDeletionGateTriggerProvider).triggered, isTrue);
    expect(container.read(sessionControllerProvider).user?.accountStatus, 'PENDING_DELETION');

    socket.push('user:verification_changed', {
      'userId': 'u1',
      'verificationStatus': 'VERIFIED',
      'canMessage': true,
    });
    await settle(tester);
    expect(container.read(sessionControllerProvider).user?.verificationStatus, 'VERIFIED');

    socket.push('user:campus_changed', {
      'campusAffiliation': {'collegeId': 'c-1', 'active': true},
    });
    await settle(tester);
    expect(adapter.paths, contains('GET /api/auth/session'));
  });

  testWidgets('PostDetailController joins/leaves with object payload and handles all POST_ROOM_EVENTS on domainEvent', (tester) async {
    await start(tester);
    socket.accept();
    adapter.handler = (o) {
      if (o.path == '/api/posts/p-9') {
        return _json(200, {
          'id': 'p-9',
          'authorId': 'u2',
          'author': {'id': 'u2', 'username': 'meera', 'displayName': 'Meera'},
          'text': 'Live post',
          'likeCount': 2,
          'commentCount': 1,
          'isLiked': false,
          'poll': {
            'question': 'Lunch?',
            'options': [
              {'id': 'opt-1', 'text': 'Pizza', 'votes': 1},
              {'id': 'opt-2', 'text': 'Tacos', 'votes': 2},
            ],
            'totalVotes': 3,
          },
          'comments': [
            {
              'id': 'c-1',
              'postId': 'p-9',
              'authorId': 'u2',
              'author': {'id': 'u2', 'username': 'meera', 'displayName': 'Meera'},
              'text': 'First!',
              'likeCount': 0,
              'isLiked': false,
              'createdAt': '2026-11-22T01:00:00.000Z',
            },
          ],
        });
      }
      return _json(200, {});
    };

    final sub = container.listen(postDetailProvider('p-9'), (_, _) {});
    await settle(tester);

    expect(
      socket.emitted.where((e) => e.event == 'post:join').map((e) => e.args),
      contains(equals([{'postId': 'p-9'}])),
    );

    // comment.created from another user
    socket.push('domainEvent', {
      'type': 'comment.created',
      'data': {
        'postId': 'p-9',
        'comment': {
          'id': 'c-2',
          'postId': 'p-9',
          'authorId': 'u3',
          'author': {'id': 'u3', 'username': 'kabir', 'displayName': 'Kabir'},
          'text': 'Live reply!',
          'likeCount': 0,
          'isLiked': false,
          'createdAt': '2026-11-22T01:05:00.000Z',
        },
      },
    });
    await settle(tester);
    expect(container.read(postDetailProvider('p-9')).comments.any((c) => c.id == 'c-2'), isTrue);
    expect(container.read(postEntityProvider('p-9'))?.commentCount, 2);

    // comment.liked / unliked
    socket.push('domainEvent', {
      'type': 'comment.liked',
      'data': {'postId': 'p-9', 'commentId': 'c-2', 'userId': 'u3', 'liked': true, 'likeCount': 4, 'version': 1},
    });
    await settle(tester);
    expect(
      container.read(postDetailProvider('p-9')).comments.firstWhere((c) => c.id == 'c-2').likeCount,
      4,
    );

    // comment.deleted
    socket.push('domainEvent', {
      'type': 'comment.deleted',
      'data': {'postId': 'p-9', 'commentId': 'c-2', 'userId': 'u3'},
    });
    await settle(tester);
    expect(container.read(postDetailProvider('p-9')).comments.any((c) => c.id == 'c-2'), isFalse);
    expect(container.read(postEntityProvider('p-9'))?.commentCount, 1);

    // Reopened after a deletion: neither the kept copy nor an older response
    // (this server still returns c-1) may show the comment, even for a frame.
    socket.push('domainEvent', {
      'type': 'comment.deleted',
      'data': {'postId': 'p-9', 'commentId': 'c-1', 'userId': 'u2'},
    });
    await settle(tester);
    expect(container.read(postEntityProvider('p-9'))?.comments, isNotEmpty);
    container.invalidate(postDetailProvider('p-9'));
    expect(container.read(postDetailProvider('p-9')).comments, isEmpty);
    await settle(tester);
    expect(container.read(postDetailProvider('p-9')).comments, isEmpty);

    // post.liked & post.unliked
    socket.push('domainEvent', {
      'type': 'post.liked',
      'data': {'postId': 'p-9', 'userId': 'u3', 'liked': true, 'likeCount': 7, 'version': 2},
    });
    await settle(tester);
    expect(container.read(postEntityProvider('p-9'))?.likeCount, 7);

    socket.push('domainEvent', {
      'type': 'post.unliked',
      'data': {'postId': 'p-9', 'userId': 'u3', 'liked': false, 'likeCount': 6, 'version': 3},
    });
    await settle(tester);
    expect(container.read(postEntityProvider('p-9'))?.likeCount, 6);

    // post.pollVoted updates counts without claiming viewer vote
    socket.push('domainEvent', {
      'type': 'post.pollVoted',
      'data': {
        'postId': 'p-9',
        'poll': {
          'question': 'Lunch?',
          'options': [
            {'id': 'opt-1', 'text': 'Pizza', 'votes': 5},
            {'id': 'opt-2', 'text': 'Tacos', 'votes': 3},
          ],
          'totalVotes': 8,
          'userVotedOptionId': 'opt-1',
        },
      },
    });
    await settle(tester);
    final updatedPoll = container.read(postEntityProvider('p-9'))!.poll!;
    expect(updatedPoll.totalVotes, 8);
    expect(updatedPoll.options.first.votes, 5);
    expect(updatedPoll.hasVoted('u1'), isFalse);

    // post.deleted marks deleted and notFound
    socket.push('domainEvent', {
      'type': 'post.deleted',
      'data': {'postId': 'p-9'},
    });
    await settle(tester);
    expect(container.read(postDetailProvider('p-9')).notFound, isTrue);
    expect(container.read(deletedPostIdsProvider), contains('p-9'));

    sub.close();
    await settle(tester);
    expect(
      socket.emitted.where((e) => e.event == 'post:leave').map((e) => e.args),
      contains(equals([{'postId': 'p-9'}])),
    );
  });
}
