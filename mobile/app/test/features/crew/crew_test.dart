import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/app_directories.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/crew/crew.dart';
import 'package:meetifyy/features/crew/sheets/activity_date_time_sheet.dart';
import 'package:meetifyy/features/instant_match/instant_match.dart';
import 'package:meetifyy/shared/widgets/page_gradient.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _OnlineNotifier extends OnlineStatus {
  @override
  bool build() => true;

  void set(bool online) => state = online;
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

class _FakeRealtime implements RealtimeService {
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
  ]) async =>
      const [
        {'status': 'ok', 'people': <Object?>[]},
      ];

  void push(String name, Map<String, Object?> payload) {
    _events.add(SocketEvent(name, [payload]));
  }

  void dispose() {
    unawaited(_events.close());
    unawaited(_lifecycle.close());
  }
}

Map<String, Object?> _activityJson({
  required String id,
  required String title,
  String location = 'Central Library',
  String creatorId = 'host-1',
  String creatorName = 'Riya Verma',
  String visibility = 'PUBLIC',
  int? maxMembers = 6,
  int memberCount = 2,
  bool isJoined = false,
  String? myStatus,
  DateTime? startDate,
  DateTime? endDate,
  String status = 'OPEN',
}) {
  final start = startDate ?? DateTime.now().toUtc().add(const Duration(hours: 3));
  final end = endDate ?? start.add(const Duration(hours: 2));
  return {
    'id': id,
    'creatorId': creatorId,
    'title': title,
    'description': 'Let us get together and build something fun.',
    'location': location,
    'maxMembers': maxMembers,
    'coverColor': '#1F2937',
    'startDate': start.toIso8601String(),
    'endDate': end.toIso8601String(),
    'status': status,
    'visibility': visibility,
    'memberCount': memberCount,
    'isJoined': isJoined,
    'myStatus': ?myStatus,
    'creator': {
      'id': creatorId,
      'username': creatorId,
      'displayName': creatorName,
      'isCampusRep': false,
    },
    'members': [
      {
        'userId': creatorId,
        'status': 'MEMBER',
        'user': {
          'id': creatorId,
          'username': creatorId,
          'displayName': creatorName,
        },
      },
      if (isJoined && creatorId != 'me-1')
        {
          'userId': 'me-1',
          'status': 'MEMBER',
          'user': {
            'id': 'me-1',
            'username': 'aarav',
            'displayName': 'Aarav Sharma',
          },
        },
    ],
  };
}

class _MockCrewAdapter implements HttpClientAdapter {
  _MockCrewAdapter({
    required this.verified,
    this.detailErrorStatus,
    this.detailErrorCode,
  }) : collegeName = 'IIT Delhi' {
    final now = DateTime.now().toUtc();
    discoverForYou = [
      _activityJson(id: 'act-1', title: 'Sunset Badminton', location: 'Main Court'),
    ];
    discoverCollege = [
      _activityJson(
        id: 'act-2',
        title: 'DSA Study Jam',
        location: 'LH 121',
        visibility: 'COLLEGE_ONLY',
      ),
    ];
    discoverOneOnOne = [
      _activityJson(
        id: 'act-3',
        title: 'Espresso Chat',
        location: 'Nescafe',
        maxMembers: 2,
      ),
    ];
    myItems = [
      _activityJson(
        id: 'act-ongoing',
        title: 'Live Jam Session',
        creatorId: 'me-1',
        creatorName: 'Aarav Sharma',
        isJoined: true,
        myStatus: 'MEMBER',
        startDate: now.subtract(const Duration(minutes: 20)),
        endDate: now.add(const Duration(hours: 1)),
      ),
      _activityJson(
        id: 'act-upcoming',
        title: 'Hackathon Prep',
        creatorId: 'me-1',
        creatorName: 'Aarav Sharma',
        isJoined: true,
        myStatus: 'MEMBER',
        startDate: now.add(const Duration(hours: 4)),
        endDate: now.add(const Duration(hours: 6)),
      ),
      _activityJson(
        id: 'act-past',
        title: 'Last Week Run',
        creatorId: 'me-1',
        creatorName: 'Aarav Sharma',
        isJoined: true,
        myStatus: 'MEMBER',
        startDate: now.subtract(const Duration(days: 2)),
        endDate: now.subtract(const Duration(days: 2)).add(const Duration(hours: 1)),
      ),
    ];
    detailById = {
      'act-1': {
        ..._activityJson(
          id: 'act-1',
          title: 'Sunset Badminton',
          location: 'Main Court',
          visibility: 'PRIVATE',
          isJoined: false,
        ),
        'notGoingRemovesAccess': true,
      },
      'act-2': discoverCollege.first,
    };
    discussionById = {
      'act-1': [
        {
          'id': 'disc-1',
          'activityId': 'act-1',
          'userId': 'host-1',
          'text': 'Bring extra shuttlecocks!',
          'createdAt': now.subtract(const Duration(minutes: 5)).toIso8601String(),
          'user': {
            'id': 'host-1',
            'username': 'host-1',
            'displayName': 'Riya Verma',
          },
        },
      ],
    };
  }

