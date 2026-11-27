import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:meetifyy/core/feedback/toasts.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/app_directories.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/campus/campus.dart';
import 'package:meetifyy/features/communities/communities.dart';
import 'package:meetifyy/features/feed/widgets/home_communities_strip.dart';
import 'package:meetifyy/shared/share/share_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Finder _pressable(String label) =>
    find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label);

class _ToggleableOnline extends OnlineStatus {
  @override
  bool build() => true;

  void setOnline(bool value) => state = value;
}

class _FakeRealtimeService implements RealtimeService {
  final StreamController<SocketEvent> _events =
      StreamController<SocketEvent>.broadcast();
  final StreamController<SocketLifecycle> _lifecycle =
      StreamController<SocketLifecycle>.broadcast();
  final List<(String, List<Object?>)> emitted = <(String, List<Object?>)>[];

  @override
  bool get connected => true;

  @override
  String? get transport => 'websocket';

  @override
  Stream<SocketEvent> get events => _events.stream;

  @override
  Stream<SocketLifecycle> get lifecycle => _lifecycle.stream;

  @override
  void emit(String event, [List<Object?> args = const []]) {
    emitted.add((event, args));
  }

  @override
  Future<List<Object?>> emitWithAck(
    String event, [
    List<Object?> args = const [],
    Duration? timeout,
  ]) async {
    emitted.add((event, args));
    return const [];
  }

  void pushEvent(String name, Object? data) {
    _events.add(SocketEvent(name, data == null ? const [] : [data]));
  }

  Future<void> disposeFake() async {
    await _events.close();
    await _lifecycle.close();
  }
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

class _MockCommunitiesApiAdapter implements HttpClientAdapter {
  _MockCommunitiesApiAdapter({
    required this.myCommunities,
    required this.exploreCommunities,
    this.recommendations = const <Map<String, Object?>>[],
    Map<String, Map<String, Object?>>? detailsById,
    Map<String, List<Map<String, Object?>>>? postsByCommunity,
    Map<String, List<Map<String, Object?>>>? requestsByCommunity,
    this.permissions = const <Map<String, Object?>>[],
    this.failMine = false,
    this.failExplore = false,
    this.failSearch = false,
  })  : detailsById = detailsById ?? <String, Map<String, Object?>>{},
        postsByCommunity =
            postsByCommunity ?? <String, List<Map<String, Object?>>>{},
        requestsByCommunity =
            requestsByCommunity ?? <String, List<Map<String, Object?>>>{};

  final List<Map<String, Object?>> myCommunities;
  final List<Map<String, Object?>> exploreCommunities;
  final List<Map<String, Object?>> recommendations;
  final Map<String, Map<String, Object?>> detailsById;
  final Map<String, List<Map<String, Object?>>> postsByCommunity;
  final Map<String, List<Map<String, Object?>>> requestsByCommunity;
  final List<Map<String, Object?>> permissions;
  bool failMine;
  bool failExplore;
  bool failSearch;

  final List<String> calls = <String>[];
  Map<String, Object?>? lastCreateBody;
  String? lastCreateIdempotencyKey;
  Map<String, Object?>? lastUpdateBody;
  String? lastPostText;
  String? lastPostCommunityId;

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
    final qp = options.queryParameters;
    calls.add('$method $path');

    if (method == 'POST' && path == '/api/media/presigned-url') {
      return _json(200, {
        'uploadUrl': '/api/media/direct-upload?key=communities/default-icon.png',
        'publicUrl': '/api/media/communities/default-icon.png',
        'key': 'communities/default-icon.png',
      });
    }
    if (method == 'PUT' && path.startsWith('/api/media/direct-upload')) {
      return _json(200, {});
    }
    if (method == 'POST' && path == '/api/media/upload') {
      return _json(200, {
        'publicUrl': '/api/media/communities/default-icon.png',
        'key': 'communities/default-icon.png',
      });
    }

    if (method == 'GET' && path == '/api/communities/mine') {
      if (failMine) return _json(500, {'message': 'Server error'});
      return _json(200, myCommunities);
    }
    if (method == 'GET' && path == '/api/communities/recommendations') {
      return _json(200, recommendations);
    }
    if (method == 'GET' && path == '/api/communities/moderator-permissions') {
      return _json(200, {'permissions': permissions});
    }
    if (method == 'GET' && path == '/api/communities') {
      final search = qp['search']?.toString().trim() ?? '';
      if (search.isNotEmpty) {
        if (failSearch) return _json(500, {'message': 'Search error'});
        final q = search.toLowerCase();
        return _json(200, [
          for (final c in exploreCommunities)
            if ((c['name']?.toString().toLowerCase() ?? '').contains(q)) c,
        ]);
      }
      if (failExplore) return _json(500, {'message': 'Explore error'});
      final offset = int.tryParse('${qp['offset'] ?? 0}') ?? 0;
      final limit = int.tryParse('${qp['limit'] ?? 30}') ?? 30;
      final slice = exploreCommunities.skip(offset).take(limit).toList();
      return _json(200, slice);
    }
    if (method == 'POST' && path == '/api/communities') {
      final body = options.data is Map
          ? Map<String, Object?>.from(options.data! as Map)
          : <String, Object?>{};
      lastCreateBody = body;
      lastCreateIdempotencyKey =
          options.headers['Idempotency-Key']?.toString() ??
              options.headers['idempotency-key']?.toString();
      final created = <String, Object?>{
        'id': 'c-created',
        'name': body['name'] ?? 'Created Club',
        'description': body['description'] ?? '',
        'color': body['color'] ?? 'linear-gradient(135deg, #2563EB, #1D4ED8)',
        'isPrivate': body['isPrivate'] ?? false,
        'isCampusCommunity': body['isCampusCommunity'] ?? false,
        'ownerId': 'u-me',
        'userRole': 'OWNER',
        'isJoined': true,
        'memberCount': 1,
        'createdAt': '2026-11-24T00:00:00.000Z',
        'members': [
          {
            'userId': 'u-me',
            'communityId': 'c-created',
            'role': 'OWNER',
            'user': {
              'id': 'u-me',
              'username': 'aarav',
              'displayName': 'Aarav Sharma',
            },
          },
        ],
      };
      detailsById['c-created'] = created;
      myCommunities.insert(0, created);
      return _json(201, created);
    }

