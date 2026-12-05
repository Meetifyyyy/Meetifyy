import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/redirect_intent.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/feed/feed.dart';
import 'package:meetifyy/features/posts/posts.dart';
import 'package:meetifyy/shared/gates/verification_gate.dart';
import 'package:meetifyy/shared/share/share_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _ToggleableOnline extends OnlineStatus {
  @override
  bool build() => true;

  void setOnline(bool value) => state = value;
}

class _MemorySessionStore implements SessionStore {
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

class _MemoryFeedSnapshotStore implements FeedSnapshotStore {
  /// A saved feed for whoever signs in, fetched at [savedFetchedAt].
  List<Post>? seed;
  DateTime? savedFetchedAt;

  @override
  Future<DateTime?> fetchedAt(String userId) async => savedFetchedAt;

  final Map<String, List<Post>> byUser = <String, List<Post>>{};

  @override
  Future<List<Post>> restore(String userId) async => byUser[userId] ?? seed ?? const <Post>[];

  @override
  Future<void> recordFirstPage(String userId, List<Post> firstPage) async {
    byUser[userId] = List<Post>.of(firstPage);
  }

  @override
  Future<void> notePostViewed(String userId, Post post, {int order = 0}) async {}

  @override
  Future<void> updateKeptPost(String userId, Post post) async {}

  @override
  Future<void> removePost(String userId, String postId) async {
    byUser[userId] = [for (final p in byUser[userId] ?? const <Post>[]) if (p.id != postId) p];
  }

  @override
  Future<void> clear() async => byUser.clear();
}

class _MemoryDraftsStore implements DraftsStore {
  final Map<String, ComposerDraft> drafts = <String, ComposerDraft>{};

  @override
  Future<void> warm() async {}

  @override
  ComposerDraft? readSync(String? userId, String? scope) =>
      userId == null || scope == null ? null : drafts['$userId:$scope'];

  @override
  Future<bool> save(
    String? userId,
    String? scope,
    String text, {
    List<PostMention> mentions = const <PostMention>[],
    int maxLength = 5000,
    String? owner,
  }) async {
    if (userId == null || scope == null) return false;
    if (text.trim().isEmpty) {
      drafts.remove('$userId:$scope');
      return false;
    }
    drafts['$userId:$scope'] = ComposerDraft(text: text, mentions: mentions);
    return true;
  }

  @override
  Future<void> clearDraft(String? userId, String? scope) async {
    if (userId != null && scope != null) drafts.remove('$userId:$scope');
  }

  @override
  Future<void> clearAll() async => drafts.clear();
}

class _MemoryFlagsStore implements LocalFlagsStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> readString(String key) async => values[key];

  @override
  Future<void> writeString(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);
}

class _MockApiAdapter implements HttpClientAdapter {
  _MockApiAdapter({
    required this.posts,
    required this.communities,
    this.bookmarks = const <Map<String, Object?>>[],
    this.commentsByPost = const <String, List<Map<String, Object?>>>{},
    this.extraCommentsByPost = const <String, List<Map<String, Object?>>>{},
    this.publicPostById = const <String, Map<String, Object?>>{},
    this.postDetailGate,
  });

  final List<Map<String, Object?>> posts;
  final List<Map<String, Object?>> communities;

  /// GET /api/communities/mine answers 403 (the box's load fails).
  bool failCommunities = false;

  /// GET /api/posts/feed by cursor ('' for the first page), each
  /// `{'posts': [...], 'nextCursor': ...}` as the ranked feed pages. Null
  /// serves [posts] as the only page.
  Map<String, Map<String, Object?>>? feedPages;

  /// Held open before the feed page with that cursor is answered.
  final Map<String, Completer<void>> feedGates = <String, Completer<void>>{};
  final List<Map<String, Object?>> bookmarks;
  final Map<String, List<Map<String, Object?>>> commentsByPost;
  final Map<String, List<Map<String, Object?>>> extraCommentsByPost;
  final Map<String, Map<String, Object?>> publicPostById;
  final Completer<void>? postDetailGate;
  final List<String> calls = <String>[];
  Map<String, Object?>? lastPostBody;
  Map<String, Object?>? lastCommentBody;

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.path;
    calls.add('$method $path');