  final bool verified;
  final String? collegeName;
  final int? detailErrorStatus;
  final String? detailErrorCode;

  late List<Map<String, Object?>> discoverForYou;
  late List<Map<String, Object?>> discoverCollege;
  late List<Map<String, Object?>> discoverOneOnOne;
  late List<Map<String, Object?>> myItems;
  late Map<String, Map<String, Object?>> detailById;
  late Map<String, List<Map<String, Object?>>> discussionById;

  final List<String> createdTitles = <String>[];
  final List<String> rsvpCalls = <String>[];
  final List<String> cancelCalls = <String>[];
  bool failRsvp = false;
  bool failCancel = false;
  final List<String> discussionSent = <String>[];

  ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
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
    final path = options.path;
    final method = options.method.toUpperCase();

    if (path == '/api/auth/me') {
      return _json({
        'user': {
          'id': 'me-1',
          'username': 'aarav',
          'displayName': 'Aarav Sharma',
          'email': 'aarav@iitd.ac.in',
          'verificationStatus': verified ? 'VERIFIED' : 'UNVERIFIED',
          'collegeName': collegeName,
          'campusAffiliation': collegeName == null
              ? null
              : {'collegeId': 'col-1', 'collegeName': collegeName, 'logoUrl': null, 'email': 'aa***@iitd.ac.in', 'method': 'CAMPUS_OTP', 'verifiedAt': '2026-09-01T10:00:00.000Z', 'active': true},
        },
      });
    }
    if (path == '/api/campus/affiliation') {
      return _json({
        'affiliation': collegeName == null
            ? null
            : {'collegeId': 'col-1', 'collegeName': collegeName, 'logoUrl': null, 'email': 'aa***@iitd.ac.in', 'method': 'CAMPUS_OTP', 'verifiedAt': '2026-09-01T10:00:00.000Z', 'active': true},
      });
    }
    if (path == '/api/instant-match/state') {
      return _json({'state': const <String, Object?>{}, 'chat': null});
    }
    if (path == '/api/activities/discover') {
      return _json({
        'forYou': {'items': discoverForYou, 'hasMore': false},
        'college': {'items': discoverCollege, 'hasMore': false},
        'oneOnOne': {'items': discoverOneOnOne, 'hasMore': false},
        'collegeName': collegeName,
      });
    }
    if (path == '/api/activities/me') {
      return _json(myItems);
    }
    if (path == '/api/activities/bookmarks/ids') {
      return _json(const <String>[]);
    }
    if (path == '/api/activities/bookmarks') {
      return _json({'activities': <Object?>[], 'nextCursor': null});
    }
    if (path == '/api/activities' && method == 'GET') {
      final scope = options.queryParameters['scope']?.toString() ?? '';
      final list = switch (scope) {
        'college' => discoverCollege,
        'one_on_one' => discoverOneOnOne,
        _ => discoverForYou,
      };
      return _json({'activities': list, 'nextCursor': null});
    }
    if (path == '/api/activities' && method == 'POST') {
      final raw = options.data;
      final body = raw is Map ? raw.cast<String, Object?>() : const <String, Object?>{};
      final title = (body['title'] ?? 'New Activity').toString();
      createdTitles.add(title);
      final created = _activityJson(
        id: 'act-created',
        title: title,
        location: (body['location'] ?? 'Campus').toString(),
        creatorId: 'me-1',
        creatorName: 'Aarav Sharma',
        isJoined: true,
        myStatus: 'MEMBER',
        maxMembers: body['maxMembers'] as int?,
      );
      detailById['act-created'] = created;
      return _json({'activity': created}, 201);
    }
    if (path == '/api/search' && method == 'GET') {
      final q = (options.queryParameters['q'] ?? '').toString().toLowerCase();
      final hits = [
        for (final a in [...discoverForYou, ...discoverCollege, ...discoverOneOnOne])
          if ((a['title'] ?? '').toString().toLowerCase().contains(q))
            {
              'id': a['id'],
              'title': a['title'],
              'location': a['location'],
              'coverColor': a['coverColor'],
              'startDate': a['startDate'],
              'endDate': a['endDate'],
              'slotsFilled': a['memberCount'],
              'maxMembers': a['maxMembers'] ?? 0,
              'hostId': a['creatorId'],
              'hostName': 'Riya Verma',
              'members': <Object?>[],
            },
      ];
      return _json({'activities': hits, 'nextCursor': null});
    }
    if (path.startsWith('/api/activities/') && path.endsWith('/discussion')) {
      final id = path.split('/')[3];
      if (method == 'GET') {
        return _json({
          'messages': discussionById[id] ?? <Object?>[],
          'nextCursor': null,
        });
      }
      if (method == 'POST') {
        final body = options.data is Map
            ? (options.data as Map).cast<String, Object?>()
            : const <String, Object?>{};
        final text = (body['text'] ?? '').toString();
        discussionSent.add(text);
        final msg = {
          'id': 'disc-sent-${discussionSent.length}',
          'activityId': id,
          'userId': 'me-1',
          'text': text,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'user': {
            'id': 'me-1',
            'username': 'aarav',
            'displayName': 'Aarav Sharma',
          },
        };
        discussionById.putIfAbsent(id, () => []).add(msg);
        return _json(msg, 201);
      }
    }
    if (path.startsWith('/api/activities/') && path.endsWith('/cancel') && method == 'POST') {
      cancelCalls.add(path.split('/')[3]);
      if (failCancel) return _json({'message': 'Only the host can cancel.'}, 403);
      return _json({'success': true});
    }
    if (path.startsWith('/api/activities/') &&
        (path.endsWith('/join') || path.endsWith('/decline')) &&
        method == 'POST') {
      final id = path.split('/')[3];
      final going = path.endsWith('/join');
      rsvpCalls.add('$id:${going ? 'GOING' : 'NOT_GOING'}');
      if (failRsvp) return _json({'message': 'This activity is full.'}, 409);
      final cur = detailById[id];
      if (cur != null) {
        detailById[id] = {
          ...cur,
          'isJoined': going,
          'myStatus': going ? 'MEMBER' : 'NOT_GOING',
          'memberCount': going ? 2 : 1,
        };
      }
      return _json({
        'status': going ? 'GOING' : 'NOT_GOING',
        'accessRevoked': !going,
      });
    }
    if (path.startsWith('/api/activities/') && path.endsWith('/invitations/status')) {
      return _json({'statuses': const <String, Object?>{}});
    }
    if (path.startsWith('/api/activities/') && method == 'GET') {
      final id = path.split('/')[3];
      if (detailErrorStatus != null) {
        return _json(
          {
            'code': detailErrorCode ?? 'COLLEGE_RESTRICTED',
            'message': 'This activity is restricted to students at IIT Bombay.',
          },
          detailErrorStatus!,
        );
      }
      final found = detailById[id];
      if (found == null) {
        return _json({'code': 'ACTIVITY_NOT_FOUND', 'message': 'Not found'}, 404);
      }
      return _json(found);
    }
    if (path == '/api/users/connections') {
      return _json({
        'users': [
          {
            'id': 'u-2',
            'username': 'kabir',
            'displayName': 'Kabir Mehta',
          },
        ],
      });
    }
    return _json({});
  }

  @override
  void close({bool force = false}) {}
}