    if (path.startsWith('/api/communities/')) {
      final segments = path.substring('/api/communities/'.length).split('/');
      final id = Uri.decodeComponent(segments.first);
      if (segments.length == 1 && method == 'GET') {
        if (id == 'missing') {
          return _json(404, {'message': 'Community not found'});
        }
        final detail = detailsById[id];
        if (detail == null) {
          return _json(404, {'message': 'Community not found'});
        }
        return _json(200, detail);
      }
      if (segments.length == 1 && method == 'PATCH') {
        final body = options.data is Map
            ? Map<String, Object?>.from(options.data! as Map)
            : <String, Object?>{};
        lastUpdateBody = body;
        final cur = detailsById[id] ?? <String, Object?>{'id': id};
        final updated = <String, Object?>{
          'id': id,
          'name': body['name'] ?? cur['name'],
          'description': body['description'] ?? cur['description'],
          if (body.containsKey('avatarKey')) 'avatarKey': body['avatarKey'],
          if (body.containsKey('coverKey')) 'coverKey': body['coverKey'],
        };
        detailsById[id] = {...cur, ...updated};
        return _json(200, updated);
      }
      if (segments.length == 1 && method == 'DELETE') {
        detailsById.remove(id);
        myCommunities.removeWhere((c) => c['id'] == id);
        return _json(200, {'deleted': true});
      }
      if (segments.length == 2 && segments[1] == 'join' && method == 'POST') {
        final cur = detailsById[id];
        final isPrivate = cur?['isPrivate'] == true;
        if (isPrivate) {
          if (cur != null) cur['hasPendingRequest'] = true;
          return _json(200, {
            'success': true,
            'status': 'PENDING',
            'isJoined': false,
            'hasPendingRequest': true,
            'message': 'Join request sent to moderators.',
          });
        }
        if (cur != null) {
          cur['isJoined'] = true;
          cur['userRole'] = 'MEMBER';
          cur['memberCount'] = ((cur['memberCount'] as num?)?.toInt() ?? 10) + 1;
        }
        return _json(200, {
          'success': true,
          'status': 'MEMBER',
          'isJoined': true,
          'hasPendingRequest': false,
        });
      }
      if (segments.length == 2 && segments[1] == 'leave' && method == 'POST') {
        final cur = detailsById[id];
        if (cur != null) {
          cur['isJoined'] = false;
          cur['userRole'] = null;
          cur['memberCount'] =
              (((cur['memberCount'] as num?)?.toInt() ?? 1) - 1).clamp(0, 999999);
        }
        return _json(200, {'success': true});
      }
      if (segments.length == 2 && segments[1] == 'requests' && method == 'GET') {
        return _json(200, requestsByCommunity[id] ?? const <Map<String, Object?>>[]);
      }
      if (segments.length == 4 &&
          segments[1] == 'requests' &&
          (segments[3] == 'accept' || segments[3] == 'decline') &&
          method == 'POST') {
        final reqId = Uri.decodeComponent(segments[2]);
        requestsByCommunity[id]?.removeWhere((r) => r['id'] == reqId);
        return _json(200, {'ok': true});
      }
      if (segments.length == 4 &&
          segments[1] == 'members' &&
          segments[3] == 'role' &&
          method == 'PATCH') {
        return _json(200, {'ok': true});
      }
      if (segments.length == 3 &&
          segments[1] == 'members' &&
          method == 'DELETE') {
        return _json(200, {'ok': true});
      }
      if (segments.length == 2 &&
          segments[1] == 'transfer-ownership' &&
          method == 'POST') {
        return _json(200, {'ok': true});
      }
      if (segments.length == 3 &&
          segments[1] == 'moderator-notice' &&
          segments[2] == 'ack' &&
          method == 'POST') {
        return _json(200, {'ok': true});
      }
    }

