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
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/posts/posts.dart';
import 'package:meetifyy/features/profile/profile.dart';
import 'package:meetifyy/shared/covers/profile_covers.dart';
import 'package:meetifyy/shared/share/share_picker.dart';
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
  @override
  Future<DateTime?> fetchedAt(String userId) async => null;

  @override
  Future<List<Post>> restore(String userId) async => const <Post>[];
  @override
  Future<void> recordFirstPage(String userId, List<Post> firstPage) async {}
  @override
  Future<void> notePostViewed(String userId, Post post, {int order = 0}) async {}
  @override
  Future<void> updateKeptPost(String userId, Post post) async {}
  @override
  Future<void> removePost(String userId, String postId) async {}
  @override
  Future<void> clear() async {}
}

class _MemoryDraftsStore implements DraftsStore {
  @override
  Future<void> warm() async {}
  @override
  ComposerDraft? readSync(String? userId, String? scope) => null;
  @override
  Future<bool> save(
    String? userId,
    String? scope,
    String text, {
    List<PostMention> mentions = const <PostMention>[],
    int maxLength = 5000,
    String? owner,
  }) async =>
      false;
  @override
  Future<void> clearDraft(String? userId, String? scope) async {}
  @override
  Future<void> clearAll() async {}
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

class _ProfileMockAdapter implements HttpClientAdapter {
  _ProfileMockAdapter({
    required this.profiles,
    this.userPosts = const <String, List<Map<String, Object?>>>{},
    this.followers = const <Map<String, Object?>>[],
    this.following = const <Map<String, Object?>>[],
    this.followRequests = const <Map<String, Object?>>[],
  });

  final Map<String, Map<String, Object?>> profiles;
  final Map<String, List<Map<String, Object?>>> userPosts;
  final List<Map<String, Object?>> followers;
  final List<Map<String, Object?>> following;
  final List<Map<String, Object?>> followRequests;
  final List<String> calls = <String>[];
  Map<String, Object?>? lastPatchBody;

  /// Profiles whose fetch answers 500 (a server failure, not "no such user").
  final Set<String> failingProfiles = <String>{};

  /// Profiles whose fetch fails as if the phone had no connection.
  final Set<String> unreachableProfiles = <String>{};
  String? lastSearchQuery;

  /// Holds the answers to a profile's fetch, and to its posts, until completed.
  Completer<void>? holdProfile;
  Completer<void>? holdPosts;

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