Future<(ProviderContainer, GoRouter)> _pumpCrewApp(
  WidgetTester tester, {
  required _MockCrewAdapter adapter,
  _FakeRealtime? realtime,
  String initialPath = '/crew',
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final flags = _MemoryFlagsStore();
  final rt = realtime ?? _FakeRealtime();
  if (realtime == null) addTearDown(rt.dispose);
  final cacheDir = Directory.systemTemp.createTempSync('meetifyy_crew_test_');
  addTearDown(() {
    if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
  });

  final userJson = <String, Object?>{
    'id': 'me-1',
    'username': 'aarav',
    'displayName': 'Aarav Sharma',
    'email': 'aarav@iitd.ac.in',
    'verificationStatus': adapter.verified ? 'VERIFIED' : 'UNVERIFIED',
    'collegeName': adapter.collegeName,
    if (adapter.collegeName != null)
      // AffiliationView (campus-affiliation.util.ts presentAffiliation).
      'campusAffiliation': {
        'collegeId': 'col-1',
        'collegeName': adapter.collegeName,
        'logoUrl': null,
        'email': 'aa***@iitd.ac.in',
        'method': 'CAMPUS_OTP',
        'verifiedAt': '2026-09-01T10:00:00.000Z',
        'active': true,
      },
  };

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(
        SessionState.signedIn(CurrentUser.fromJson(userJson)),
      ),
      onlineProvider.overrideWith(_OnlineNotifier.new),
      appCacheDirectoryProvider.overrideWithValue(() async => cacheDir),
      appConfigProvider.overrideWithValue(
        AppConfig.parse(const {
          'MEETIFYY_ENV': 'development',
          'MEETIFYY_API_URL': 'https://api.example.test',
          'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
          'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
          'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
        }),
      ),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
      localFlagsProvider.overrideWithValue(flags),
      realtimeProvider.overrideWithValue(rt),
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

  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MeetifyyApp(),
    ),
  );
  await tester.pumpAndSettle();
  router.go(initialPath);
  await tester.pumpAndSettle();
  return (container, router);
}