    if (method == 'GET' && path == '/api/posts/feed') {
      final cid = qp['communityId']?.toString();
      if (cid != null && cid.isNotEmpty) {
        return _json(200, {
          'posts': postsByCommunity[cid] ?? const <Map<String, Object?>>[],
          'nextCursor': null,
        });
      }
      return _json(200, {'posts': const <Map<String, Object?>>[], 'nextCursor': null});
    }
    if (method == 'POST' && path == '/api/posts') {
      final body = options.data is Map
          ? Map<String, Object?>.from(options.data! as Map)
          : <String, Object?>{};
      lastPostText = body['text']?.toString();
      lastPostCommunityId = body['communityId']?.toString();
      return _json(201, {
        'id': 'p-comm-new',
        'authorId': 'u-me',
        'author': {
          'id': 'u-me',
          'username': 'aarav',
          'displayName': 'Aarav Sharma',
        },
        'community': {'id': lastPostCommunityId, 'name': 'Design Club'},
        'text': lastPostText ?? '',
        'likeCount': 0,
        'commentCount': 0,
        'isLiked': false,
        'isBookmarked': false,
        'createdAt': '2026-11-24T01:00:00.000Z',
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

Map<String, Object?> _verifiedCampusUser() => const {
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'verificationStatus': 'VERIFIED',
      'campusAffiliation': {'active': true},
      'collegeId': 'col-1',
    };

Map<String, Object?> _unverifiedUser() => const {
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'verificationStatus': 'UNVERIFIED',
    };

Map<String, Object?> _communityMap({
  required String id,
  required String name,
  String description = 'A space for campus creators.',
  String color = 'linear-gradient(135deg, #2563EB, #1D4ED8)',
  bool isJoined = true,
  bool isPrivate = false,
  bool isUniversity = false,
  bool canViewPosts = true,
  bool isEligibleToJoin = true,
  bool hasPendingRequest = false,
  String? userRole = 'MEMBER',
  String ownerId = 'u-owner',
  int memberCount = 42,
  String? lastPostAt,
  Map<String, Object?>? moderatorNotice,
  List<Map<String, Object?>>? members,
  String? coverImage,
}) =>
    {
      'id': id,
      'name': name,
      'description': description,
      'color': color,
      'coverImage': ?coverImage,
      'ownerId': ownerId,
      'isPrivate': isPrivate,
      'isUniversity': isUniversity,
      'isJoined': isJoined,
      'canViewPosts': canViewPosts,
      'isEligibleToJoin': isEligibleToJoin,
      'hasPendingRequest': hasPendingRequest,
      'userRole': ?userRole,
      'memberCount': memberCount,
      'lastPostAt': ?lastPostAt,
      'createdAt': '2026-09-01T10:00:00.000Z',
      'joinedAt': '2026-09-02T10:00:00.000Z',
      'interests': const ['Design', 'Robotics'],
      'rules': const ['Share work kindly', 'Credit collaborators'],
      'college': const {'id': 'col-1', 'name': 'IIT Campus'},
      'moderatorNotice': ?moderatorNotice,
      'members': members ?? [
        {
          'userId': ownerId,
          'communityId': id,
          'role': 'OWNER',
          'user': {
            'id': ownerId,
            'username': 'diya',
            'displayName': 'Diya Verma',
            'isCampusRep': true,
            'collegeName': 'IIT Campus',
          },
        },
        if (isJoined && ownerId != 'u-me')
          {
            'userId': 'u-me',
            'communityId': id,
            'role': userRole ?? 'MEMBER',
            'user': {
              'id': 'u-me',
              'username': 'aarav',
              'displayName': 'Aarav Sharma',
            },
          },
        {
          'userId': 'u-other',
          'communityId': id,
          'role': 'MEMBER',
          'user': {
            'id': 'u-other',
            'username': 'kabir',
            'displayName': 'Kabir Mehta',
          },
        },
      ],
    };

Map<String, Object?> _communityPost(String id, String communityId, String text) =>
    {
      'id': id,
      'authorId': 'u-other',
      'author': {
        'id': 'u-other',
        'username': 'kabir',
        'displayName': 'Kabir Mehta',
      },
      'community': {'id': communityId, 'name': 'Design Club'},
      'text': text,
      'likeCount': 3,
      'commentCount': 1,
      'isLiked': false,
      'isBookmarked': false,
      'createdAt': '2026-11-24T00:30:00.000Z',
    };

Future<
    ({
      ProviderContainer container,
      GoRouter router,
      _MockCommunitiesApiAdapter adapter,
      _ToggleableOnline online,
    })> _pumpApp(
  WidgetTester tester, {
  SessionState? session,
  _MockCommunitiesApiAdapter? adapter,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final drafts = _MemoryDraftsStore();
  final online = _ToggleableOnline();
  final resolvedAdapter = adapter ??
      _MockCommunitiesApiAdapter(
        myCommunities: [
          _communityMap(id: 'c-1', name: 'Design Club'),
        ],
        exploreCommunities: [
          _communityMap(
            id: 'c-1',
            name: 'Design Club',
            isJoined: true,
          ),
          _communityMap(
            id: 'c-2',
            name: 'Robotics Lab',
            description: 'Build bots and firmware together.',
            isJoined: false,
            userRole: null,
            memberCount: 1200,
          ),
        ],
        recommendations: [
          _communityMap(
            id: 'c-2',
            name: 'Robotics Lab',
            description: 'Build bots and firmware together.',
            isJoined: false,
            userRole: null,
            memberCount: 1200,
          ),
        ],
        detailsById: {
          'c-1': _communityMap(id: 'c-1', name: 'Design Club'),
          'c-2': _communityMap(
            id: 'c-2',
            name: 'Robotics Lab',
            description: 'Build bots and firmware together.',
            isJoined: false,
            userRole: null,
            memberCount: 1200,
          ),
        },
        postsByCommunity: {
          'c-1': [_communityPost('p-1', 'c-1', 'Poster critique at 5 PM!')],
          'c-2': [_communityPost('p-2', 'c-2', 'ROS workshop slides uploaded.')],
        },
        permissions: const [
          {
            'id': 'DELETE_MEMBER_CONTENT',
            'label': 'Remove posts and comments',
            'description': 'Delete content posted by members',
          },
          {
            'id': 'REVIEW_JOIN_REQUESTS',
            'label': 'Review join requests',
            'description': 'Approve or decline requests in private groups',
          },
        ],
      );

  final resolvedSession = session ??
      SessionState.signedIn(CurrentUser.fromJson(_verifiedCampusUser()));
  final cacheDir = Directory.systemTemp.createTempSync('meetifyy_comm_test_');
  addTearDown(() {
    if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
  });

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(resolvedSession),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(drafts),
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      appCacheDirectoryProvider.overrideWithValue(() async => cacheDir),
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
            adapter: resolvedAdapter,
          ),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);

  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MeetifyyApp(),
    ),
  );
  await tester.pumpAndSettle();
  return (
    container: container,
    router: router,
    adapter: resolvedAdapter,
    online: online,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('community_meta domain rules', () {
    test('validateCommunityName, multiline normalizers, counts, and roles', () {
      expect(validateCommunityName('ab'), isNotNull);
      expect(validateCommunityName('a' * 31), isNotNull);
      expect(validateCommunityName('Robotics & AI!'), isNull);
      expect(validateCommunityName('Bad#Name'), isNotNull);

      expect(
        normalizeMultilineText('Hello\u200B  world\r\n\r\n\r\nNext'),
        'Hello world\n\nNext',
      );
      expect(normalizeMultilineText('Family \u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}'), 'Family 👨‍👩‍👧‍👦');
      expect(toSummaryText('A 👨‍👩‍👧‍👦\u200B  club'), 'A 👨‍👩‍👧‍👦 club');
      expect(formatMemberCount(1), '1 member');
      expect(formatMemberCount(999), '999 members');
      expect(formatMemberCount(1250), '1.3K members');
      expect(formatMemberCount(999950), '1M members');
      expect(formatMemberCount(2500000), '2.5M members');

      expect(communityCategories.length, 32);
      expect(communityAvatarGradients.length, 26);
      final paleTile = tileColors('#f8fafc');
      expect(paleTile.ink, const Color(0xFF14141A));
      expect(paleTile.accent, isNot(paleTile.deep));
      expect(paleTile.accent.r, greaterThan(paleTile.ground.r));
      final shortHex = tileColors('#abc');
      expect(shortHex.ground, const Color(0xFFAABBCC));

      final members = [
        CommunityMember.fromJson({
          'userId': 'm1',
          'role': 'MEMBER',
          'user': {'id': 'm1', 'username': 'zoe', 'displayName': 'Zoe'},
        }),
        CommunityMember.fromJson({
          'userId': 'mod1',
          'role': 'MODERATOR',
          'user': {'id': 'mod1', 'username': 'ben', 'displayName': 'Ben'},
        }),
        CommunityMember.fromJson({
          'userId': 'own1',
          'role': 'OWNER',
          'user': {'id': 'own1', 'username': 'ava', 'displayName': 'Ava'},
        }),
      ];
      final sorted = sortCommunityMembers(members);
      expect(sorted.map((m) => m.role).toList(), ['OWNER', 'MODERATOR', 'MEMBER']);

      expect(
        hasActiveCampusAffiliation(CurrentUser.fromJson(_verifiedCampusUser())),
        isTrue,
      );
      expect(
        hasActiveCampusAffiliation(CurrentUser.fromJson(_unverifiedUser())),
        isFalse,
      );
    });
  });

  group('Communities directory & search', () {
    testWidgets(
      'CommunitiesScreen renders Yours & lazy Explore tabs with BottomNav visible, plus error/offline recovery',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: [
            _communityMap(id: 'c-1', name: 'Design Club'),
          ],
          exploreCommunities: [
            _communityMap(id: 'c-1', name: 'Design Club', isJoined: true),
            _communityMap(
              id: 'c-2',
              name: 'Robotics Lab',
              description: 'Build bots and firmware together.',
              isJoined: false,
              userRole: null,
              memberCount: 1200,
            ),
          ],
          failMine: true,
          failExplore: false,
        );
        final env = await _pumpApp(tester, adapter: adapter);
        env.router.go('/communities');
        await tester.pumpAndSettle();

        expect(find.text('Couldn’t load your communities'), findsOneWidget);
        adapter.failMine = false;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();

        expect(find.byType(CommunitiesScreen), findsOneWidget);
        expect(find.byType(BottomNav), findsOneWidget);
        expect(find.text('Communities'), findsOneWidget);
        expect(find.text('Design Club'), findsOneWidget);
        expect(
          env.adapter.calls.any((c) => c == 'GET /api/communities'),
          isFalse,
          reason: 'Explore is not fetched until selected or swiped',
        );

        await tester.tap(find.text('Explore'));
        await tester.pumpAndSettle();
        expect(
          env.adapter.calls.any((c) => c == 'GET /api/communities'),
          isTrue,
        );
        expect(find.text('Discover your people'), findsOneWidget);
        expect(find.text('Robotics Lab'), findsOneWidget);
      },
    );

    testWidgets(
      'community cards are plain: name and a two-line description, no cover background, no member count, one fixed height',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: const [],
          exploreCommunities: [
            _communityMap(
              id: 'c-2',
              name: 'Robotics Lab',
              description: 'Build bots and firmware together. ' * 8,
              isJoined: false,
              userRole: null,
              memberCount: 1200,
              coverImage: 'https://example.test/cover.jpg',
            ),
            _communityMap(id: 'c-3', name: 'Chess', description: 'Short.', isJoined: false, userRole: null),
          ],
        );
        final env = await _pumpApp(tester, adapter: adapter);
        env.router.go('/communities');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Explore'));
        await tester.pumpAndSettle();

        final rows = find.byType(CommunityRow);
        expect(rows, findsNWidgets(2));
        // Same height for a long and a short description.
        expect(tester.getSize(rows.at(0)).height, 85.2);
        expect(tester.getSize(rows.at(1)).height, 85.2);
        // The cover is not painted behind the card, and the count is gone.
        expect(find.descendant(of: rows.at(0), matching: find.byType(ImageFiltered)), findsNothing);
        expect(find.textContaining('members'), findsNothing);
        expect(find.textContaining('1.2K'), findsNothing);
        // Bigger text, the description capped at two lines.
        final name = tester.widget<Text>(find.descendant(of: rows.at(0), matching: find.text('Robotics Lab')));
        expect(name.style!.fontSize, 17);
        final desc = tester.widget<Text>(
          find.descendant(of: rows.at(0), matching: find.textContaining('Build bots')),
        );
        expect(desc.style!.fontSize, 13.5);
        expect(desc.maxLines, 2);
        expect(desc.overflow, TextOverflow.ellipsis);
        expect(tester.renderObject<RenderBox>(find.byWidget(desc)).size.height, lessThanOrEqualTo(13.5 * 1.25 * 2 + 1));
      },
    );