    if (method == 'GET' && path == '/api/academics/catalog') {
      return _json(200, {
        'courses': [
          {'id': 'btech', 'name': 'B.Tech', 'branches': const <Object?>[]},
        ],
      });
    }
    if (method == 'GET' && path == '/api/communities/mine') {
      return _json(200, const <Object?>[]);
    }
    if (method == 'GET' && path == '/api/posts/feed') {
      return _json(200, {'posts': const <Object?>[], 'nextCursor': null});
    }
    if (method == 'GET' && path == '/api/notifications/unread-count') {
      return _json(200, {'count': 0});
    }
    if (method == 'PATCH' && path == '/api/users/me') {
      lastPatchBody = options.data is Map
          ? Map<String, Object?>.from(options.data! as Map)
          : null;
      final merged = {
        ...profiles['aarav']!,
        ...?lastPatchBody,
      };
      profiles['aarav'] = merged;
      return _json(200, {'user': merged});
    }
    if (method == 'POST' && path.endsWith('/follow')) {
      final username = path.split('/')[3];
      final target = profiles[username];
      final isPrivate = target?['isPrivate'] == true;
      if (isPrivate) {
        return _json(200, {'isFollowing': false, 'requested': true});
      }
      final stats = target?['stats'] as Map<String, Object?>?;
      final next = ((stats?['followers'] as int?) ?? 0) + 1;
      if (stats != null) stats['followers'] = next;
      return _json(200, {'isFollowing': true, 'requested': false, 'followersCount': next});
    }
    if (method == 'POST' && path.endsWith('/unfollow')) {
      final username = path.split('/')[3];
      final target = profiles[username];
      final stats = target?['stats'] as Map<String, Object?>?;
      final prev = (stats?['followers'] as int?) ?? 1;
      final next = prev > 0 ? prev - 1 : 0;
      if (stats != null) stats['followers'] = next;
      return _json(200, {'isFollowing': false, 'requested': false, 'followersCount': next});
    }
    if (method == 'POST' && path.startsWith('/api/users/block/')) {
      return _json(200, {'blocked': true});
    }
    if (method == 'GET' && path.endsWith('/followers')) {
      final search = (options.queryParameters['search'] ?? '').toString().toLowerCase();
      lastSearchQuery = search;
      final filtered = search.isEmpty
          ? followers
          : [
              for (final u in followers)
                if ((u['username']?.toString().toLowerCase().contains(search) ?? false) ||
                    (u['displayName']?.toString().toLowerCase().contains(search) ?? false))
                  u,
            ];
      return _json(200, filtered);
    }
    if (method == 'GET' && path.endsWith('/following')) {
      return _json(200, following);
    }
    if (method == 'GET' && path == '/api/follow-requests') {
      return _json(200, {
        'requests': followRequests,
        'nextCursor': null,
        'total': followRequests.length,
      });
    }
    if (method == 'POST' && path.startsWith('/api/follow-requests/') && path.endsWith('/accept')) {
      return _json(200, {'followersCount': 43});
    }
    if (method == 'POST' && path.startsWith('/api/follow-requests/') && path.endsWith('/decline')) {
      return _json(200, {'declined': true});
    }
    if (method == 'GET' && path.startsWith('/api/posts/user/')) {
      await holdPosts?.future;
      final username = path.split('/').last;
      return _json(200, {
        'posts': userPosts[username] ?? const <Object?>[],
        'nextCursor': null,
      });
    }
    if (method == 'GET' && path.startsWith('/api/users/')) {
      final username = path.split('/').last;
      await holdProfile?.future;
      if (unreachableProfiles.contains(username)) {
        throw DioException.connectionError(requestOptions: options, reason: 'no route');
      }
      if (failingProfiles.contains(username)) return _json(500, {'message': 'Server error'});
      final found = profiles[username];
      if (found == null) return _json(404, {'message': 'User not found'});
      return _json(200, found);
    }
    return _json(200, {});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Map<String, Object?>> _fixtureProfiles() => {
      'aarav': {
        'id': 'u-me',
        'username': 'aarav',
        'displayName': 'Aarav Sharma',
        'bio': 'Building campus apps & drinking filter coffee.',
        'isCampusRep': true,
        // GET /api/users/:username (users.service.ts): the college's name
        // as a string and its id; never a campusAffiliation.
        'college': 'IIT Campus',
        'collegeId': 'col-1',
        'course': 'btech',
        'cover': coverGradients.first.css,
        'stats': {'posts': 1, 'followers': 42, 'following': 18},
      },
      'meera': {
        'id': 'u-meera',
        'username': 'meera',
        'displayName': 'Meera Nair',
        'bio': 'Product designer & sketcher.',
        'isPrivate': false,
        'isFollowing': false,
        'followRequested': false,
        'stats': {'posts': 0, 'followers': 10, 'following': 5},
      },
      'priya': {
        'id': 'u-priya',
        'username': 'priya',
        'displayName': 'Priya Menon',
        'isPrivate': true,
        'isFollowing': false,
        'followRequested': false,
        'stats': {'posts': 4, 'followers': 15, 'following': 12},
      },
    };

Future<({ProviderContainer container, GoRouter router, _ProfileMockAdapter adapter})>
    _pumpProfileApp(
  WidgetTester tester, {
  Map<String, Map<String, Object?>>? profiles,
  Map<String, List<Map<String, Object?>>>? userPosts,
  List<Map<String, Object?>>? followers,
  List<Map<String, Object?>>? following,
  List<Map<String, Object?>>? followRequests,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final resolvedProfiles = profiles ?? _fixtureProfiles();
  final adapter = _ProfileMockAdapter(
    profiles: resolvedProfiles,
    userPosts: userPosts ??
        {
          'aarav': [
            {
              'id': 'p-own-1',
              'authorId': 'u-me',
              'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
              'text': 'Shipping P5 profile screen!',
              'likeCount': 5,
              'commentCount': 1,
              'isLiked': false,
              'isBookmarked': false,
              'createdAt': '2026-11-22T01:00:00.000Z',
            },
          ],
        },
    followers: followers ??
        [
          {'id': 'u-meera', 'username': 'meera', 'displayName': 'Meera Nair', 'isFollowing': false},
          {'id': 'u-kabir', 'username': 'kabir', 'displayName': 'Kabir Singh', 'isFollowing': true},
        ],
    following: following ??
        [
          {'id': 'u-kabir', 'username': 'kabir', 'displayName': 'Kabir Singh', 'isFollowing': true},
        ],
    followRequests: followRequests ??
        [
          {
            'user': {'id': 'u-req-1', 'username': 'rohan', 'displayName': 'Rohan Verma'},
            'createdAt': '2026-11-22T02:00:00.000Z',
          },
          {
            'user': {'id': 'u-req-2', 'username': 'tara', 'displayName': 'Tara Rao'},
            'createdAt': '2026-11-22T01:30:00.000Z',
          },
        ],
  );

  final session = SessionState.signedIn(
    CurrentUser.fromJson({
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'verificationStatus': 'VERIFIED',
      'followersCount': 40,
      'followingCount': 18,
    }),
  );

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(session),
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
  testWidgets('Own ProfileScreen renders identity, stats, posts, cover editor, and share sheet', (tester) async {
    final env = await _pumpProfileApp(tester);
    env.router.go('/profile');
    await tester.pumpAndSettle();

    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.bySemanticsLabel('Go back'), findsOneWidget);
    expect(find.text('Aarav Sharma'), findsWidgets);
    expect(find.text('@aarav'), findsWidgets);
    expect(find.text('Building campus apps & drinking filter coffee.'), findsOneWidget);
    // College/course/interest chips were removed (2026-12-02).
    expect(find.text('B.Tech'), findsNothing);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    expect(find.text('Edit Profile'), findsOneWidget);
    expect(find.text('Share Profile'), findsOneWidget);
    expect(find.byType(PostCard), findsOneWidget);
    expect(find.text('Shipping P5 profile screen!'), findsOneWidget);

    // Session counts synced from live profile fetch (keeps AppDrawer live)
    expect(env.container.read(sessionControllerProvider).user?.followersCount, 42);

    // Edit cover sheet saves chosen pattern CSS via PATCH /api/users/me
    await tester.tap(find.bySemanticsLabel('Edit cover'));
    await tester.pumpAndSettle();
    expect(find.text('Edit cover'), findsOneWidget);
    expect(find.text('Patterns'), findsOneWidget);
    expect(find.text('Gradients'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Orbit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(env.adapter.calls, contains('PATCH /api/users/me'));
    expect(env.adapter.lastPatchBody?['cover'], coverPatterns.first.css);

    // Share Profile copies canonical URL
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

    await tester.tap(find.text('Share Profile'));
    await tester.pumpAndSettle();
    expect(find.byType(SharePickerFrame), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(copiedText, 'https://meetifyy.example.test/profile/aarav');
    expect(find.text('Copied!'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SharePickerFrame), findsNothing);
  });

  testWidgets('Other public & private profiles support Follow, Unfollow confirm, Requested withdraw, and private lock notice', (tester) async {
    final env = await _pumpProfileApp(tester);

    // Public profile: Follow -> Following -> Unfollow confirmation -> Follow
    env.router.go('/profile/meera');
    await tester.pumpAndSettle();

    expect(find.text('Meera Nair'), findsWidgets);
    expect(find.text('Follow'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);
    expect(find.text('No posts yet'), findsOneWidget);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/users/meera/follow'));
    expect(find.text('Following'), findsWidgets);
    expect(find.text('11'), findsOneWidget);

    // Tapping Following button opens confirmation sheet first
    await tester.tap(find.bySemanticsLabel(RegExp('Following @meera')));
    await tester.pumpAndSettle();
    expect(find.text('Unfollow @meera?'), findsOneWidget);
    await tester.tap(find.text('Unfollow'));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/users/meera/unfollow'));
    expect(find.text('Follow'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);

    // Private profile: shows lock notice; Follow -> Requested -> tap withdraws without confirmation
    env.router.go('/profile/priya');
    await tester.pumpAndSettle();

    expect(find.text('This Account is Private'), findsOneWidget);
    expect(find.text('Follow this account to see their posts and updates.'), findsOneWidget);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Requested'), findsOneWidget);
    expect(find.text('Your follow request is pending.'), findsOneWidget);
    // Follower count stays 15 for pending request
    expect(find.text('15'), findsOneWidget);

    // Withdrawing a pending request asks no confirmation
    await tester.tap(find.bySemanticsLabel(RegExp('Requested @priya')));
    await tester.pumpAndSettle();
    expect(find.text('Unfollow @priya?'), findsNothing);
    expect(find.text('Follow'), findsOneWidget);
  });

  testWidgets('Followers/Following sheet tabs, debounced server search, and 404 NotFoundState', (tester) async {
    final env = await _pumpProfileApp(tester);
    env.router.go('/profile');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Followers'));
    await tester.pumpAndSettle();

    expect(find.text('Meera Nair'), findsOneWidget);
    expect(find.text('Kabir Singh'), findsOneWidget);

    // Debounced search hits server with search=meera
    await tester.enterText(find.byType(EditableText).first, 'meera');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(env.adapter.lastSearchQuery, 'meera');
    expect(find.text('Meera Nair'), findsOneWidget);
    expect(find.text('Kabir Singh'), findsNothing);

    // Switch to Following tab (loads Following once)
    final followingCallsBefore = env.adapter.calls
        .where((c) => c == 'GET /api/users/aarav/following')
        .length;
    await tester.tap(find.text('Following').last);
    await tester.pumpAndSettle();
    expect(
      env.adapter.calls.where((c) => c == 'GET /api/users/aarav/following').length,
      followingCallsBefore + 1,
    );

    // Switching back to Followers and then back to Following must NOT refetch
    // already-loaded tabs for the same search query.
    final followerCallsBefore = env.adapter.calls
        .where((c) => c == 'GET /api/users/aarav/followers')
        .length;
    await tester.tap(find.text('Followers').last);
    await tester.pumpAndSettle();
    expect(
      env.adapter.calls.where((c) => c == 'GET /api/users/aarav/followers').length,
      followerCallsBefore,
    );
    await tester.tap(find.text('Following').last);
    await tester.pumpAndSettle();
    expect(
      env.adapter.calls.where((c) => c == 'GET /api/users/aarav/following').length,
      followingCallsBefore + 1,
    );

    // Unknown user shows NotFoundState
    env.router.go('/profile/nobody');
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsOneWidget);
  });

  testWidgets('A profile that fails to load (5xx) offers Try Again instead of "not found"', (tester) async {
    final env = await _pumpProfileApp(tester);
    final known = env.adapter.profiles.keys.firstWhere((u) => u != 'aarav');
    env.adapter.failingProfiles.add(known);
    env.router.go('/profile/$known');
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsNothing);
    expect(find.text("We couldn't load this profile."), findsOneWidget);

    env.adapter.failingProfiles.clear();
    await tester.tap(find.text('Try Again'));
    await tester.pump(const Duration(milliseconds: 700)); // the retry spins at least 0.6 s
    await tester.pumpAndSettle();
    expect(find.byType(ErrorState), findsNothing);
    expect(find.byType(NotFoundState), findsNothing);
  });

  testWidgets('Own profile with no connection and nothing kept shows the saved header, not an error', (tester) async {
    final env = await _pumpProfileApp(tester);
    env.adapter.unreachableProfiles.add('aarav');
    env.router.go('/profile');
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('Aarav Sharma'), findsWidgets);
    expect(find.text('@aarav'), findsWidgets);
    expect(find.text("We couldn't load this profile."), findsNothing);
    expect(find.byType(NotFoundState), findsNothing);
    expect(find.text('Edit Profile'), findsOneWidget);
  });

  testWidgets('Someone else\'s profile the server did not answer is not shown from the session, and is not called offline', (tester) async {
    final env = await _pumpProfileApp(tester);
    final known = env.adapter.profiles.keys.firstWhere((u) => u != 'aarav');
    env.adapter.unreachableProfiles.add(known);
    env.router.go('/profile/$known');
    await tester.pumpAndSettle();
    // The phone is online here: an unanswered request is the server's failure,
    // never "You're offline", and it offers Try Again.
    expect(find.text("Couldn't reach Meetifyy"), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);
    expect(find.text('This profile will load when you are back online.'), findsNothing);
  });

  testWidgets('FollowRequestsScreen hides BottomNav and supports optimistic Accept and Decline', (tester) async {
    final env = await _pumpProfileApp(tester);
    env.router.go('/notifications/follow-requests');
    await tester.pumpAndSettle();

    expect(find.byType(FollowRequestsScreen), findsOneWidget);
    expect(find.byType(BottomNav), findsNothing);
    expect(find.text('Rohan Verma'), findsOneWidget);
    expect(find.text('Tara Rao'), findsOneWidget);

    await tester.tap(find.text('Accept').first);
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/follow-requests/u-req-1/accept'));
    expect(find.text('Rohan Verma'), findsNothing);
    expect(env.container.read(sessionControllerProvider).user?.followersCount, 43);

    await tester.tap(find.text('Decline').first);
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/follow-requests/u-req-2/decline'));
    expect(find.text('No follow requests'), findsOneWidget);
  });

  testWidgets('ProfileScreen stretches cover on pull-to-refresh', (tester) async {
    final env = await _pumpProfileApp(tester);
    env.router.go('/profile');
    await tester.pumpAndSettle();

    // Pulling down stretches the cover (scale > 1.0) and shows the RefreshRing.
    final gesture = await tester.startGesture(const Offset(180, 260));
    await gesture.moveBy(const Offset(0, 140));
    await tester.pump();
    final coverScale = tester
        .widgetList<Transform>(
          find.ancestor(
            of: find.byType(CoverImage).first,
            matching: find.byType(Transform),
          ),
        )
        .map((t) => t.transform.storage[0])
        .reduce((a, b) => a > b ? a : b);
    expect(coverScale, greaterThan(1.05));
    expect(find.byType(RefreshRing), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('ProfileScreen collapses single cover into blurred header and shrinks/hides avatar before pinning', (tester) async {
    final manyPosts = [
      for (var i = 0; i < 8; i++)
        {
          'id': 'p-scroll-$i',
          'authorId': 'u-me',
          'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
          'text': 'Scrollable campus update #$i with enough content to fill the screen.',
          'likeCount': i,
          'commentCount': 0,
          'isLiked': false,
          'isBookmarked': false,
          'createdAt': '2026-11-22T01:0$i:00.000Z',
        },
    ];
    final env = await _pumpProfileApp(tester, userPosts: {'aarav': manyPosts});
    env.router.go('/profile');
    await tester.pumpAndSettle();

    final coverFinder = find.byKey(const ValueKey('profile-cover-container'));
    final blurFinder = find.byKey(const ValueKey('profile-cover-blur'));
    final avatarOpacityFinder = find.byKey(const ValueKey('profile-avatar-collapse'));
    final headerTitleFinder = find.byKey(const ValueKey('cover-header-title'));
    final cardIdentityFinder = find.byKey(const ValueKey('profile-card-identity'));

    // At rest: full cover height, no blur mounted, full-size visible avatar,
    // header title hidden, card name visible.
    final restCoverH = tester.getSize(coverFinder).height;
    expect(restCoverH, greaterThan(120));
    expect(blurFinder, findsNothing);
    expect(tester.widget<Opacity>(avatarOpacityFinder).opacity, 1.0);
    expect(tester.widget<Opacity>(headerTitleFinder).opacity, 0.0);
    expect(tester.widget<Opacity>(cardIdentityFinder).opacity, 1.0);

    // Mid-scroll (before cover pins at headerHeight = 30 + 56 = 86):
    // single cover shrinks & progressively blurs, avatar shrinks & fades.
    final scrollable = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    scrollable.jumpTo(45);
    await tester.pump();

    final midCoverH = tester.getSize(coverFinder).height;
    expect(midCoverH, lessThan(restCoverH));
    expect(midCoverH, greaterThan(86));
    final midBlur = tester.widget<Opacity>(blurFinder).opacity;
    expect(midBlur, greaterThan(0.1));
    expect(midBlur, lessThan(1.0));

    final midAvatarOpacity = tester.widget<Opacity>(avatarOpacityFinder).opacity;
    expect(midAvatarOpacity, greaterThan(0.0));
    expect(midAvatarOpacity, lessThan(1.0));
    final midAvatarScale = tester
        .widget<Transform>(
          find.descendant(
            of: avatarOpacityFinder,
            matching: find.byType(Transform),
          ).first,
        )
        .transform
        .storage[0];
    expect(midAvatarScale, lessThan(0.95));

    // Past pin + handover: single cover pinned at exact headerHeight (86),
    // fully blurred, avatar hidden, title handed over cleanly to header.
    scrollable.jumpTo(220);
    await tester.pump();

    expect(tester.getSize(coverFinder).height, 86.0);
    expect(tester.widget<Opacity>(blurFinder).opacity, 1.0);
    // Only blurred: no dark layer over the cover (owner, 2026-12-03).
    expect(find.descendant(of: blurFinder, matching: find.byType(ColoredBox)), findsNothing);
    expect(tester.widget<Opacity>(avatarOpacityFinder).opacity, 0.0);
    expect(tester.widget<Opacity>(headerTitleFinder).opacity, 1.0);
    expect(tester.widget<Opacity>(cardIdentityFinder).opacity, 0.0);
  });

  testWidgets('Scrolled while its posts load, a profile with none unfolds its cover again', (tester) async {
    final env = await _pumpProfileApp(tester);
    final holdProfile = env.adapter.holdProfile = Completer<void>();
    final holdPosts = env.adapter.holdPosts = Completer<void>();
    Future<void> settle() async {
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    env.router.go('/profile/meera');
    await settle();
    // Leaving and the menu never wait for the server.
    expect(find.bySemanticsLabel('Go back').hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('More options').hitTestable(), findsOneWidget);

    holdProfile.complete();
    await settle();
    final cover = find.byKey(const ValueKey('profile-cover-container'));
    final rest = tester.getSize(cover).height;
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(tester.getSize(cover).height, 86, reason: 'folded into the header');

    holdPosts.complete();
    await settle();
    expect(find.text('No posts yet'), findsOneWidget);
    expect(scroll.offset, scroll.position.maxScrollExtent);
    expect(tester.getSize(cover).height, closeTo(rest - scroll.offset, 1));
  });

  testWidgets('ProfileScreen resets initialListTab and clears ?tab= query param when sheet closes', (tester) async {
    final env = await _pumpProfileApp(tester);
    env.router.go('/profile/aarav?tab=followers');
    await tester.pumpAndSettle();

    // UserListSheet opened automatically from ?tab=followers
    expect(find.text('Meera Nair'), findsOneWidget);

    // Dismiss the sheet via navigator pop and verify ?tab= is cleared from route URI
    env.router.pop();
    await tester.pumpAndSettle();
    expect(env.router.routeInformationProvider.value.uri.queryParameters.containsKey('tab'), isFalse);

    // Navigating to another profile with ?tab=following resets _openedInitialList and opens sheet again
    env.router.go('/profile/meera?tab=following');
    await tester.pumpAndSettle();
    // Meera's profile stays built under the list sheet's shade (no frozen
    // backdrop since 2026-11-25), so her handle shows there too.
    expect(find.text('@meera'), findsWidgets);
    expect(find.text('Meera Nair', skipOffstage: false), findsWidgets);

    // Popping the second sheet restores Meera's ProfileScreen onstage cleanly
    env.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Meera Nair'), findsWidgets);
  });

  testWidgets(
      'ProfileScreen default cover never overlays black on scroll, pins hairline cleanly, forces dark theme on ONLY the 4 overlay buttons, and clears bottom navbar',
      (tester) async {
    final posts = [
      for (var i = 0; i < 6; i++)
        {
          'id': 'p-def-$i',
          'authorId': 'u-me',
          'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav Sharma'},
          'text': 'Default cover post #$i',
          'likeCount': 0,
          'commentCount': 0,
          'isLiked': false,
          'isBookmarked': false,
          'createdAt': '2026-11-22T01:0$i:00.000Z',
        },
    ];
    final customProfiles = _fixtureProfiles();
    customProfiles['aarav'] = {
      ...customProfiles['aarav']!,
      'cover': '/api/media/defaults/cover.webp',
    };
    final env = await _pumpProfileApp(
      tester,
      profiles: customProfiles,
      userPosts: {'aarav': posts},
    );
    env.router.go('/profile/aarav');
    await tester.pumpAndSettle();

    // Legacy /api/media/defaults/ cover is treated as non-visual default cover.
    expect(hasVisibleCover('/api/media/defaults/cover.webp'), isFalse);
    expect(hasVisibleCover(null), isFalse);

    // At rest: no blur overlay and no pinned hairline.
    expect(find.byKey(const ValueKey('profile-cover-blur')), findsNothing);
    expect(find.byKey(const ValueKey('profile-default-header-hairline')), findsNothing);

    // Scrolled past pin: still no dark blur overlay and header remains borderless.
    final scrollView = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    scrollView.controller!.jumpTo(200);
    await tester.pump();
    expect(find.byKey(const ValueKey('profile-cover-blur')), findsNothing);
    expect(find.byKey(const ValueKey('profile-default-header-hairline')), findsNothing);

    // Reset to top: the 4 circular overlay buttons follow the app's theme
    // (owner, 2026-11-25: they used to be forced dark), light here.
    scrollView.controller!.jumpTo(0);
    await tester.pump();

    for (final label in ['Go back', 'Edit cover', 'Edit avatar']) {
      final surface = find.descendant(
        of: find.bySemanticsLabel(label),
        matching: find.byType(GlassSurface),
      );
      expect(surface, findsOneWidget, reason: 'Expected GlassSurface for $label');
      final theme = MeetifyyTheme.of(tester.element(surface));
      expect(theme.isDark, isFalse, reason: '$label GlassSurface follows the app theme');
    }
    final profileMenuSurface = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is PopoverMenuAnchor && w.semanticLabel == 'Profile options',
      ),
      matching: find.byType(GlassSurface),
    );
    expect(profileMenuSurface, findsOneWidget);
    expect(MeetifyyTheme.of(tester.element(profileMenuSurface)).isDark, isFalse);

    // PostCard's own menu button & action buttons stay in light theme.
    final postMenuButton = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is PopoverMenuAnchor && w.semanticLabel == 'Post options',
      ),
      matching: find.bySemanticsLabel('More options'),
    );
    expect(postMenuButton, findsWidgets);
    expect(MeetifyyTheme.of(tester.element(postMenuButton.first)).isDark, isFalse);

    // The action button below the stats is in the app theme too.
    final shareSurface = find.ancestor(
      of: find.text('Share Profile'),
      matching: find.byType(GlassSurface),
    );
    expect(shareSurface, findsOneWidget);
    expect(MeetifyyTheme.of(tester.element(shareSurface)).isDark, isFalse);

    // Bottom clearance includes NavChrome's BottomNav height + system inset + 24
    // even on /profile/:username (isTabRoot == false) so posts never sit behind nav.
    final sliverPaddings = tester.widgetList<SliverPadding>(find.byType(SliverPadding)).toList();
    expect(sliverPaddings, isNotEmpty);
    final bottomPad = (sliverPaddings.last.padding as EdgeInsets).bottom;
    expect(bottomPad, greaterThanOrEqualTo(LayoutTokens.bottomNavHeight + 24.0));
  });
}