    if (method == 'GET' && path == '/api/communities/mine') {
      if (failCommunities) return _json(403, {'message': 'Forbidden'});
      return _json(200, communities);
    }
    if (method == 'GET' && path == '/api/posts/feed') {
      final pages = feedPages;
      if (pages == null) return _json(200, {'posts': posts, 'nextCursor': null});
      final cursor = options.queryParameters['cursor']?.toString() ?? '';
      calls.add('feed page "$cursor"');
      await feedGates[cursor]?.future;
      return _json(200, pages[cursor] ?? {'posts': const <Object?>[], 'nextCursor': null});
    }
    if (method == 'GET' && path == '/api/posts/bookmarks') {
      return _json(200, {'posts': bookmarks, 'nextCursor': null});
    }
    if (method == 'POST' && path == '/api/posts') {
      final body = options.data is Map ? Map<String, Object?>.from(options.data! as Map) : <String, Object?>{};
      lastPostBody = body;
      final pollRaw = body['poll'] is Map ? Map<String, Object?>.from(body['poll']! as Map) : null;
      final created = <String, Object?>{
        'id': 'p-new',
        'authorId': 'u-me',
        'author': {
          'id': 'u-me',
          'username': 'aarav',
          'displayName': 'Aarav Sharma',
        },
        'text': body['text'] ?? '',
        if (body['mentions'] != null) 'mentions': body['mentions'],
        'likeCount': 0,
        'commentCount': 0,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-22T03:00:00.000Z',
        if (pollRaw != null)
          'poll': {
            'question': pollRaw['question'] ?? '',
            'options': [
              for (var i = 0; i < (pollRaw['options'] as List).length; i++)
                {'id': 'opt-$i', 'text': (pollRaw['options'] as List)[i], 'votes': 0},
            ],
            'totalVotes': 0,
          },
      };
      return _json(201, created);
    }
    if (method == 'POST' && path.endsWith('/like')) {
      return _json(200, {'liked': true, 'likeCount': 13, 'version': 2});
    }
    if (method == 'POST' && path.endsWith('/unlike')) {
      return _json(200, {'liked': false, 'likeCount': 12, 'version': 3});
    }
    if (method == 'POST' && path.endsWith('/bookmark')) {
      return _json(200, {'bookmarked': true});
    }
    if (method == 'DELETE' && path.endsWith('/bookmark')) {
      return _json(200, {'bookmarked': false});
    }
    if (method == 'POST' && path.endsWith('/vote')) {
      final body = options.data is Map ? Map<String, Object?>.from(options.data! as Map) : <String, Object?>{};
      final optionId = body['optionId']?.toString() ?? 'opt-1';
      return _json(200, {
        'poll': {
          'question': 'Best spot?',
          'options': [
            {'id': 'opt-1', 'text': 'Central Library', 'votes': optionId == 'opt-1' ? 11 : 10},
            {'id': 'opt-2', 'text': 'Cafe Terrace', 'votes': optionId == 'opt-2' ? 6 : 5},
          ],
          'totalVotes': 16,
          'userVotedOptionId': optionId,
        },
      });
    }
    if (method == 'POST' && path == '/api/reports') {
      return _json(201, {'id': 'rep-1'});
    }
    if (method == 'DELETE' && path.startsWith('/api/posts/comments/')) {
      return _json(200, {'deleted': true});
    }
    if (method == 'DELETE' && path.startsWith('/api/posts/')) {
      return _json(200, {'deleted': true});
    }
    if (method == 'GET' && path == '/api/users/mention-search') {
      return _json(200, [
        {'id': 'u-john', 'username': 'john.doe', 'displayName': 'John Doe'},
      ]);
    }
    if (method == 'POST' && path.endsWith('/comments')) {
      final body = options.data is Map ? Map<String, Object?>.from(options.data! as Map) : <String, Object?>{};
      lastCommentBody = body;
      return _json(201, {
        'id': 'c-new',
        'postId': 'p-1',
        'parentId': body['parentId'],
        'authorId': 'u-me',
        'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
        'text': body['text'] ?? '',
        if (body['mentions'] != null) 'mentions': body['mentions'],
        'likeCount': 0,
        'isLiked': false,
        'createdAt': '2026-11-22T03:05:00.000Z',
      });
    }
    if (method == 'GET' && path.endsWith('/comments')) {
      final parts = path.split('/');
      final id = parts[parts.length - 2];
      return _json(200, {
        'comments': extraCommentsByPost[id] ?? const <Map<String, Object?>>[],
        'nextCursor': null,
      });
    }
    if (method == 'GET' && path.startsWith('/api/share/post/')) {
      final id = path.split('/').last;
      if (id == 'missing') return _json(404, {'message': 'Not found'});
      final custom = publicPostById[id];
      if (custom != null) return _json(200, {'post': custom});
      return _json(200, {
        'post': {
          'id': id,
          'author': {'username': 'meera', 'displayName': 'Meera Nair'},
          'communityName': 'Design Club',
          'text': 'Shared campus showcase post #Design',
          'isPoll': true,
          'pollOptions': ['Friday', 'Saturday'],
          'pollOptionCount': 2,
        },
      });
    }
    if (method == 'GET' && path.startsWith('/api/posts/')) {
      final id = path.split('/').last;
      if (postDetailGate != null && !postDetailGate!.isCompleted) {
        await postDetailGate!.future;
      }
      if (id == 'missing') return _json(404, {'message': 'Post not found'});
      final found = posts.cast<Map<String, Object?>?>().firstWhere(
            (p) => p?['id'] == id,
            orElse: () => null,
          );
      if (found == null) return _json(404, {'message': 'Post not found'});
      return _json(200, {
        ...found,
        'comments': commentsByPost[id] ?? const <Map<String, Object?>>[],
        if (extraCommentsByPost.containsKey(id)) 'commentsNextCursor': 'cursor-2',
      });
    }
    if (method == 'GET' && path == '/api/notifications/unread-count') {
      return _json(200, {'count': 0});
    }
    return _json(200, {});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _verifiedUserJson() => const {
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'verificationStatus': 'VERIFIED',
    };

Map<String, Object?> _unverifiedUserJson() => const {
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'verificationStatus': 'UNVERIFIED',
    };

/// A plain text post from someone else, for paged feeds.
Map<String, Object?> _textPost(String id) => {
      'id': id,
      'authorId': 'u-other',
      'author': {'id': 'u-other', 'username': 'meera', 'displayName': 'Meera Nair'},
      'text': 'Post $id',
      'likeCount': 0,
      'commentCount': 0,
      'isLiked': false,
      'isBookmarked': false,
      'createdAt': '2026-11-21T00:00:00.000Z',
    };

List<Map<String, Object?>> _fixturePosts() => [
      {
        'id': 'p-1',
        'authorId': 'u-me',
        'author': {
          'id': 'u-me',
          'username': 'aarav',
          'displayName': 'Aarav Sharma',
          'isCampusRep': true,
          'collegeName': 'IIT Campus',
        },
        'community': {
          'id': 'c-1',
          'name': 'Design Club',
          'color': '#5C47FA',
        },
        'text': 'Kickoff meetup tonight at #DesignLab with @meera!',
        'poll': {
          'question': 'Best spot?',
          'options': [
            {'id': 'opt-1', 'text': 'Central Library', 'votes': 10},
            {'id': 'opt-2', 'text': 'Cafe Terrace', 'votes': 5},
          ],
          'totalVotes': 15,
        },
        'likeCount': 12,
        'commentCount': 4,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-22T01:00:00.000Z',
      },
      {
        'id': 'p-2',
        'authorId': 'u-other',
        'author': {
          'id': 'u-other',
          'username': 'meera',
          'displayName': 'Meera Nair',
        },
        'text': 'Anyone joining the evening run?',
        'likeCount': 3,
        'commentCount': 0,
        'isLiked': false,
        'isBookmarked': true,
        'createdAt': '2026-11-22T00:30:00.000Z',
      },
    ];

List<Map<String, Object?>> _fixtureCommunities() => [
      {
        'id': 'c-old',
        'name': 'Robotics',
        'isJoined': true,
        'lastPostAt': '2026-11-20T08:00:00.000Z',
        'memberCount': 120,
      },
      {
        'id': 'c-new',
        'name': 'Design Club',
        'isJoined': true,
        'lastPostAt': '2026-11-22T02:00:00.000Z',
        'memberCount': 85,
      },
    ];

List<Map<String, Object?>> _fixtureComments() => [
      {
        'id': 'cm-root',
        'postId': 'p-1',
        'authorId': 'u-other',
        'author': {'id': 'u-other', 'username': 'meera', 'displayName': 'Meera Nair'},
        'text': 'Count me in!',
        'likeCount': 2,
        'isLiked': false,
        'createdAt': '2026-11-22T01:10:00.000Z',
      },
      {
        'id': 'cm-r1',
        'postId': 'p-1',
        'parentId': 'cm-root',
        'authorId': 'u-me',
        'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
        'text': 'See you at 6!',
        'likeCount': 0,
        'isLiked': false,
        'createdAt': '2026-11-22T01:12:00.000Z',
      },
      {
        'id': 'cm-r2',
        'postId': 'p-1',
        'parentId': 'cm-root',
        'authorId': 'u-other',
        'author': {'id': 'u-other', 'username': 'meera', 'displayName': 'Meera Nair'},
        'text': 'Bringing snacks.',
        'likeCount': 0,
        'isLiked': false,
        'createdAt': '2026-11-22T01:13:00.000Z',
      },
      {
        'id': 'cm-r3',
        'postId': 'p-1',
        'parentId': 'cm-r2',
        'authorId': 'u-me',
        'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
        'text': 'Awesome thanks!',
        'likeCount': 0,
        'isLiked': false,
        'createdAt': '2026-11-22T01:14:00.000Z',
      },
    ];

Future<
    ({
      ProviderContainer container,
      GoRouter router,
      _MockApiAdapter adapter,
      _MemoryDraftsStore drafts,
      _ToggleableOnline online,
    })> _pumpApp(
  WidgetTester tester, {
  SessionState? session,
  List<Map<String, Object?>>? posts,
  List<Map<String, Object?>>? communities,
  List<Map<String, Object?>>? bookmarks,
  Map<String, List<Map<String, Object?>>>? commentsByPost,
  Map<String, List<Map<String, Object?>>>? extraCommentsByPost,
  Map<String, Map<String, Object?>>? publicPostById,
  _MemoryDraftsStore? draftsStore,
  Completer<void>? postDetailGate,
  _MemoryFeedSnapshotStore? snapshots,
  bool failCommunities = false,
  Map<String, Map<String, Object?>>? feedPages,
  Map<String, Completer<void>>? feedGates,
  double rememberedOffset = 0,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final drafts = draftsStore ?? _MemoryDraftsStore();
  final online = _ToggleableOnline();
  final adapter = _MockApiAdapter(
    posts: posts ?? _fixturePosts(),
    communities: communities ?? _fixtureCommunities(),
    bookmarks: bookmarks ?? [_fixturePosts()[1]],
    commentsByPost: commentsByPost ?? {'p-1': _fixtureComments()},
    extraCommentsByPost: extraCommentsByPost ?? const {},
    publicPostById: publicPostById ?? const {},
    postDetailGate: postDetailGate,
  )
    ..failCommunities = failCommunities
    ..feedPages = feedPages
    ..feedGates.addAll(feedGates ?? const {});
  final resolvedSession =
      session ?? SessionState.signedIn(CurrentUser.fromJson(_verifiedUserJson()));

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(resolvedSession),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(snapshots ?? _MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(drafts),
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      onlineProvider.overrideWith(() => online),
      realtimeProvider.overrideWithValue(null),
      appConfigProvider.overrideWithValue(
        AppConfig.parse(const {
          'MEETIFYY_ENV': 'development',
          'MEETIFYY_API_URL': 'https://api.example.test',
          'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
          'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
          'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
        }),
      ),
      apiProvider.overrideWith(
        (ref) => MeetifyyApi(
          ApiClient(
            config: ApiConfig(
              baseUrl: Uri.parse('https://api.example.test'),
              userAgent: 'Meetifyy/test (Android)',
            ),
            credentials: store,
            onSessionExpired: () {},
            adapter: adapter,
          ),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  // Where Home was last left (Home is rebuilt there after a page outside the
  // tabs, or after the session's providers restart).
  container.read(feedScrollMemoryProvider).record(rememberedOffset);

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MeetifyyApp()),
  );
  await tester.pumpAndSettle();
  final router = container.read(appRouterProvider);
  return (
    container: container,
    router: router,
    adapter: adapter,
    drafts: drafts,
    online: online,
  );
}

/// Plays [ms] as a phone does, a frame at a time: one long pump is a stall.
Future<void> _frames(WidgetTester tester, int ms) async {
  for (var t = 0; t < ms; t += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('Home feed renders composer, sorted communities strip, rep badge, and posts; unverified sees VerificationBanner', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    expect(find.byType(PostComposer), findsOneWidget);
    expect(find.text("What's on your mind?"), findsOneWidget);
    expect(find.text('Your communities'), findsOneWidget);
    expect(find.text('Design Club'), findsWidgets);
    expect(find.text('Robotics'), findsOneWidget);

    // Design Club has a newer lastPostAt than Robotics, so it appears to the left
    final designX = tester.getTopLeft(find.descendant(of: find.byType(HomeCommunitiesStrip), matching: find.text('Design Club'))).dx;
    final roboticsX = tester.getTopLeft(find.descendant(of: find.byType(HomeCommunitiesStrip), matching: find.text('Robotics'))).dx;
    expect(designX, lessThan(roboticsX));

    expect(find.byType(PostCard), findsNWidgets(2));
    expect(find.text('Aarav Sharma'), findsOneWidget);
    expect(find.text('15 votes · Choose one to see results'), findsOneWidget);

    // Unverified user sees VerificationBanner instead of PostComposer
    final unverified = await _pumpApp(
      tester,
      session: SessionState.signedIn(CurrentUser.fromJson(_unverifiedUserJson())),
    );
    unverified.router.go('/home');
    await tester.pumpAndSettle();
    expect(find.byType(VerificationBanner), findsOneWidget);
    expect(find.byType(PostComposer), findsNothing);
  });

  testWidgets('the verify box shows only when the account is known not to be verified', (tester) async {
    Future<void> home(SessionState session) async {
      final env = await _pumpApp(tester, session: session);
      env.router.go('/home');
      await tester.pumpAndSettle();
    }

    // Still loading (no profile yet): neither the box nor the composer.
    await home(SessionState.initializing);
    expect(find.byType(VerificationBanner), findsNothing);
    expect(find.byType(PostComposer), findsNothing);

    // A saved profile from before the person verified: unconfirmed, no box.
    await home(SessionState.signedIn(CurrentUser.fromJson(_unverifiedUserJson()), fromCache: true));
    expect(find.byType(VerificationBanner), findsNothing);

    // A saved verified profile and a payload without the field.
    await home(
      SessionState.signedIn(
        CurrentUser.fromJson({
          ..._verifiedUserJson(),
          'introduction': const {'version': 1, 'completedVersion': 1, 'step': 0},
        }),
        fromCache: true,
      ),
    );
    expect(find.byType(VerificationBanner), findsNothing);
    expect(find.byType(PostComposer), findsOneWidget);

    await home(SessionState.signedIn(CurrentUser.fromJson(const {'id': 'u-me', 'username': 'aarav'})));
    expect(find.byType(VerificationBanner), findsNothing);

    // The server said not verified: the box.
    await home(SessionState.signedIn(CurrentUser.fromJson(_unverifiedUserJson())));
    expect(find.byType(VerificationBanner), findsOneWidget);
  });

  testWidgets('a communities box that fails to load leaves the feed\'s 8 px gap, not 16', (tester) async {
    // The owner saw more than 8 px between Home's boxes at times. The box
    // hides on a failed load; Home's padding around it stayed.
    final env = await _pumpApp(tester, failCommunities: true);
    env.router.go('/home');
    await tester.pumpAndSettle();
    expect(find.text('Your communities'), findsNothing);
    final composerBottom = tester.getRect(find.byType(PostComposer)).bottom;
    final firstPostTop = tester.getRect(find.byType(PostCard).first).top;
    expect(firstPostTop - composerBottom, closeTo(8, 0.5));
  });

  testWidgets('with the communities box shown, every gap on Home is 8 px', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();
    final composer = tester.getRect(find.byType(PostComposer));
    final box = tester.getRect(find.byType(HomeCommunitiesStrip));
    final cards = tester.widgetList(find.byType(PostCard)).length;
    expect(cards, greaterThanOrEqualTo(2));
    final first = tester.getRect(find.byType(PostCard).at(0));
    final second = tester.getRect(find.byType(PostCard).at(1));
    expect(box.top - composer.bottom, closeTo(8, 0.5));
    // The box's own rect includes its 8 px gap below.
    expect(first.top - box.bottom, closeTo(0, 0.5));
    expect(second.top - first.bottom, closeTo(8, 0.5));
  });

  group('the launch fetch over the saved feed (feedQuery.js refreshStaleFeedHead)', () {
    List<Post> savedOrder() => [
          for (final json in _fixturePosts().reversed) Post.fromJson(json),
        ];

    testWidgets('a saved copy fetched under a minute ago keeps its order', (tester) async {
      final snapshots = _MemoryFeedSnapshotStore()
        ..seed = savedOrder()
        ..savedFetchedAt = DateTime.now().subtract(const Duration(seconds: 20));
      final env = await _pumpApp(tester, snapshots: snapshots);
      env.router.go('/home');
      await tester.pumpAndSettle();
      expect(env.adapter.calls, contains('GET /api/posts/feed'));
      expect(env.container.read(homeFeedProvider).postIds, [for (final p in savedOrder()) p.id]);
      expect(env.container.read(homeFeedProvider).fromSnapshot, isFalse);
    });

    testWidgets('an older saved copy is replaced by the fresh order', (tester) async {
      final snapshots = _MemoryFeedSnapshotStore()
        ..seed = savedOrder()
        ..savedFetchedAt = DateTime.now().subtract(const Duration(minutes: 5));
      final env = await _pumpApp(tester, snapshots: snapshots);
      env.router.go('/home');
      await tester.pumpAndSettle();
      expect(env.container.read(homeFeedProvider).postIds, [for (final p in _fixturePosts()) p['id']]);
    });

    testWidgets('scrolled away when an older saved copy lands: the order on screen stays', (tester) async {
      // R-22: Home built at a remembered offset used to spin the scheduler
      // forever here (app_idle's idle task while the scroll settled).
      final saved = [for (var i = 20; i >= 1; i--) Post.fromJson(_textPost('k-$i'))];
      final snapshots = _MemoryFeedSnapshotStore()
        ..seed = saved
        ..savedFetchedAt = DateTime.now().subtract(const Duration(minutes: 5));
      final gate = Completer<void>();
      final env = await _pumpApp(
        tester,
        snapshots: snapshots,
        feedGates: {'': gate},
        feedPages: {
          '': {
            'posts': [for (var i = 1; i <= 20; i++) _textPost('k-$i')],
            'nextCursor': null,
          },
        },
      );
      env.router.go('/home');
      await tester.pump();
      await tester.pump();
      expect(env.container.read(homeFeedProvider).postIds, [for (final p in saved) p.id]);
      await tester.drag(find.byType(ListView).first, const Offset(0, -900));
      await tester.pump();
      expect(env.container.read(feedScrollMemoryProvider).lastOffset, greaterThan(HomeFeedController.keepPlaceBelow));
      gate.complete();
      await tester.pumpAndSettle();
      expect(env.container.read(homeFeedProvider).postIds, [for (final p in saved) p.id]);
    });
  });

  testWidgets('Home built at a remembered offset while the feed loads settles there (R-22)', (tester) async {
    final env = await _pumpApp(
      tester,
      rememberedOffset: 700,
      feedPages: {
        '': {
          'posts': [for (var i = 1; i <= 20; i++) _textPost('r-$i')],
          'nextCursor': null,
        },
      },
    );
    env.router.go('/home');
    await tester.pumpAndSettle();
    expect(env.container.read(homeFeedProvider).postIds, hasLength(20), reason: 'it settled instead of spinning');
  });

  group('a short first page (the ranked feed\'s head, 2026-11-25)', () {
    // On the I2208 the server's first page held one post and a cursor to the
    // next twenty. Home swapped that in, had nothing to scroll, never loaded
    // the rest, and saved the one post for every later launch.
    Map<String, Map<String, Object?>> headThenRest() => {
          '': {
            'posts': [_textPost('h-1')],
            'nextCursor': 'c-rest',
          },
          'c-rest': {
            'posts': [for (var i = 1; i <= 12; i++) _textPost('r-$i')],
            'nextCursor': 'c-old',
          },
          'c-old': {
            'posts': [for (var i = 1; i <= 5; i++) _textPost('o-$i')],
            'nextCursor': null,
          },
        };

    testWidgets('the refresh fills its page before it replaces the feed', (tester) async {
      final env = await _pumpApp(tester, feedPages: headThenRest());
      env.router.go('/home');
      await tester.pumpAndSettle();
      final ids = env.container.read(homeFeedProvider).postIds;
      expect(ids.take(13), ['h-1', for (var i = 1; i <= 12; i++) 'r-$i']);
      expect(env.adapter.calls, containsAllInOrder(['feed page ""', 'feed page "c-rest"']));

      // A pull keeps the feed on screen until the filled page replaces it:
      // the list never drops to the one-post head on the way.
      final lengths = <int>[];
      env.container.listen(homeFeedProvider, (_, next) => lengths.add(next.postIds.length));
      unawaited(env.container.read(homeFeedProvider.notifier).refresh());
      await tester.pumpAndSettle();
      expect(lengths, isNotEmpty);
      expect(lengths.where((n) => n < 13), isEmpty);
    });

    testWidgets('a list too short to scroll loads the next page with no spinner under the posts',
        (tester) async {
      // Three one-post pages use up the refresh's fill; the rest has to come
      // from Home noticing the end of the list is already on screen.
      final gate = Completer<void>();
      final env = await _pumpApp(tester, feedGates: {'c-4': gate}, feedPages: {
        '': {'posts': [_textPost('a-1')], 'nextCursor': 'c-2'},
        'c-2': {'posts': [_textPost('a-2')], 'nextCursor': 'c-3'},
        'c-3': {'posts': [_textPost('a-3')], 'nextCursor': 'c-4'},
        'c-4': {
          'posts': [for (var i = 4; i <= 9; i++) _textPost('a-$i')],
          'nextCursor': null,
        },
      });
      env.router.go('/home');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      expect(env.adapter.calls, contains('feed page "c-4"'));
      expect(env.container.read(homeFeedProvider).loadingMore, isTrue);
      expect(
        find.descendant(of: find.byType(HomeScreen), matching: find.byType(MeetifyySpinner)),
        findsNothing,
      );

      gate.complete();
      await tester.pumpAndSettle();
      expect(env.container.read(homeFeedProvider).postIds, [for (var i = 1; i <= 9; i++) 'a-$i']);
    });
  });

  testWidgets('Home keeps its posts after being off screen for longer than the cache time', (tester) async {
    // On the I2208 (2026-11-25) Home came back blank after several minutes on
    // other screens: no card was watching its posts, so they were dropped.
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();
    expect(find.byType(PostCard), findsNWidgets(2));

    env.router.go('/settings');
    await tester.pumpAndSettle();
    expect(find.byType(PostCard), findsNothing);
    await tester.pump(const Duration(minutes: 31));

    env.router.go('/home');
    await tester.pump();
    // The first frame back, before any refetch could answer.
    expect(find.byType(PostCard), findsNWidgets(2));
    await tester.pumpAndSettle();
    expect(find.byType(PostCard), findsNWidgets(2));
  });

  testWidgets('PostComposer expands, edits poll options, and prepends new post to Home feed', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PostComposer));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Toggle poll'));
    await tester.pumpAndSettle();

    expect(find.byType(PollEditor), findsOneWidget);
    final editables = find.byType(EditableText);
    await tester.enterText(editables.at(0), 'Lunch plans today?');
    await tester.enterText(editables.at(1), 'Canteen');
    await tester.enterText(editables.at(2), 'Food Court');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();

    expect(env.adapter.calls, contains('POST /api/posts'));
    expect(find.text('Lunch plans today?'), findsOneWidget);
  });

  testWidgets('PostCard supports like toggle, poll voting, share link copy, and report sheet', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    // Like post 1
    await tester.tap(find.bySemanticsLabel(RegExp('Like post')).first);
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/posts/p-1/like'));
    expect(find.text('13'), findsOneWidget);

    // Vote on poll option 1
    await tester.tap(find.bySemanticsLabel(RegExp('Vote for Central Library')));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/posts/p-1/vote'));
    expect(find.text('16 votes · You voted'), findsOneWidget);

    // Share sheet copies link to clipboard
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.tap(find.bySemanticsLabel('Share post').first);
    await tester.pumpAndSettle();
    // The website's share sheet: no visible title, the picker frame.
    expect(find.byType(SharePickerFrame), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
    expect(find.text('LinkedIn'), findsOneWidget);
    expect(find.text('Reddit'), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(copiedText, 'https://meetifyy.example.test/post/p-1');
    // The tile confirms and the sheet stays open, as on the website.
    expect(find.text('Copied!'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SharePickerFrame), findsNothing);

    // Open menu on Meera's post (2nd post) and file a report
    await tester.ensureVisible(find.bySemanticsLabel('More options').last);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More options').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(find.text('Report Post'), findsOneWidget);
    await tester.tap(find.text('Spam or misleading'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit Report'));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/reports'));
  });

  testWidgets('PostDetailScreen renders 2-level comments without BottomNav, expands folded replies, and submits new comment via ReplyDock', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/post/p-1');
    await tester.pumpAndSettle();

    expect(find.text('Post'), findsOneWidget);
    expect(find.byType(BottomNav), findsNothing);
    expect(find.text('Count me in!'), findsOneWidget);
    expect(find.text('View 3 replies'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View 3 replies'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Awesome thanks!'), findsOneWidget);
    expect(find.text('Hide replies'), findsOneWidget);

    // Add a new comment via ReplyDock (Send button opens once text is entered)
    await tester.enterText(find.byType(EditableText).first, 'See you all soon!');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Send comment'));
    await tester.pumpAndSettle();

    expect(env.adapter.calls, contains('POST /api/posts/p-1/comments'));
    expect(find.text('See you all soon!'), findsOneWidget);

    // 404 shows Post not found
    env.router.go('/post/missing');
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsOneWidget);
    expect(find.text('Post not found'), findsOneWidget);
  });

  testWidgets('a post opens with the keyboard closed; Comment and Reply open it', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);

    unawaited(env.router.push('/post/p-1'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.text('Reply').first);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);

    env.router.pop();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.bySemanticsLabel(RegExp('^Comments')).first);
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('PublicPostScreen renders signed-out shared post and remembers redirect intent on Log in', (tester) async {
    final env = await _pumpApp(tester, session: SessionState.signedOut);
    env.router.go('/post/p-1');
    await tester.pumpAndSettle();

    expect(find.byType(PublicPostScreen), findsOneWidget);
    expect(find.byType(Wordmark), findsOneWidget);
    expect(find.text('Meera Nair'), findsOneWidget);
    expect(find.text('Poll (2 options) · Sign in to vote'), findsOneWidget);

    await tester.tap(find.text('Log in').first);
    await tester.pumpAndSettle();
    expect(env.container.read(redirectIntentProvider).pending, '/post/p-1');
  });

  testWidgets('SavedScreen toggles expanded/compact modes and shows empty state when all unsaved', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/saved');
    await tester.pumpAndSettle();

    expect(find.text('Saved'), findsOneWidget);
    expect(find.byType(PostCard), findsOneWidget);

    // Toggle to compact view
    await tester.tap(find.bySemanticsLabel('Compact view'));
    await tester.pumpAndSettle();
    expect(find.byType(PostCard), findsNothing);
    expect(find.text('Meera Nair'), findsOneWidget);

    // Remove from saved -> immediately shows empty state
    await tester.tap(find.bySemanticsLabel('Remove from saved'));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('DELETE /api/posts/p-2/bookmark'));
    expect(find.text('Nothing saved yet'), findsOneWidget);
  });

  testWidgets('MediaGrid hides multi-media count badge and omits play button on failed/missing video poster', (tester) async {
    final mediaPosts = <Map<String, Object?>>[
      {
        'id': 'p-multi',
        'authorId': 'u-other',
        'author': {'id': 'u-other', 'username': 'ananya', 'displayName': 'Ananya Rao'},
        'text': 'Multi-media post',
        'media': [
          {'url': 'https://example.invalid/a.jpg', 'type': 'image', 'width': 800, 'height': 600},
          {'url': 'https://example.invalid/b.jpg', 'type': 'image', 'width': 800, 'height': 600},
        ],
        'likeCount': 5,
        'commentCount': 2,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-22T01:00:00.000Z',
      },
      {
        'id': 'p-vid',
        'authorId': 'u-other',
        'author': {'id': 'u-other', 'username': 'kabir', 'displayName': 'Kabir Singh'},
        'text': 'Video without thumbnail',
        'media': [
          {'url': 'https://example.invalid/clip.mp4', 'type': 'video', 'width': 1280, 'height': 720},
        ],
        'likeCount': 1,
        'commentCount': 0,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-22T00:30:00.000Z',
      },
    ];

    final env = await _pumpApp(tester, posts: mediaPosts);
    env.router.go('/home');
    await tester.pumpAndSettle();

    // No "1 / 2" number badge on multi-media posts
    expect(find.text('1 / 2'), findsNothing);

    // Scroll to video post and confirm play icon is NOT rendered over the unavailable placeholder
    await tester.drag(find.byType(ListView).first, const Offset(0, -350));
    await tester.pumpAndSettle();
    final playIcons = tester.widgetList<MeetifyyIcon>(find.byType(MeetifyyIcon)).where(
          (i) => i.icon == MeetifyyIcons.play || i.icon == MeetifyyIcons.pause,
        );
    expect(playIcons, isEmpty);
  });

  testWidgets('MediaGrid carousel sizes mixed landscape, square, and portrait items proportionally at one row height', (tester) async {
    final mixedPosts = <Map<String, Object?>>[
      {
        'id': 'p-mixed',
        'authorId': 'u-other',
        'author': {'id': 'u-other', 'username': 'ananya', 'displayName': 'Ananya Rao'},
        'text': 'Mixed aspect ratio gallery',
        'media': [
          {'url': 'https://example.invalid/wide.jpg', 'type': 'image', 'width': 1600, 'height': 900},
          {'url': 'https://example.invalid/square.jpg', 'type': 'image', 'width': 1000, 'height': 1000},
          {'url': 'https://example.invalid/tall.jpg', 'type': 'image', 'width': 900, 'height': 1200},
        ],
        'likeCount': 3,
        'commentCount': 0,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-22T01:00:00.000Z',
      },
    ];

    final env = await _pumpApp(tester, posts: mixedPosts);
    env.router.go('/home');
    await tester.pumpAndSettle();

    final wideSize = tester.getSize(find.byKey(const ValueKey('carousel-tile-p-mixed-0')));
    final squareSize = tester.getSize(find.byKey(const ValueKey('carousel-tile-p-mixed-1')));
    // Same uniform row height; wide tile is wider than square tile (~1.78x)
    expect(wideSize.height, closeTo(squareSize.height, 0.5));
    expect(wideSize.width, greaterThan(squareSize.width * 1.5));
    expect(squareSize.width, closeTo(squareSize.height, 0.5));
  });

  testWidgets('PostActions pill matches share button height and vertical alignment', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    final actions = find.byType(PostActions).first;
    final surfaces = find.descendant(of: actions, matching: find.byType(GlassSurface));
    expect(surfaces, findsNWidgets(2));

    final pillRect = tester.getRect(surfaces.at(0));
    final shareRect = tester.getRect(surfaces.at(1));
    expect(pillRect.height, closeTo(shareRect.height, 0.1));
    expect(pillRect.center.dy, closeTo(shareRect.center.dy, 0.1));
  });

  testWidgets('PostComposer expands and collapses continuously without Frame-0 snapping', (tester) async {
    final env = await _pumpApp(tester);
    // Re-enable animations to verify smooth intermediate frames on open and close
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    env.router.go('/home');
    await tester.pumpAndSettle();

    final collapsedHeight = tester.getSize(find.byType(PostComposer)).height;
    final communitiesStartTop = tester.getTopLeft(find.byType(HomeCommunitiesStrip)).dy;
    expect(collapsedHeight, closeTo(68.8, 2.5));

    // Open composer
    await tester.tap(find.byType(PostComposer));
    await tester.pump();
    // Frame 0 starts from collapsed height (no instant jump)
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(collapsedHeight, 1.0));

    // Mid-open frame: smoothly grown between collapsed and full
    await _frames(tester, 90);
    final midOpenHeight = tester.getSize(find.byType(PostComposer)).height;
    final midCommunitiesTop = tester.getTopLeft(find.byType(HomeCommunitiesStrip)).dy;
    expect(midOpenHeight, greaterThan(collapsedHeight + 10));
    expect(midCommunitiesTop - communitiesStartTop, closeTo(midOpenHeight - collapsedHeight, 1.0));

    await tester.pumpAndSettle();
    final expandedHeight = tester.getSize(find.byType(PostComposer)).height;
    expect(expandedHeight, greaterThan(midOpenHeight));

    // Close composer via tapping outside on the communities strip:
    // Frame 0 stays at expandedHeight, mid-close smoothly shrinks without snapping.
    await tester.tap(find.text('Your communities'));
    await tester.pump();
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(expandedHeight, 1.0));

    await _frames(tester, 90);
    final midCloseHeight = tester.getSize(find.byType(PostComposer)).height;
    expect(midCloseHeight, inExclusiveRange(collapsedHeight, expandedHeight));

    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(collapsedHeight, 0.5));
    expect(tester.getTopLeft(find.byType(HomeCommunitiesStrip)).dy, closeTo(communitiesStartTop, 0.5));
  });

  testWidgets('PostComposer mid-open reversal and poll toggle stay smooth and overflow-free', (tester) async {
    final env = await _pumpApp(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    env.router.go('/home');
    await tester.pumpAndSettle();

    final collapsedHeight = tester.getSize(find.byType(PostComposer)).height;

    // Open and interrupt mid-flight: must reverse cleanly without snapping up.
    await tester.tap(find.byType(PostComposer));
    await tester.pump();
    await _frames(tester, 80);
    final midOpenHeight = tester.getSize(find.byType(PostComposer)).height;
    expect(midOpenHeight, greaterThan(collapsedHeight + 8));

    await tester.tap(find.text('Your communities'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    final reversingHeight = tester.getSize(find.byType(PostComposer)).height;
    expect(reversingHeight, lessThanOrEqualTo(midOpenHeight + 4.0));

    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(collapsedHeight, 0.5));

    // Re-open, toggle poll on and off, and verify clean text entry.
    await tester.tap(find.byType(PostComposer));
    await tester.pumpAndSettle();
    final expandedNoPoll = tester.getSize(find.byType(PostComposer)).height;
    await tester.tap(find.bySemanticsLabel('Toggle poll'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PostComposer)).height, greaterThan(expandedNoPoll + 40));
    await tester.tap(find.bySemanticsLabel('Toggle poll'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(expandedNoPoll, 1.0));

    // Verify 1.3x and 2.0x text scaling with expanded composer has no overflow.
    for (final scale in [1.3, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'no overflow at text scale $scale');
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });

  testWidgets('HomeScreen keeps an 8 px vertical gap between HomeHeader buttons and PostComposer', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    final headerBottom = tester.getBottomLeft(find.byType(HomeHeader)).dy;
    final menuButtonBottom = tester.getBottomLeft(find.bySemanticsLabel('Open sidebar')).dy;
    final composerTop = tester.getTopLeft(find.byType(PostComposer)).dy;

    expect(composerTop - menuButtonBottom, closeTo(8.0, 0.01));
    expect(composerTop, greaterThan(headerBottom));
  });

  testWidgets('HomeScreen PullToRefresh positions RefreshRing below HomeHeader when pulled', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    final headerBottom = tester.getBottomLeft(find.byType(HomeHeader)).dy;
    final gesture = await tester.startGesture(const Offset(200, 320));
    for (var i = 0; i < 40; i++) {
      await gesture.moveBy(const Offset(0, 3));
      await tester.pump(const Duration(milliseconds: 16));
    }

    final ringRect = tester.getRect(find.byType(RefreshRing));
    expect(ringRect.top, greaterThan(headerBottom));

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('PostComposer character ring shows N/2000 pill on tap and auto-hides', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PostComposer));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Hello campus');
    await tester.pumpAndSettle();

    expect(find.text('12/2000'), findsNothing);
    await tester.tap(find.bySemanticsLabel('12 of 2000 characters'));
    await tester.pumpAndSettle();
    expect(find.text('12/2000'), findsOneWidget);

    // Auto-hides cleanly after the 2.6s timer elapses
    await tester.pump(const Duration(milliseconds: 2700));
    await tester.pumpAndSettle();
    expect(find.text('12/2000'), findsNothing);
  });

  testWidgets('PostDetailScreen shows CommentsSkeleton while seeded post comments load', (tester) async {
    final gate = Completer<void>();
    final env = await _pumpApp(tester, postDetailGate: gate);
    env.router.go('/home');
    await tester.pumpAndSettle();

    // Community post subtitle on Home shows the community name directly without "in "
    expect(find.textContaining('in Design Club'), findsNothing);

    // Navigate to seeded post p-1 while comments request is still in flight
    unawaited(env.router.push('/post/p-1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(CommentsSkeleton), findsOneWidget);
    expect(find.text('No comments yet. Start the conversation!'), findsNothing);

    // Complete comments request -> skeleton disappears and real comments render
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CommentsSkeleton), findsNothing);
    expect(find.text('Count me in!'), findsOneWidget);
  });

  testWidgets('PollEditor rejects duplicate options and displays remaining character counter near limit', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PostComposer));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Toggle poll'));
    await tester.pumpAndSettle();

    final editables = find.byType(EditableText);
    await tester.enterText(editables.at(1), 'Pizza');
    await tester.enterText(editables.at(2), 'pizza');
    await tester.pumpAndSettle();

    expect(find.text('Each option needs to be different'), findsOneWidget);
    expect(env.container.read(postComposerProvider).canSubmit, isFalse);

    // Typing near the 100-char limit surfaces remaining character counter (100 - 80 = 20)
    await tester.enterText(editables.at(2), 'A' * 80);
    await tester.pumpAndSettle();
    expect(find.text('20'), findsOneWidget);
    expect(find.text('Each option needs to be different'), findsNothing);
    expect(env.container.read(postComposerProvider).canSubmit, isTrue);
  });

  testWidgets('PostComposer submits structured @mentions including dots', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PostComposer));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Hey @john.d');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();

    expect(find.text('@john.doe'), findsOneWidget);
    await tester.tap(find.text('@john.doe'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();

    expect(env.adapter.lastPostBody?['text'], 'Hey @john.doe');
    expect(env.adapter.lastPostBody?['mentions'], [
      {'userId': 'u-john', 'username': 'john.doe', 'start': 4, 'end': 13},
    ]);
  });

  testWidgets('a comment held, then pulled down to refresh, loses its hold highlight on release', (tester) async {
    // Tall, so the whole post is on screen and the list is at its top.
    final env = await _pumpApp(tester);
    usePhone(tester, height: 2400);
    // The hold's shrink is skipped with reduced motion; the app's rig sets it.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    env.router.go('/post/p-1');
    await tester.pumpAndSettle();

    final comment = find.ancestor(of: find.text('Count me in!'), matching: find.byType(CommentNodeView)).first;
    // The comment's hold shrinks it to 0.985 (_CommentNodeViewState._holding).
    bool held() => tester
        .widgetList<AnimatedScale>(find.descendant(of: comment, matching: find.byType(AnimatedScale)))
        .any((w) => w.scale == 0.985);
    expect(held(), isFalse);

    final gesture = await tester.startGesture(tester.getCenter(comment));
    await tester.pump(const Duration(milliseconds: 200));
    expect(held(), isTrue, reason: 'the hold shows while the finger rests');

    // Drag down past the pull's trigger (72 px) before the long press fires.
    for (var i = 0; i < 40; i++) {
      await gesture.moveBy(const Offset(0, 4));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(held(), isFalse, reason: 'the pull took the touch; the hold must not stay');
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('CommentNode honors moderator canDelete, PostDetail persists drafts and auto-loads more comments', (tester) async {
    final drafts = _MemoryDraftsStore();
    await drafts.save('u-me', 'comment:p-1', 'Saved draft reply');

    final modComments = [
      for (var i = 0; i < 8; i++)
        {
          'id': 'cm-m-$i',
          'postId': 'p-1',
          'authorId': 'u-other-$i',
          'author': {'id': 'u-other-$i', 'username': 'user$i', 'displayName': 'User $i'},
          'text': 'Moderator-deletable comment #$i with enough content to scroll.',
          'canDelete': i == 0,
          'likeCount': 0,
          'isLiked': false,
          'createdAt': '2026-11-22T01:1$i:00.000Z',
        },
    ];
    final extraPage = [
      {
        'id': 'cm-extra-1',
        'postId': 'p-1',
        'authorId': 'u-extra',
        'author': {'id': 'u-extra', 'username': 'extra', 'displayName': 'Extra User'},
        'text': 'Loaded automatically on scroll!',
        'likeCount': 0,
        'isLiked': false,
        'createdAt': '2026-11-22T00:10:00.000Z',
      },
    ];

    final env = await _pumpApp(
      tester,
      posts: [
        {
          ..._fixturePosts()[1], // authored by u-other (not u-me)
          'id': 'p-1',
        },
      ],
      commentsByPost: {'p-1': modComments},
      extraCommentsByPost: {'p-1': extraPage},
      draftsStore: drafts,
    );
    env.router.go('/post/p-1?commentId=cm-m-0');
    await tester.pumpAndSettle();

    // Restored per-post comment draft appears in ReplyDock and Comments header is rendered
    expect(find.text('Saved draft reply'), findsOneWidget);
    expect(find.text('Comments'), findsNothing);

    // Moderator comment (cm-m-0, scrolled into view by highlightCommentId) has
    // no inline ⋯ menu button; holding the comment opens the menu with Copy,
    // Delete (via canDelete: true), and Report.
    final modCommentFinder = find.ancestor(
      of: find.textContaining('Moderator-deletable comment #0'),
      matching: find.byType(CommentNodeView),
    );
    await tester.ensureVisible(modCommentFinder);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: modCommentFinder,
        matching: find.bySemanticsLabel('More options'),
      ),
      findsNothing,
    );
    // Short tap must not open the context menu.
    await tester.tap(modCommentFinder);
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);

    // Long-press opens the popover menu with Copy, Delete, and Report.
    await tester.longPress(modCommentFinder);
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Report'), findsOneWidget);
    // Close popover menu by tapping outside
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);

    // Scroll to bottom auto-loads next comments page
    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('GET /api/posts/p-1/comments'));
    expect(find.text('Loaded automatically on scroll!'), findsOneWidget);
  });

  testWidgets('PublicPostScreen renders video note, photo/poll overflow captions, and saves redirectIntent on mount', (tester) async {
    final env = await _pumpApp(
      tester,
      session: SessionState.signedOut,
      publicPostById: {
        'p-rich': {
          'id': 'p-rich',
          'author': {'username': 'meera', 'displayName': 'Meera Nair'},
          'text': 'Campus fest highlights!',
          'gallery': [
            {'url': 'https://example.invalid/1.jpg', 'width': 800, 'height': 600},
          ],
          'imageCount': 3,
          'videoCount': 2,
          'isPoll': true,
          'pollOptions': ['Stage A', 'Stage B'],
          'pollOptionCount': 4,
        },
      },
    );
    env.router.go('/post/p-rich');
    await tester.pumpAndSettle();

    // Redirect intent saved on mount without needing a button tap
    expect(env.container.read(redirectIntentProvider).pending, '/post/p-rich');
    expect(find.text('+2 more photos in this post'), findsOneWidget);
    expect(find.text('This post contains 2 videos.'), findsOneWidget);
    expect(find.text('+2 more options'), findsOneWidget);
  });

  testWidgets('OfflineNotice announces offline/online transitions and re-tapping Home requests feedTop', (tester) async {
    final env = await _pumpApp(tester);
    env.router.go('/home');
    await tester.pumpAndSettle();

    // Silent on initial online launch
    expect(find.text("You're offline"), findsNothing);
    expect(find.text('Back online'), findsNothing);

    // Going offline announces "You're offline"
    env.online.setOnline(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text("You're offline"), findsOneWidget);

    // Returning online announces "Back online"
    env.online.setOnline(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Back online'), findsOneWidget);

    // Wait for toast to auto-dismiss before tapping BottomNav
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    // Re-tapping active Home tab bumps feedTopProvider
    final beforeTick = env.container.read(feedTopProvider);
    await tester.tap(find.descendant(of: find.byType(BottomNav), matching: find.bySemanticsLabel('Home')));
    await tester.pumpAndSettle();
    expect(env.container.read(feedTopProvider), beforeTick + 1);
  });

  testWidgets('PostComposer action buttons stagger in smoothly instead of appearing instantly', (tester) async {
    final env = await _pumpApp(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    env.router.go('/home');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PostComposer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final image = find.bySemanticsLabel('Attach image', skipOffstage: false);
    double shown() => tester.widget<FadeTransition>(find.ancestor(of: find.text('Post'), matching: find.byType(FadeTransition)).first).opacity.value;
    expect(shown(), 0, reason: 'not there at once');
    var last = 0.0;
    var between = 0;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(shown(), greaterThanOrEqualTo(last));
      last = shown();
      if (last > 0.05 && last < 0.95) between++;
    }
    expect(last, 1);
    expect(between, greaterThan(4), reason: 'they come in over several frames');
    expect(image, findsOneWidget);

    // Closing is opening played backwards.
    await tester.tap(find.text('Your communities'));
    await tester.pump();
    between = 0;
    for (var i = 0; i < 40 && find.text('Post').evaluate().isNotEmpty; i++) {
      if (shown() > 0.05 && shown() < 0.95) between++;
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(between, greaterThan(3));
    expect(find.text('Post'), findsNothing);
  });
}