    testWidgets(
      'CommunitiesScreen + Create button enforces VerificationGate and submits 4-step wizard with idempotency key',
      (tester) async {
        final unverified = await _pumpApp(
          tester,
          session: SessionState.signedIn(CurrentUser.fromJson(_unverifiedUser())),
        );
        unverified.router.go('/communities');
        await tester.pumpAndSettle();
        await tester.tap(_pressable('Create community'));
        await tester.pumpAndSettle();
        expect(
          find.text('Verify with a live selfie to create a community.'),
          findsOneWidget,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final verified = await _pumpApp(tester);
        verified.router.go('/communities');
        await tester.pumpAndSettle();
        await tester.tap(_pressable('Create community'));
        await tester.pumpAndSettle();

        // Step 1: category
        expect(find.text('What will your community be about?'), findsOneWidget);
        await tester.tap(find.text('Technology'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();

        // Step 2: details
        expect(find.text('Create your community'), findsOneWidget);
        final fields = find.byType(EditableText);
        await tester.enterText(fields.at(0), 'Campus Makers');
        await tester.enterText(fields.at(1), '3D printing and hardware club.');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();

        // Step 3: icon/gradient -> skip straight to Privacy step
        expect(find.text('Set an icon for your community'), findsOneWidget);
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();

        // Step 4: privacy (Campus option visible for verified campus user)
        expect(find.text('Who can join?'), findsOneWidget);
        // The bottom nav's "Campus" label is not the option.
        final campusOption = find.descendant(
          of: find.ancestor(of: find.text('Who can join?'), matching: find.byType(Column)).first,
          matching: find.text('Campus'),
        );
        expect(campusOption, findsOneWidget);
        await tester.tap(campusOption);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create'));
        for (var i = 0;
            i < 60 && find.byType(CommunityDetailScreen).evaluate().isEmpty;
            i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(verified.adapter.lastCreateBody?['name'], 'Campus Makers');
        expect(verified.adapter.lastCreateBody?['isCampusCommunity'], isTrue);
        expect(
          verified.adapter.lastCreateBody?['avatarKey'],
          '/api/media/communities/default-icon.png',
        );
        expect(verified.adapter.lastCreateIdempotencyKey, isNotNull);
        expect(find.byType(CommunityDetailScreen), findsOneWidget);
      },
    );

    testWidgets(
      'CommunitySearchScreen hides BottomNav, shows discovery recommendations, and runs debounced search',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: const [],
          exploreCommunities: [
            _communityMap(
              id: 'c-1',
              name: 'Design Club',
              isJoined: true,
            ),
          ],
          recommendations: [
            _communityMap(
              id: 'c-2',
              name: 'Robotics Lab',
              description: 'Build bots and firmware together.',
              isJoined: false,
              userRole: null,
              memberCount: 1200,
            ),
          ],
          failSearch: true,
        );
        final env = await _pumpApp(tester, adapter: adapter);
        env.router.go('/communities/search');
        await tester.pumpAndSettle();

        expect(find.byType(CommunitySearchScreen), findsOneWidget);
        expect(find.byType(BottomNav), findsNothing);
        expect(find.text('Communities to discover'), findsOneWidget);
        expect(find.text('Robotics Lab'), findsOneWidget);

        await tester.enterText(find.byType(EditableText).first, 'design');
        await tester.pump(const Duration(milliseconds: 280));
        await tester.pumpAndSettle();
        expect(find.text('Couldn’t search right now'), findsOneWidget);

        adapter.failSearch = false;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();

        expect(find.text('Results for “design”'), findsOneWidget);
        expect(find.text('Design Club'), findsOneWidget);
      },
    );
  });