void main() {
  group('Crew domain rules', () {
    test('CrewTab visibility, query parsing, and My Activities bucketing', () {
      expect(
        CrewTab.visibleTabs(hasCollege: true),
        [
          CrewTab.all,
          CrewTab.college,
          CrewTab.oneOnOne,
          CrewTab.myActivities,
          CrewTab.saved,
        ],
      );
      expect(
        CrewTab.visibleTabs(hasCollege: false),
        [CrewTab.all, CrewTab.oneOnOne, CrewTab.myActivities, CrewTab.saved],
      );
      expect(CrewTab.fromQuery('college', hasCollege: false), CrewTab.all);
      expect(CrewTab.fromQuery('my-activities', hasCollege: true), CrewTab.myActivities);

      final now = DateTime.utc(2026, 11, 24, 15, 0);
      final ongoing = CrewActivity(
        id: '1',
        creatorId: 'me',
        title: 'Ongoing',
        startDate: now.subtract(const Duration(minutes: 10)),
        endDate: now.add(const Duration(minutes: 50)),
      );
      final upcoming = CrewActivity(
        id: '2',
        creatorId: 'me',
        title: 'Upcoming',
        startDate: now.add(const Duration(hours: 2)),
        endDate: now.add(const Duration(hours: 3)),
      );
      final past = CrewActivity(
        id: '3',
        creatorId: 'me',
        title: 'Past',
        startDate: now.subtract(const Duration(hours: 3)),
        endDate: now.subtract(const Duration(hours: 1)),
      );

      final buckets = partitionMyActivities([past, upcoming, ongoing], now: now);
      expect(buckets.ongoing.map((a) => a.id), ['1']);
      expect(buckets.upcoming.map((a) => a.id), ['2']);
      expect(buckets.past.map((a) => a.id), ['3']);
    });

    test('activityDateOptions 15-min slots, 30d span, and 9-rule validation order', () {
      final day = DateTime(2026, 11, 25);
      final slots = buildActivityTimeSlots(
        day: day,
        minDateTime: DateTime(2026, 11, 25, 10, 0),
      );
      expect(slots.length, 96);
      expect(slots.first.disabled, isTrue);
      expect(slots[40].minutes, 600);
      expect(slots[40].disabled, isFalse);

      final now = DateTime(2026, 11, 24, 12, 0);
      expect(
        activityPublishBlockReason(
          title: '',
          location: '',
          description: '',
          dateRange: const ActivityDateRangeDraft(),
          now: now,
        ),
        'Add a title to publish',
      );
      expect(
        activityPublishBlockReason(
          title: 'x' * 31,
          location: 'Lib',
          description: '',
          dateRange: const ActivityDateRangeDraft(),
          now: now,
        ),
        'Title must be 30 characters or less',
      );
      expect(
        activityPublishBlockReason(
          title: 'Study',
          location: '',
          description: '',
          dateRange: const ActivityDateRangeDraft(),
          now: now,
        ),
        'Add a location to publish',
      );
      expect(
        activityPublishBlockReason(
          title: 'Study',
          location: 'Lib',
          description: '',
          dateRange: const ActivityDateRangeDraft(),
          now: now,
        ),
        'Choose a date and time',
      );
      expect(
        activityPublishBlockReason(
          title: 'Study',
          location: 'Lib',
          description: '',
          dateRange: ActivityDateRangeDraft(
            startDate: DateTime(2026, 11, 24),
            startMinutes: 13 * 60,
            endDate: DateTime(2027, 1, 5),
            endMinutes: 14 * 60,
          ),
          now: now,
        ),
        'An activity can run for at most 30 days',
      );
      expect(
        activityPublishBlockReason(
          title: 'Study',
          location: 'Lib',
          description: 'Bring notes',
          dateRange: ActivityDateRangeDraft(
            startDate: DateTime(2026, 11, 24),
            startMinutes: 14 * 60,
            endDate: DateTime(2026, 11, 24),
            endMinutes: 15 * 60,
          ),
          now: now,
        ),
        isNull,
      );
    });
  });

  group('Crew screens', () {
    testWidgets('CrewScreen renders sections, InstantMatchCard for verified users, and My Activities buckets',
        (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew');

      expect(find.byType(CrewScreen), findsOneWidget);
      expect(find.byType(InstantMatchCard), findsOneWidget);
      expect(find.byType(CreateActivityCard), findsOneWidget);
      expect(find.text('Sunset Badminton'), findsOneWidget);

      // Switch to My Activities -> verifies Ongoing / Upcoming / Past buckets.
      await tester.ensureVisible(find.text('My Activities'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Activities'));
      await tester.pumpAndSettle();
      expect(find.text('Live Jam Session'), findsOneWidget);
      expect(find.text('Hackathon Prep'), findsOneWidget);
      expect(find.text('Last Week Run'), findsOneWidget);
    });

    testWidgets('an empty All tab and the Instant Match card are drawn as the website draws them', (tester) async {
      // Compared with the Capacitor app on the I2208 (2026-11-25).
      final adapter = _MockCrewAdapter(verified: true)
        ..discoverForYou = []
        ..discoverCollege = []
        ..discoverOneOnOne = [];
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew');

      // `.subEmptyFull.subEmptyAll`: at least max(160, 100dvh - 485) tall, a
      // faint dashed border (0.1 black in light) and a 0.02 fill.
      final empty = find.ancestor(of: find.text('No activities yet.'), matching: find.byType(CustomPaint)).first;
      final viewport = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(tester.getSize(empty).height, greaterThanOrEqualTo(viewport - 485 - 0.5));
      final dashed = tester.widget<CustomPaint>(empty).foregroundPainter;
      expect(dashed, isA<CssDashedBorder>());
      expect((dashed! as CssDashedBorder).color, const Color.fromRGBO(0, 0, 0, 0.1));

      // `.scene`: the map on the right 46% of the card at 0.85.
      final card = find.byType(InstantMatchCard);
      final fraction = tester.widget<FractionallySizedBox>(
        find.descendant(of: card, matching: find.byType(FractionallySizedBox)),
      );
      expect(fraction.widthFactor, 0.46);
      final opacity = tester.widget<Opacity>(
        find.ancestor(
          of: find.descendant(of: card, matching: find.byType(ShaderMask)),
          matching: find.byType(Opacity),
        ).first,
      );
      expect(opacity.opacity, 0.85);
    });

    testWidgets('Crew sits on the Home page gradient with 16 px gutters, 8 px between like components, 16 px between kinds', (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew');

      expect(find.descendant(of: find.byType(CrewScreen), matching: find.byType(PageGradient)), findsOneWidget);

      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final instant = tester.getRect(find.byType(InstantMatchCard));
      final create = tester.getRect(find.byType(CreateActivityCard));
      expect(instant.left, 16);
      expect(width - instant.right, 16);
      expect(create.left, 16);
      expect(width - create.right, 16);
      // The two banners are the same kind: 8 px apart.
      expect(create.top - instant.bottom, 8);
      // The tabs are a different kind from the banners: 16 px.
      final tabs = tester.getRect(find.text('All').first);
      final tabPill = tester.getRect(find.ancestor(of: find.text('All').first, matching: find.byType(Container)).first);
      expect(tabs.isEmpty, isFalse);
      expect(instant.top - tabPill.bottom, 16);
      // Cards in a section are 8 px apart.
      final cards = find.byType(CrewCard);
      if (cards.evaluate().length >= 2) {
        final a = tester.getRect(cards.at(0));
        final b = tester.getRect(cards.at(1));
        if (b.top > a.bottom && b.top - a.bottom < 16) expect(b.top - a.bottom, 8);
        expect(a.left, 16);
      }
    });

    testWidgets('CrewScreen hides InstantMatchCard for unverified users', (tester) async {
      final adapter = _MockCrewAdapter(verified: false);
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew');

      expect(find.byType(CrewScreen), findsOneWidget);
      expect(find.byType(InstantMatchCard), findsNothing);
    });

    testWidgets('CrewSearchScreen runs debounced remote search on All tab', (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew/search');

      expect(find.byType(CrewSearchScreen), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Badminton');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(find.text('Sunset Badminton'), findsOneWidget);
    });

    testWidgets('ActivityDetailScreen handles RSVP In -> Out private confirmation and live discussion',
        (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      final rt = _FakeRealtime();
      addTearDown(rt.dispose);
      await _pumpCrewApp(
        tester,
        adapter: adapter,
        realtime: rt,
        initialPath: '/crew/act-1',
      );

      expect(find.byType(ActivityDetailScreen), findsOneWidget);
      expect(find.text('Sunset Badminton'), findsOneWidget);
      expect(find.text('Bring extra shuttlecocks!'), findsOneWidget);

      // Tap "I'm in" -> sends GOING RSVP.
      await tester.tap(find.text("I'm in"));
      await tester.pumpAndSettle();
      expect(adapter.rsvpCalls, contains('act-1:GOING'));

      // Push live discussion message over Socket.IO.
      rt.push('activity_discussion:new', {
        'id': 'disc-live-1',
        'activityId': 'act-1',
        'userId': 'host-1',
        'text': 'Court 2 is free right now!',
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'user': {
          'id': 'host-1',
          'username': 'host-1',
          'displayName': 'Riya Verma',
        },
      });
      await tester.pumpAndSettle();
      expect(find.text('Court 2 is free right now!'), findsOneWidget);

      // Private activity: tapping "I'm out" opens confirmation sheet before decline.
      await tester.tap(find.text("I'm out"));
      await tester.pumpAndSettle();
      expect(find.text('Not going?'), findsOneWidget);
      await tester.tap(find.text("I'm out").last);
      await tester.pumpAndSettle();
      expect(adapter.rsvpCalls, contains('act-1:NOT_GOING'));
    });

    testWidgets('live: a member joining or leaving moves the count; a new activity refetches', (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      final rt = _FakeRealtime();
      addTearDown(rt.dispose);
      final (c, _) = await _pumpCrewApp(tester, adapter: adapter, realtime: rt);
      int count() => c.read(crewDiscoverProvider).data.forYou.items.firstWhere((a) => a.id == 'act-1').memberCount;
      final start = count();
      rt.push('domainEvent', {
        'type': 'activity.memberJoined',
        'data': {'activityId': 'act-1'},
      });
      await tester.pump();
      expect(count(), start + 1);
      rt.push('domainEvent', {
        'type': 'activity.memberLeft',
        'data': {'activityId': 'act-1'},
      });
      await tester.pump();
      expect(count(), start);
      rt.push('domainEvent', {
        'type': 'activity.memberLeft',
        'data': {'activityId': 'act-1'},
      });
      rt.push('domainEvent', {
        'type': 'activity.memberLeft',
        'data': {'activityId': 'act-1'},
      });
      await tester.pump();
      expect(count(), greaterThanOrEqualTo(1), reason: 'the host always counts');

      adapter.discoverForYou = [
        ...adapter.discoverForYou,
        _activityJson(id: 'act-new', title: 'Night Run', location: 'Track'),
      ];
      rt.push('domainEvent', {'type': 'activity.created', 'data': {'id': 'act-new'}});
      await tester.pumpAndSettle();
      expect(c.read(crewDiscoverProvider).data.forYou.items.map((a) => a.id), contains('act-new'));
    });

    group('the detail controller', () {
      Future<(ProviderContainer, _MockCrewAdapter)> open(WidgetTester tester) async {
        final adapter = _MockCrewAdapter(verified: true);
        final (container, _) = await _pumpCrewApp(tester, adapter: adapter);
        final sub = container.listen(activityDetailProvider('act-1'), (_, _) {});
        addTearDown(sub.close);
        await tester.pumpAndSettle();
        expect(container.read(activityDetailProvider('act-1')).activity, isNotNull);
        return (container, adapter);
      }

      testWidgets("I'm in shows at once and stays when the server agrees", (tester) async {
        final (c, adapter) = await open(tester);
        final before = c.read(activityDetailProvider('act-1')).activity!;
        final done = c.read(activityDetailProvider('act-1').notifier).rsvpIn();
        final optimistic = c.read(activityDetailProvider('act-1')).activity!;
        expect(optimistic.isJoined, isTrue, reason: 'before the server answers');
        expect(optimistic.memberCount, before.memberCount + 1);
        expect(optimistic.members.map((m) => m.userId), contains('me-1'));
        await tester.pumpAndSettle();
        expect(await done, isTrue);
        expect(c.read(activityDetailProvider('act-1')).activity!.isJoined, isTrue);
        expect(adapter.rsvpCalls, ['act-1:GOING']);
      });

      testWidgets("a refused I'm in puts everything back and says why", (tester) async {
        final (c, adapter) = await open(tester);
        adapter.failRsvp = true;
        final before = c.read(activityDetailProvider('act-1')).activity!;
        final done = c.read(activityDetailProvider('act-1').notifier).rsvpIn();
        await tester.pumpAndSettle();
        expect(await done, isFalse);
        final after = c.read(activityDetailProvider('act-1'));
        expect(after.activity!.isJoined, before.isJoined);
        expect(after.activity!.memberCount, before.memberCount);
        expect(after.activity!.members.map((m) => m.userId), isNot(contains('me-1')));
        expect(after.rsvpBusy, isFalse);
        expect(find.text('This activity is full.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      });

      testWidgets('offline, an RSVP is refused without a request', (tester) async {
        final (c, adapter) = await open(tester);
        (c.read(onlineProvider.notifier) as _OnlineNotifier).set(false);
        final offline = c.read(activityDetailProvider('act-1').notifier).rsvpIn();
        await tester.pump();
        expect(await offline, isFalse);
        expect(adapter.rsvpCalls, isEmpty);
        expect(c.read(activityDetailProvider('act-1')).activity!.isJoined, isFalse);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      });

      testWidgets('cancelling marks the activity cancelled; a refusal leaves it as it was', (tester) async {
        final (c, adapter) = await open(tester);
        adapter.failCancel = true;
        var refused = c.read(activityDetailProvider('act-1').notifier).cancelActivity();
        await tester.pumpAndSettle();
        expect(await refused, isFalse);
        expect(c.read(activityDetailProvider('act-1')).activity!.status, isNot(CrewActivityStatus.cancelled));
        expect(c.read(activityDetailProvider('act-1')).cancelling, isFalse);
        adapter.failCancel = false;
        refused = c.read(activityDetailProvider('act-1').notifier).cancelActivity();
        await tester.pumpAndSettle();
        expect(await refused, isTrue);
        expect(c.read(activityDetailProvider('act-1')).activity!.status, CrewActivityStatus.cancelled);
        expect(adapter.cancelCalls, ['act-1', 'act-1']);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      });
    });

    testWidgets('ActivityDetailScreen renders 403 COLLEGE_RESTRICTED access denial state',
        (tester) async {
      final adapter = _MockCrewAdapter(
        verified: true,
        detailErrorStatus: 403,
        detailErrorCode: 'COLLEGE_RESTRICTED',
      );
      await _pumpCrewApp(
        tester,
        adapter: adapter,
        initialPath: '/crew/act-restricted',
      );

      expect(find.byType(NotFoundState), findsOneWidget);
      expect(find.text('This activity is from another college'), findsOneWidget);
      expect(find.text('Back to Crew'), findsOneWidget);
    });

    testWidgets('CreateActivityScreen surfaces publish validation hint and opens Cover, Date & Time, and Capacity sheets',
        (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew/create');

      expect(find.byType(CreateActivityScreen), findsOneWidget);
      expect(find.text('Publish'), findsOneWidget);

      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();
      expect(find.text('Add a title to publish'), findsOneWidget);

      // Open Cover picker sheet -> verify Images/GIFs tabs -> close.
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      expect(find.text('Images'), findsOneWidget);
      expect(find.text('GIFs'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Open Date & Time sheet -> verify native calendar + Clear/Done controls -> close.
      await tester.ensureVisible(find.text('Date & Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Date & Time'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Open Capacity sheet -> select One-on-one -> reflects "One-on-one".
      await tester.ensureVisible(find.text('Capacity'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Capacity'));
      await tester.pumpAndSettle();
      expect(find.text('One-on-one'), findsOneWidget);
      await tester.tap(find.text('One-on-one'));
      await tester.pumpAndSettle();
      expect(find.text('One-on-one'), findsOneWidget);
    });

    testWidgets(
        'CreateActivityScreen has borderless boxes, toggles visibility menu without stacking, and positions sheet handles consistently',
        (tester) async {
      final adapter = _MockCrewAdapter(verified: true);
      await _pumpCrewApp(tester, adapter: adapter, initialPath: '/crew/create');

      // 1. All form boxes use borderless liquid glass surfaces and generous sizing.
      void expectLiquidGlassBox(Finder child, {required double minHeight}) {
        final glassFinder = find
            .ancestor(of: child, matching: find.byType(CustomPaint))
            .first;
        final paint = tester.widget<CustomPaint>(glassFinder);
        expect(paint.painter, isA<GlassPainter>());
        final glass = paint.painter! as GlassPainter;
        expect(glass.spec.border.a, 0);
        expect(glass.spec.insets, isEmpty);
        expect(tester.getSize(glassFinder).height, greaterThanOrEqualTo(minHeight));
      }

      expectLiquidGlassBox(find.text('Untitled activity'), minHeight: 58);
      expectLiquidGlassBox(find.text('Add a description'), minHeight: 112);
      expectLiquidGlassBox(find.text('Date & Time'), minHeight: 58);
      expectLiquidGlassBox(find.text('Add location'), minHeight: 58);
      expectLiquidGlassBox(find.text('Who can see this activity'), minHeight: 58);
      expectLiquidGlassBox(find.text('Capacity'), minHeight: 58);

      // 2. Visibility menu toggles open on 1st tap and closes on 2nd tap (no stacking).
      await tester.ensureVisible(find.text('Who can see this activity'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Who can see this activity'));
      await tester.pumpAndSettle();
      expect(find.text('Private'), findsOneWidget);

      await tester.tap(find.text('Who can see this activity'));
      await tester.pumpAndSettle();
      expect(find.text('Private'), findsNothing);

      // 3. Handle pill sits with proper top inset (>= 12 px) in all three sheets.
      Future<void> verifySheetHandleTop(Finder trigger) async {
        await tester.ensureVisible(trigger);
        await tester.pumpAndSettle();
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        final handleRect = tester.getRect(find.byType(DragSheetHandle));
        final surfaceClip = find
            .ancestor(
              of: find.byType(DragSheetHandle),
              matching: find.byType(ClipRRect),
            )
            .first;
        final sheetRect = tester.getRect(surfaceClip);
        expect(handleRect.top - sheetRect.top, closeTo(12, 0.5));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await verifySheetHandleTop(find.text('Change'));
      await verifySheetHandleTop(find.text('Date & Time'));
      await verifySheetHandleTop(find.text('Capacity'));
    });

    testWidgets(
        'Date & Time sheet uses 15-min intervals, auto-sets current time for today, and supports continuous range drag',
        (tester) async {
      final fixedNow = DateTime(2026, 11, 10, 14, 20); // Tue Nov 10, 2:20 PM
      ActivityDateRangeDraft? result;

      await tester.pumpWidget(
        MeetifyyTheme(
          data: MeetifyyThemeData.dark,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Navigator(
              onGenerateRoute: (_) => PageRouteBuilder<void>(
                pageBuilder: (context, _, _) => Center(
                  child: Pressable(
                    onTap: () async {
                      result = await showActivityDateTimeSheet(
                        context: context,
                        initial: const ActivityDateRangeDraft(),
                        clock: () => fixedNow,
                      );
                    },
                    child: const Text('Open Picker'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      // 15-minute interval label.
      expect(find.text('Start time (15-min intervals)'), findsOneWidget);

      // Selecting today's date (10) automatically moves start time to 2:30 PM.
      await tester.tap(find.text('10'));
      await tester.pumpAndSettle();
      expect(find.text('Nov 10 · 2:30 PM'), findsOneWidget);

      // Drag from 10 across to 14 -> fills continuous range Nov 10..Nov 14.
      final startPos = tester.getCenter(find.text('10'));
      final midPos = tester.getCenter(find.text('14'));
      final crossRowPos = tester.getCenter(find.text('18'));
      final gesture = await tester.startGesture(startPos);
      await tester.pump();
      await gesture.moveTo(Offset.lerp(startPos, midPos, 0.5)!);
      await tester.pump();
      await gesture.moveTo(midPos);
      await tester.pump();
      expect(find.text('Nov 14 · Pick time'), findsOneWidget);

      // Continue dragging downward across week boundary to 18 (must not dismiss sheet).
      await gesture.moveTo(crossRowPos);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Nov 18 · Pick time'), findsOneWidget);

      // Tap Done -> returns selected range.
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.startDate, DateTime(2026, 11, 10));
      expect(result!.startMinutes, 14 * 60 + 30);
      expect(result!.endDate, DateTime(2026, 11, 18));
    });
  });
}
