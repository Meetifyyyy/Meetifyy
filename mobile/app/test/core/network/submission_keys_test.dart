import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/features/crew/application/activity_discussion_controller.dart';
import 'package:meetifyy/features/posts/posts.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// A create whose response is lost and is retried by the user must reach the
/// server with the same `Idempotency-Key`, so the API answers it with the
/// first result instead of a second post (D-097). An edited retry is a new
/// submission and needs a new key, or the server refuses it as a mismatch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a post retried after a lost response keeps its key; an edit renews it', () async {
    final server = _Server();
    final container = _container(server);
    final composer = container.read(postComposerProvider.notifier);
    await _settle();

    composer.updateContent('Study group at 6 in the library');
    server.failNext = true;
    expect(await composer.submitPost(), isNull);
    expect(container.read(postComposerProvider).error, isNotNull);

    server.failNext = true;
    expect(await composer.submitPost(), isNull);
    final first = server.keysFor('/api/posts');
    expect(first, hasLength(2));
    expect(first[0], isNotEmpty);
    expect(first[1], first[0], reason: 'the same post retried is the same submission');

    composer.updateContent('Study group at 7 in the library');
    expect(await composer.submitPost(), isNotNull);
    final keys = server.keysFor('/api/posts');
    expect(keys, hasLength(3));
    expect(keys[2], isNot(first[0]), reason: 'an edited post is a different submission');

    composer.updateContent('Study group at 7 in the library');
    expect(await composer.submitPost(), isNotNull);
    expect(server.keysFor('/api/posts').last, isNot(keys[2]),
        reason: 'after a success the next post is new, even with the same text');
  });

  test('a discussion message resent after an error keeps its key', () async {
    final server = _Server();
    final container = _container(server);
    final sub = container.listen(activityDiscussionProvider('a-1'), (_, _) {});
    addTearDown(sub.close);
    final discussion = container.read(activityDiscussionProvider('a-1').notifier);
    await _settle();

    server.failNext = true;
    expect(await discussion.send('Bringing the projector'), isFalse);
    expect(await discussion.send('Bringing the projector'), isTrue);
    final keys = server.keysFor('/api/activities/a-1/discussion');
    expect(keys, hasLength(2));
    expect(keys[1], keys[0]);

    expect(await discussion.send('Bringing the projector'), isTrue);
    expect(server.keysFor('/api/activities/a-1/discussion').last, isNot(keys[0]),
        reason: 'the same words sent again after a success are a new message');
  });
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

ProviderContainer _container(_Server server) {
  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(
        SessionState.signedIn(CurrentUser.fromJson(const {
          'id': 'u-me',
          'username': 'aarav',
          'displayName': 'Aarav Sharma',
          'verificationStatus': 'VERIFIED',
        })),
      ),
      sessionStoreProvider.overrideWithValue(_NoSessionStore()),
      draftsStoreProvider.overrideWithValue(_NoDrafts()),
      onlineProvider.overrideWith(_Online.new),
      realtimeProvider.overrideWithValue(null),
      apiProvider.overrideWith(
        (ref) => MeetifyyApi(
          ApiClient(
            config: ApiConfig(
              baseUrl: Uri.parse('https://api.example.test'),
              userAgent: 'Meetifyy/test (Android)',
            ),
            credentials: _NoSessionStore(),
            onSessionExpired: () {},
            adapter: server,
          ),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Answers creates, and fails the next one with a 504 (the gateway gave up:
/// the write may or may not have happened) when [failNext] is set.
class _Server implements HttpClientAdapter {
  final List<(String path, String key)> creates = [];
  bool failNext = false;

  List<String> keysFor(String path) => [
        for (final (p, k) in creates)
          if (p == path) k,
      ];

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final method = options.method.toUpperCase();
    final path = options.path;
    if (method == 'POST') {
      creates.add((path, '${options.headers['Idempotency-Key'] ?? ''}'));
      if (failNext) {
        failNext = false;
        return _json(504, {'message': 'Gateway timeout'});
      }
    }
    final body = options.data is Map ? Map<String, Object?>.from(options.data! as Map) : <String, Object?>{};
    if (method == 'POST' && path == '/api/posts') {
      return _json(201, {
        'id': 'p-${creates.length}',
        'authorId': 'u-me',
        'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
        'text': body['text'] ?? '',
        'likeCount': 0,
        'commentCount': 0,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-25T03:00:00.000Z',
      });
    }
    if (method == 'POST' && path == '/api/activities/a-1/discussion') {
      return _json(201, {
        'id': 'm-${creates.length}',
        'activityId': 'a-1',
        'userId': 'u-me',
        'text': body['text'] ?? '',
        'createdAt': '2026-11-25T03:00:00.000Z',
        'user': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
      });
    }
    if (method == 'GET' && path == '/api/activities/a-1/discussion') {
      return _json(200, {'messages': <Object>[], 'hasMore': false});
    }
    return _json(200, <String, Object?>{});
  }

  @override
  void close({bool force = false}) {}
}

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

class _NoSessionStore implements SessionStore {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
  @override
  Future<Map<String, Object?>?> readProfile() async => null;
  @override
  Future<void> saveProfile(Map<String, Object?> profile) async {}
  @override
  Future<void> clearProfile() async {}
}

class _NoDrafts implements DraftsStore {
  @override
  Future<void> warm() async {}
  @override
  ComposerDraft? readSync(String? userId, String? scope) => null;
  @override
  Future<bool> save(String? userId, String? scope, String text,
          {List<PostMention> mentions = const <PostMention>[], int maxLength = 5000, String? owner}) async =>
      true;
  @override
  Future<void> clearDraft(String? userId, String? scope) async {}
  @override
  Future<void> clearAll() async {}
}