  group('CommunityDetailScreen, About & Moderation', () {
    testWidgets(
      'Detail renders hero, About push route, scoped PostComposer with hidden community tag on posts, Mute & Leave sheets',
      (tester) async {
        final env = await _pumpApp(tester);
        env.router.go('/communities/c-1');
        await tester.pumpAndSettle();

        expect(find.byType(CommunityDetailScreen), findsOneWidget);
        expect(find.byType(BottomNav), findsNothing);
        expect(find.text('Design Club'), findsWidgets);
        expect(find.text('Joined'), findsOneWidget);
        expect(find.text('Poster critique at 5 PM!'), findsOneWidget);
        // `hideCommunityTag: true` shows `@kabir · ...` instead of repeating community name.
        expect(find.textContaining('@kabir'), findsOneWidget);

        // Open Mute sheet & toggle mute
        await tester.tap(_pressable('Mute community'));
        await tester.pumpAndSettle();
        expect(find.text('Mute this community?'), findsOneWidget);
        await tester.tap(_pressable('Mute community notifications'));
        await tester.pumpAndSettle();
        expect(
          env.container.read(communityDetailProvider('c-1')).muted,
          isTrue,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Tap community title to push CommunityAboutPage
        await tester.tap(find.text('Design Club').first);
        await tester.pumpAndSettle();
        expect(find.byType(CommunityAboutPage), findsOneWidget);
        expect(find.text('Share work kindly'), findsOneWidget);
        expect(find.text('Be respectful'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Leave community through centered sheet
        await tester.tap(find.text('Joined'));
        await tester.pumpAndSettle();
        expect(find.text('Leave this community?'), findsOneWidget);
        await tester.tap(find.text('Leave'));
        await tester.pumpAndSettle();
        expect(find.text('Join'), findsOneWidget);
      },
    );

    testWidgets(
      'Detail renders Private gate, Ineligible gate, 404 Not Found, and auto ModeratorWelcomeSheet',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: const [],
          exploreCommunities: const [],
          detailsById: {
            'priv': _communityMap(
              id: 'priv',
              name: 'Secret Society',
              isJoined: false,
              isPrivate: true,
              canViewPosts: false,
              userRole: null,
            ),
            'inelig': _communityMap(
              id: 'inelig',
              name: 'MIT Only',
              isJoined: false,
              canViewPosts: false,
              isEligibleToJoin: false,
              userRole: null,
            ),
            'mod-notice': _communityMap(
              id: 'mod-notice',
              name: 'Moderated Group',
              isJoined: true,
              userRole: 'MODERATOR',
              moderatorNotice: const {
                'promotedAt': '2026-11-24T00:00:00.000Z',
                'permissions': [
                  {
                    'id': 'DELETE_MEMBER_CONTENT',
                    'label': 'Remove posts and comments',
                    'description': 'Delete content posted by members',
                  },
                ],
              },
            ),
          },
        );
        final env = await _pumpApp(tester, adapter: adapter);

        // Private gate -> Request to Join -> Requested
        env.router.go('/communities/priv');
        await tester.pumpAndSettle();
        expect(find.text('This Community is Private'), findsOneWidget);
        await tester.tap(find.text('Request to Join').first);
        await tester.pumpAndSettle();
        expect(find.text('Requested'), findsWidgets);

        // Ineligible gate
        env.router.go('/communities/inelig');
        await tester.pumpAndSettle();
        expect(
          find.text("You're not eligible to join this community."),
          findsOneWidget,
        );

        // 404
        env.router.go('/communities/missing');
        await tester.pumpAndSettle();
        expect(find.text('Community not found'), findsOneWidget);

        // Auto moderator notice
        env.router.go('/communities/mod-notice');
        await tester.pumpAndSettle();
        expect(
          find.text("You're now a moderator of Moderated Group"),
          findsOneWidget,
        );
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        expect(
          adapter.calls
              .any((c) => c.contains('/moderator-notice/ack')),
          isTrue,
        );
      },
    );

    testWidgets(
      'Owner Settings & Members sheets update details, approve join requests, and promote moderators',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: [
            _communityMap(
              id: 'c-own',
              name: 'My Campus Club',
              ownerId: 'u-me',
              userRole: 'OWNER',
              isPrivate: true,
            ),
          ],
          exploreCommunities: const [],
          detailsById: {
            'c-own': _communityMap(
              id: 'c-own',
              name: 'My Campus Club',
              ownerId: 'u-me',
              userRole: 'OWNER',
              isPrivate: true,
            ),
          },
          requestsByCommunity: {
            'c-own': [
              {
                'id': 'req-1',
                'communityId': 'c-own',
                'userId': 'u-req',
                'status': 'PENDING',
                'user': {
                  'id': 'u-req',
                  'username': 'ananya',
                  'displayName': 'Ananya Rao',
                },
              },
            ],
          },
          permissions: const [
            {
              'id': 'REVIEW_JOIN_REQUESTS',
              'label': 'Review join requests',
              'description': 'Approve or decline requests in private groups',
            },
          ],
        );
        final env = await _pumpApp(tester, adapter: adapter);
        env.router.go('/communities/c-own');
        await tester.pumpAndSettle();

        // Open Members sheet & start moderator promotion dialog
        await tester.tap(_pressable('Community options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Members'));
        await tester.pumpAndSettle();
        expect(find.text('Kabir Mehta'), findsOneWidget);
        await tester.tap(_pressable('Member actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Make moderator'));
        await tester.pumpAndSettle();
        expect(find.text('Make Kabir Mehta a moderator?'), findsOneWidget);
        await tester.tap(find.text('Make moderator'));
        await tester.pumpAndSettle();
        expect(
          adapter.calls.any((c) => c == 'PATCH /api/communities/c-own/members/u-other/role'),
          isTrue,
        );
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();

        // Open Owner Settings -> approve Join Request -> edit name -> Save
        await tester.tap(_pressable('Community options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(find.text('Community Settings'), findsOneWidget);

        await tester.ensureVisible(find.text('Join Requests'));
        await tester.tap(find.text('Join Requests'));
        await tester.pumpAndSettle();
        expect(find.text('Ananya Rao'), findsOneWidget);
        await tester.tap(find.text('Accept'));
        await tester.pumpAndSettle();
        expect(find.text('No pending join requests.'), findsOneWidget);
        env.container.read(toastsProvider).dismiss();
        await tester.pump();

        // The page stays built under the sheet's shade (no frozen backdrop
        // since 2026-11-25): the name field is the first one Details adds.
        final fieldsBefore = find.byType(EditableText).evaluate().length;
        await tester.ensureVisible(find.text('Details'));
        await tester.tap(find.text('Details'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(EditableText).at(fieldsBefore),
          'Campus Studio',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Changes'));
        await tester.pumpAndSettle();
        expect(adapter.lastUpdateBody?['name'], 'Campus Studio');
        expect(find.text('Campus Studio'), findsWidgets);
      },
    );

    testWidgets(
      'Detail empty posts shows Create Post CTA + About sentence-case headings + Moderator limit italic + Members filters',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: [
            _communityMap(
              id: 'c-empty',
              name: 'Zero Posts Club',
              ownerId: 'u-other',
              userRole: 'MEMBER',
              members: [
                {
                  'userId': 'u-other',
                  'communityId': 'c-empty',
                  'role': 'OWNER',
                  'user': {
                    'id': 'u-other',
                    'username': 'kabir',
                    'displayName': 'Kabir Mehta',
                    'branch': 'Computer Science',
                    'year': '3rd Year',
                    'isCampusRep': true,
                    'collegeName': 'IIT Campus',
                  },
                },
                {
                  'userId': 'u-me',
                  'communityId': 'c-empty',
                  'role': 'MEMBER',
                  'user': {
                    'id': 'u-me',
                    'username': 'aarav',
                    'displayName': 'Aarav Sharma',
                    'branch': 'Design',
                    'year': '2nd Year',
                  },
                },
              ],
            ),
          ],
          exploreCommunities: const [],
          detailsById: {
            'c-empty': _communityMap(
              id: 'c-empty',
              name: 'Zero Posts Club',
              ownerId: 'u-other',
              userRole: 'MEMBER',
              members: [
                {
                  'userId': 'u-other',
                  'communityId': 'c-empty',
                  'role': 'OWNER',
                  'user': {
                    'id': 'u-other',
                    'username': 'kabir',
                    'displayName': 'Kabir Mehta',
                    'branch': 'Computer Science',
                    'year': '3rd Year',
                    'isCampusRep': true,
                    'collegeName': 'IIT Campus',
                  },
                },
                {
                  'userId': 'u-me',
                  'communityId': 'c-empty',
                  'role': 'MEMBER',
                  'user': {
                    'id': 'u-me',
                    'username': 'aarav',
                    'displayName': 'Aarav Sharma',
                    'branch': 'Design',
                    'year': '2nd Year',
                  },
                },
              ],
              moderatorNotice: const {
                'promotedAt': '2026-11-24T00:00:00.000Z',
                'permissions': [
                  {
                    'id': 'DELETE_MEMBER_CONTENT',
                    'label': 'Remove posts and comments',
                    'description': 'Delete member posts.',
                    'limit': "Not the owner's posts.",
                  },
                ],
              },
            ),
          },
          postsByCommunity: const {'c-empty': []},
        );

        final env = await _pumpApp(tester, adapter: adapter);
        env.router.go('/communities/c-empty');
        await tester.pumpAndSettle();

        // Moderator welcome dialog displays permission.limit in italic
        expect(find.text("Not the owner's posts."), findsOneWidget);
        final limitText = tester.widget<Text>(find.text("Not the owner's posts."));
        expect(limitText.style?.fontStyle, FontStyle.italic);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();

        // Empty posts state renders Create Post button and tapping it expands PostComposer
        expect(find.text('Create Post'), findsOneWidget);
        await tester.tap(find.text('Create Post'));
        await tester.pumpAndSettle();
        expect(find.text('Post'), findsOneWidget);

        // Open About page and check sentence-case headings
        await tester.tap(find.text('Zero Posts Club').first);
        await tester.pumpAndSettle();
        expect(find.byType(CommunityAboutPage), findsOneWidget);
        expect(find.text('About'), findsOneWidget);
        expect(find.text('Interests'), findsOneWidget);
        expect(find.text('Community rules'), findsOneWidget);
        expect(find.text('Guidelines'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Open Members sheet: check branch subtitle, @-stripped + branch search, and 2-line No matches
        await tester.tap(_pressable('Community options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Members'));
        await tester.pumpAndSettle();
        expect(find.text('Computer Science • 3rd Year'), findsOneWidget);

        await tester.enterText(find.byType(EditableText).last, '@kabir');
        await tester.pumpAndSettle();
        expect(find.text('Kabir Mehta'), findsOneWidget);

        await tester.enterText(find.byType(EditableText).last, 'Computer');
        await tester.pumpAndSettle();
        expect(find.text('Kabir Mehta'), findsOneWidget);

        await tester.enterText(find.byType(EditableText).last, 'zzzzz');
        await tester.pumpAndSettle();
        expect(find.text('No matches'), findsOneWidget);
        expect(find.text('No member matches “zzzzz”.'), findsOneWidget);
      },
    );

    testWidgets(
      'CommunityDetailController unwraps domainEvent and deduplicates moderator_promoted',
      (tester) async {
        final fakeRealtime = _FakeRealtimeService();
        addTearDown(fakeRealtime.disposeFake);
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: [_communityMap(id: 'c-rt', name: 'Realtime Club')],
          exploreCommunities: const [],
          detailsById: {
            'c-rt': _communityMap(id: 'c-rt', name: 'Realtime Club'),
          },
          postsByCommunity: {
            'c-rt': [
              {
                'id': 'p-rt-1',
                'authorId': 'u-owner',
                'author': {
                  'id': 'u-owner',
                  'username': 'diya',
                  'displayName': 'Diya Verma',
                },
                'community': {'id': 'c-rt', 'name': 'Realtime Club'},
                'text': 'Original post',
                'likeCount': 0,
                'commentCount': 0,
                'isLiked': false,
                'isBookmarked': false,
                'createdAt': '2026-11-24T00:00:00.000Z',
              },
            ],
          },
        );
        final store = _MemorySessionStore();
        final online = _ToggleableOnline();
        final container = ProviderContainer(
          overrides: [
            initialSessionProvider.overrideWithValue(
              SessionState.signedIn(CurrentUser.fromJson(_verifiedCampusUser())),
            ),
            sessionStoreProvider.overrideWithValue(store),
            feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
            draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
            localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
            onlineProvider.overrideWith(() => online),
            realtimeProvider.overrideWithValue(fakeRealtime),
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

        final sub = container.listen(
          communityDetailProvider('c-rt'),
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(sub.close);
        await tester.pumpAndSettle();

        // domainEvent community.updated with nested data['community']
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'community.updated',
          'timestamp': '2026-11-24T02:00:00.000Z',
          'data': {
            'communityId': 'c-rt',
            'community': {'id': 'c-rt', 'name': 'Renamed via Socket'},
          },
        });
        await tester.pump();
        expect(
          container.read(communityDetailProvider('c-rt')).community?.name,
          'Renamed via Socket',
        );

        // domainEvent post.deleted removes post
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'post.deleted',
          'timestamp': '2026-11-24T02:01:00.000Z',
          'data': {'communityId': 'c-rt', 'postId': 'p-rt-1'},
        });
        await tester.pump();
        expect(container.read(communityDetailProvider('c-rt')).posts, isEmpty);

        // domainEvent post.created by someone else bumps the count once, even
        // when the event repeats; the post is not inserted (audience rules).
        int postsCount() => container.read(communityDetailProvider('c-rt')).community!.postsCount;
        final countBefore = postsCount();
        for (var i = 0; i < 2; i++) {
          fakeRealtime.pushEvent('domainEvent', {
            'type': 'post.created',
            'timestamp': '2026-11-24T02:01:30.000Z',
            'data': {'communityId': 'c-rt', 'postId': 'p-rt-2', 'authorId': 'u-other'},
          });
          await tester.pump();
        }
        expect(postsCount(), countBefore + 1);
        expect(container.read(communityDetailProvider('c-rt')).posts, isEmpty);
        // This device's own post was counted when it was published.
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'post.created',
          'timestamp': '2026-11-24T02:01:40.000Z',
          'data': {'communityId': 'c-rt', 'postId': 'p-rt-3', 'authorId': 'u-me'},
        });
        await tester.pump();
        expect(postsCount(), countBefore + 1);

        // domainEvent community:moderator_promoted is ignored; direct socket event applies notice
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'community:moderator_promoted',
          'timestamp': '2026-11-24T02:02:00.000Z',
          'data': {
            'communityId': 'c-rt',
            'permissions': [
              {'id': 'P1', 'label': 'Ignored copy', 'description': 'Desc'},
            ],
          },
        });
        await tester.pump();
        expect(
          container.read(communityDetailProvider('c-rt')).community?.moderatorNotice,
          isNull,
        );

        adapter.detailsById['c-rt']!['moderatorNotice'] = const {
          'promotedAt': '2026-11-24T02:02:00.000Z',
          'permissions': [
            {'id': 'P1', 'label': 'Direct permission', 'description': 'Desc'},
          ],
        };
        fakeRealtime.pushEvent('community:moderator_promoted', {
          'communityId': 'c-rt',
        });
        await tester.pumpAndSettle();
        expect(
          container
              .read(communityDetailProvider('c-rt'))
              .community
              ?.moderatorNotice
              ?.permissions
              .single
              .label,
          'Direct permission',
        );

        // My communities: a new community refetches only for its creator (their
        // other devices); a deleted one is dropped in place, without a fetch.
        final mine = container.listen(myCommunitiesProvider, (_, _) {});
        addTearDown(mine.close);
        unawaited(container.read(myCommunitiesProvider.notifier).refresh());
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        List<String> mineIds() => [for (final c in container.read(myCommunitiesProvider).communities) c.id];
        int mineFetches() => adapter.calls.where((c) => c == 'GET /api/communities/mine').length;
        expect(mineIds(), contains('c-rt'));
        final fetchesBefore = mineFetches();
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'community.created',
          'data': {'communityId': 'c-new', 'creatorId': 'u-other'},
        });
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(mineFetches(), fetchesBefore);
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'community.created',
          'data': {'communityId': 'c-new', 'creatorId': 'u-me'},
        });
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(mineFetches(), fetchesBefore + 1);
        fakeRealtime.pushEvent('domainEvent', {
          'type': 'community.deleted',
          'data': {'communityId': 'c-rt'},
        });
        await tester.pump();
        expect(mineIds(), isNot(contains('c-rt')));
        expect(mineFetches(), fetchesBefore + 1);
      },
    );

    testWidgets(
      'HomeCommunitiesStrip renders at 360px without overflow and routes empty CTA to explore tab',
      (tester) async {
        usePhone(tester, width: 360, height: 800, devicePixelRatio: 1.0);

        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: const [],
          exploreCommunities: [
            _communityMap(
              id: 'c-ex',
              name: 'Explore Only',
              isJoined: false,
              userRole: null,
            ),
          ],
        );
        final env = await _pumpApp(tester, adapter: adapter);
        env.router.go('/home');
        await tester.pumpAndSettle();

        expect(find.byType(HomeCommunitiesStrip), findsOneWidget);
        expect(find.text('Find your communities'), findsOneWidget);
        await tester.tap(find.text('Find your communities'));
        await tester.pumpAndSettle();
        expect(find.byType(CommunitiesScreen), findsOneWidget);
        expect(find.text('Discover your people'), findsOneWidget);
      },
    );

    testWidgets(
      'Detail redirects isUniversity to Campus; Admin Appearance & Danger Zone deletes to /communities; Members Make owner auto-closes & Share opens preview',
      (tester) async {
        final adapter = _MockCommunitiesApiAdapter(
          myCommunities: [
            _communityMap(
              id: 'c-old',
              name: 'Older Club',
              lastPostAt: '2026-10-01T10:00:00.000Z',
            ),
            _communityMap(
              id: 'c-own',
              name: 'Studio Guild',
              ownerId: 'u-me',
              userRole: 'OWNER',
              isPrivate: false,
              lastPostAt: '2026-11-20T10:00:00.000Z',
            ),
          ],
          exploreCommunities: const [],
          detailsById: {
            'univ': _communityMap(
              id: 'univ',
              name: 'Official IIT',
              isUniversity: true,
            ),
            'c-own': _communityMap(
              id: 'c-own',
              name: 'Studio Guild',
              ownerId: 'u-me',
              userRole: 'OWNER',
              isPrivate: false,
            ),
          },
        );
        final env = await _pumpApp(tester, adapter: adapter);

        // 1. Yours tab strict lastPostAt sorting: Studio Guild (Nov 20) above Older Club (Oct 1)
        env.router.go('/communities');
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Studio Guild')).dy,
          lessThan(tester.getTopLeft(find.text('Older Club')).dy),
        );

        // 2. isUniversity community redirects to /campus
        env.router.go('/communities/univ');
        await tester.pumpAndSettle();
        expect(find.byType(CampusScreen), findsOneWidget);

        // 3. Members -> Make owner closes Members sheet on transfer
        env.router.go('/communities/c-own');
        await tester.pumpAndSettle();
        await tester.tap(_pressable('Community options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Members'));
        await tester.pumpAndSettle();
        await tester.tap(_pressable('Member actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Make owner'));
        await tester.pumpAndSettle();
        expect(
          find.text('Make Kabir Mehta the owner?'),
          findsOneWidget,
        );
        await tester.tap(_pressable('Make owner'));
        await tester.pumpAndSettle();
        expect(
          adapter.calls.any(
            (c) => c == 'POST /api/communities/c-own/transfer-ownership',
          ),
          isTrue,
        );
        expect(find.text('Search members'), findsNothing);
        env.container.read(toastsProvider).dismiss();
        await tester.pump();

        // 4. Share opens Share Community sheet with membersLabel
        await tester.tap(_pressable('Community options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Share'));
        await tester.pumpAndSettle();
        // The website's share sheet: the picker, no title or preview card.
        expect(find.byType(SharePickerFrame), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // 5. Settings -> Appearance & Danger Zone deletes community and returns to /communities
        await tester.tap(_pressable('Community options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Appearance'));
        await tester.pumpAndSettle();
        expect(find.text('Community Icon'), findsOneWidget);
        expect(find.text('Cover Image'), findsOneWidget);

        await tester.ensureVisible(find.text('Danger Zone'));
        await tester.tap(find.text('Danger Zone'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Want to step down instead? Open Members, tap ⋯ next to someone, and choose Make owner. You will stay on as a moderator and can then leave.',
          ),
          findsOneWidget,
        );
        await tester.tap(_pressable('Delete Community'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(
          adapter.calls.any((c) => c == 'DELETE /api/communities/c-own'),
          isTrue,
        );
        expect(find.byType(CommunitiesScreen), findsOneWidget);
      },
    );
  });
}
