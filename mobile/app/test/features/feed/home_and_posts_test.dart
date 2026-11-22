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
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _AlwaysOnline extends OnlineStatus {
  @override
  bool build() => true;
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
  final Map<String, List<Post>> byUser = <String, List<Post>>{};

  @override
  Future<List<Post>> restore(String userId) async => byUser[userId] ?? const <Post>[];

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
    this.postDetailGate,
  });

  final List<Map<String, Object?>> posts;
  final List<Map<String, Object?>> communities;
  final List<Map<String, Object?>> bookmarks;
  final Map<String, List<Map<String, Object?>>> commentsByPost;
  final Completer<void>? postDetailGate;
  final List<String> calls = <String>[];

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
      return _json(200, communities);
    }
    if (method == 'GET' && path == '/api/posts/feed') {
      return _json(200, {'posts': posts, 'nextCursor': null});
    }
    if (method == 'GET' && path == '/api/posts/bookmarks') {
      return _json(200, {'posts': bookmarks, 'nextCursor': null});
    }
    if (method == 'POST' && path == '/api/posts') {
      final body = options.data is Map ? Map<String, Object?>.from(options.data! as Map) : <String, Object?>{};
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
    if (method == 'POST' && path.endsWith('/comments')) {
      final body = options.data is Map ? Map<String, Object?>.from(options.data! as Map) : <String, Object?>{};
      return _json(201, {
        'id': 'c-new',
        'postId': 'p-1',
        'parentId': body['parentId'],
        'authorId': 'u-me',
        'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
        'text': body['text'] ?? '',
        'likeCount': 0,
        'isLiked': false,
        'createdAt': '2026-11-22T03:05:00.000Z',
      });
    }
    if (method == 'GET' && path.startsWith('/api/share/post/')) {
      final id = path.split('/').last;
      if (id == 'missing') return _json(404, {'message': 'Not found'});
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

Future<({ProviderContainer container, GoRouter router, _MockApiAdapter adapter})> _pumpApp(
  WidgetTester tester, {
  SessionState? session,
  List<Map<String, Object?>>? posts,
  List<Map<String, Object?>>? communities,
  List<Map<String, Object?>>? bookmarks,
  Map<String, List<Map<String, Object?>>>? commentsByPost,
  Completer<void>? postDetailGate,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final adapter = _MockApiAdapter(
    posts: posts ?? _fixturePosts(),
    communities: communities ?? _fixtureCommunities(),
    bookmarks: bookmarks ?? [_fixturePosts()[1]],
    commentsByPost: commentsByPost ?? {'p-1': _fixtureComments()},
    postDetailGate: postDetailGate,
  );
  final resolvedSession =
      session ?? SessionState.signedIn(CurrentUser.fromJson(_verifiedUserJson()));

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(resolvedSession),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      onlineProvider.overrideWith(_AlwaysOnline.new),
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

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MeetifyyApp()),
  );
  await tester.pumpAndSettle();
  final router = container.read(appRouterProvider);
  return (container: container, router: router, adapter: adapter);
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
    expect(find.text('Share Post'), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(copiedText, 'https://meetifyy.app/post/p-1');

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
    expect(collapsedHeight, closeTo(60.13, 2.5));

    // Open composer
    await tester.tap(find.byType(PostComposer));
    await tester.pump();
    // Frame 0 starts from collapsed height (no instant jump)
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(collapsedHeight, 1.0));

    // Mid-open frame: smoothly grown between collapsed and full
    await tester.pump(const Duration(milliseconds: 90));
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

    await tester.pump(const Duration(milliseconds: 90));
    final midCloseHeight = tester.getSize(find.byType(PostComposer)).height;
    expect(midCloseHeight, inExclusiveRange(collapsedHeight, expandedHeight));

    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PostComposer)).height, closeTo(collapsedHeight, 0.5));
    expect(tester.getTopLeft(find.byType(HomeCommunitiesStrip)).dy, closeTo(communitiesStartTop, 0.5));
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
}
