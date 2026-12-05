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
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/network/saved_copies.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/app_directories.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/core/network/offline_reads.dart';
import 'package:meetifyy/features/campus/campus.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Finder _pressable(String label) =>
    find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label);

class _OnlineNotifier extends OnlineStatus {
  @override
  bool build() => true;

  void set({required bool online}) => state = online;
}

/// Kept answers in memory: a real file write never finishes inside a widget test.
class _MemoryVault implements ResponseVault {
  _MemoryVault(this._ownerOf);

  final String? Function() _ownerOf;
  final Map<String, Object?> _answers = {};

  @override
  String? get owner => _ownerOf();

  @override
  bool keeps(String path, Map<String, Object?>? query) => OfflineReads.keeps(path, query);

  @override
  Future<Object?> read(String owner, String key) async => _answers['$owner|$key'];

  @override
  Object? peek(String owner, String key) => _answers['$owner|$key'];

  @override
  void write(String owner, String key, Object? body, {bool force = false}) => _answers['$owner|$key'] = body;

  @override
  void remove(String owner, String key) => _answers.remove('$owner|$key');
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

class _MockCampusAdapter implements HttpClientAdapter {
  _MockCampusAdapter({
    required this.affiliationActive,
    List<Map<String, Object?>>? colleges,
    List<Map<String, Object?>>? directoryUsers,
    List<Map<String, Object?>>? campusCommunities,
  })  : colleges = colleges ?? _defaultColleges(),
        directoryUsers = directoryUsers ?? _defaultDirectory(),
        campusCommunities = campusCommunities ?? _defaultCommunities();

  bool affiliationActive;
  final List<Map<String, Object?>> colleges;
  final List<Map<String, Object?>> directoryUsers;
  final List<Map<String, Object?>> campusCommunities;

  Map<String, Object?>? lastRequestCollegeBody;
  Map<String, Object?>? lastSendOtpBody;
  Map<String, Object?>? lastVerifyOtpBody;
  final List<Map<String, Object?>> directoryQueries = <Map<String, Object?>>[];
  bool failNextDirectoryPage = false;

  /// Every request fails as if the phone had no connection.
  bool offline = false;
  final List<String> communitySearches = <String>[];

  static List<Map<String, Object?>> _defaultColleges() => [
        for (var i = 1; i <= 9; i++)
          {
            'id': 'col-$i',
            'name': i == 1 ? 'IIT Delhi' : 'Campus College $i',
            'domains': [i == 1 ? 'iitd.ac.in' : 'college$i.edu'],
          },
      ];

  static List<Map<String, Object?>> _defaultDirectory() => [
        {
          'id': 'u-2',
          'username': 'diya',
          'displayName': 'Diya Verma',
          'course': 'course-btech',
          'passingYear': 2027,
          'isCampusRep': true,
          'collegeName': 'IIT Delhi',
        },
        {
          'id': 'u-3',
          'username': 'rohan',
          'displayName': 'Rohan Roy',
          'course': 'course-mtech',
          'passingYear': 2026,
          'blocked': true,
        },
      ];

  static List<Map<String, Object?>> _defaultCommunities() => [
        {
          'id': 'cc-1',
          'name': 'IITD Design Society',
          'description': 'Visual & product design on campus.',
          'color': 'linear-gradient(135deg, #2563EB, #1D4ED8)',
          'ownerId': 'u-2',
          'isCampusCommunity': true,
          'isJoined': false,
          'memberCount': 85,
          'createdAt': '2026-10-01T00:00:00.000Z',
        },
        {
          'id': 'cc-2',
          'name': 'Robotics Guild',
          'description': 'Autonomous bots.',
          'color': 'linear-gradient(135deg, #10B981, #059669)',
          'ownerId': 'u-2',
          'isCampusCommunity': true,
          'isJoined': true,
          'memberCount': 42,
          'createdAt': '2026-10-02T00:00:00.000Z',
        },
      ];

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
    if (offline) throw DioException.connectionError(requestOptions: options, reason: 'no route');
    final method = options.method.toUpperCase();
    final path = options.path;
    final qp = options.queryParameters;

    if (method == 'GET' && path == '/api/campus/affiliation') {
      return _json(200, {
        'affiliation': affiliationActive
            ? {
                'active': true,
                'collegeId': 'col-1',
                'collegeName': 'IIT Delhi',
                'collegeEmail': 'aarav@iitd.ac.in',
              }
            : {'active': false},
        'pending': null,
      });
    }
    if (method == 'GET' && path == '/api/academics/colleges') {
      return _json(200, {'colleges': colleges});
    }
    if (method == 'GET' && path == '/api/academics/catalog') {
      return _json(200, {
        'courses': const [
          {
            'id': 'course-btech',
            'name': 'B.Tech',
            'branches': [
              {'id': 'cs', 'name': 'CSE'},
            ],
          },
          {
            'id': 'course-mtech',
            'name': 'M.Tech',
            'branches': [
              {'id': 'ai', 'name': 'AI'},
            ],
          },
        ],
      });
    }
    if (method == 'POST' && path == '/api/auth/request-college') {
      lastRequestCollegeBody = options.data is Map
          ? Map<String, Object?>.from(options.data! as Map)
          : null;
      return _json(201, {'ok': true});
    }
    if (method == 'POST' && path == '/api/campus/affiliation/otp') {
      lastSendOtpBody = options.data is Map
          ? Map<String, Object?>.from(options.data! as Map)
          : null;
      return _json(200, {
        'emailMasked': 'a***@iitd.ac.in',
        'expiresInMinutes': 10,
      });
    }
    if (method == 'POST' && path == '/api/campus/affiliation/verify') {
      lastVerifyOtpBody = options.data is Map
          ? Map<String, Object?>.from(options.data! as Map)
          : null;
      affiliationActive = true;
      return _json(200, {
        'affiliation': {
          'active': true,
          'collegeId': 'col-1',
          'collegeName': 'IIT Delhi',
          'collegeEmail': 'aarav@iitd.ac.in',
        },
      });
    }
    if (method == 'GET' && path == '/api/users/campus') {
      return _json(200, {'users': directoryUsers});
    }
    if (method == 'GET' && path == '/api/users/directory') {
      directoryQueries.add(Map<String, Object?>.from(qp));
      final search = (qp['search']?.toString() ?? '').trim().toLowerCase();
      final course = qp['course']?.toString();
      final year = qp['year']?.toString();
      final filtered = [
        for (final u in directoryUsers)
          if ((search.isEmpty ||
                  (u['displayName']?.toString().toLowerCase().contains(search) ??
                      false) ||
                  (u['username']?.toString().toLowerCase().contains(search) ??
                      false)) &&
              (course == null || course == 'All' || u['course'] == course) &&
              (year == null || '${u['passingYear'] ?? ''}' == year))
            u,
      ];
      // Cursor paging (an offset as the cursor), as /users/directory pages.
      final limit = int.tryParse(qp['limit']?.toString() ?? '') ?? filtered.length;
      final from = int.tryParse(qp['cursor']?.toString() ?? '') ?? 0;
      if (from > 0 && failNextDirectoryPage) {
        failNextDirectoryPage = false;
        return _json(503, {'message': 'down'});
      }
      final to = (from + limit).clamp(0, filtered.length);
      return _json(200, {
        'users': filtered.sublist(from.clamp(0, filtered.length), to),
        'nextCursor': to < filtered.length ? '$to' : null,
      });
    }
    if (method == 'GET' && path == '/api/communities/campus') {
      final search = (qp['search']?.toString() ?? '').trim();
      communitySearches.add(search);
      final q = search.toLowerCase();
      return _json(200, [
        for (final c in campusCommunities)
          if (q.isEmpty || (c['name']?.toString().toLowerCase().contains(q) ?? false))
            c,
      ]);
    }
    if (method == 'GET' && path == '/api/campus-events') {
      return _json(200, {'events': const <Object?>[], 'nextCursor': null});
    }
    if (method == 'GET' && path == '/api/activities') {
      return _json(200, {'activities': const <Object?>[]});
    }
    if (method == 'GET' && path == '/api/notifications/unread-count') {
      return _json(200, {'count': 0});
    }
    return _json(200, {});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _verifiedUser({
  bool isCampusRep = false,
  String email = 'aarav@gmail.com',
}) =>
    {
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'email': email,
      'course': 'course-btech',
      'passingYear': 2027,
      'verificationStatus': 'VERIFIED',
      'isCampusRep': isCampusRep,
      'campusAffiliation': const {
        'active': true,
        'collegeId': 'col-1',
        'collegeName': 'IIT Delhi',
        'collegeEmail': 'aarav@iitd.ac.in',
      },
      'collegeId': 'col-1',
      'collegeName': 'IIT Delhi',
    };

Map<String, Object?> _unaffiliatedUser({
  String email = 'u-me@meetifyy.user',
  String displayName = '',
}) =>
    {
      'id': 'u-me',
      'username': 'aarav',
      'displayName': displayName,
      'email': email,
      'verificationStatus': 'UNVERIFIED',
    };

Future<({ProviderContainer container, GoRouter router, _MockCampusAdapter adapter})>
    _pumpCampusApp(
  WidgetTester tester, {
  required Map<String, Object?> userJson,
  required _MockCampusAdapter adapter,
  bool keepAnswers = false,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final cacheDir = Directory.systemTemp.createTempSync('meetifyy_campus_test_');
  addTearDown(() {
    if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
  });

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(
        SessionState.signedIn(CurrentUser.fromJson(userJson)),
      ),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      appCacheDirectoryProvider.overrideWithValue(() async => cacheDir),
      onlineProvider.overrideWith(_OnlineNotifier.new),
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
            // The same wiring as the app's apiProvider, for the test that
            // reads kept answers.
            vault: keepAnswers ? _MemoryVault(() => ref.read(sessionControllerProvider).user?.id) : null,
            onAnswer: (path, {required saved}) => ref.read(savedCopiesProvider.notifier).answered(path, saved: saved),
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
  return (container: container, router: router, adapter: adapter);
}

void main() {
  testWidgets('Campus Hub with no connection shows the saved copy, and replaces it when the connection returns',
      (tester) async {
    final adapter = _MockCampusAdapter(affiliationActive: true);
    final h = await _pumpCampusApp(
      tester,
      userJson: _verifiedUser(),
      adapter: adapter,
      keepAnswers: true,
    );
    h.router.go('/campus');
    await tester.pumpAndSettle();
    expect(find.text('IITD Design Society'), findsOneWidget);
    expect(h.container.read(savedCopiesProvider), isEmpty);

    // The connection goes: the hub is read again and the saved copy stands in.
    adapter.offline = true;
    (h.container.read(onlineProvider.notifier) as _OnlineNotifier).set(online: false);
    unawaited(h.container.read(campusHubProvider.notifier).refresh());
    await tester.pumpAndSettle();
    expect(find.byType(OfflineScreen), findsNothing);
    expect(find.text('IITD Design Society'), findsOneWidget);
    expect(h.container.read(savedCopiesProvider), contains('/api/communities/campus'));

    // It comes back: the hub reads again by itself and the server's list wins.
    adapter.offline = false;
    // Only the new community: the hub shows a random two per session, so a
    // longer list would hide it in about one run in three.
    final chess = {...adapter.campusCommunities.first, 'id': 'cc-9', 'name': 'Chess Club'};
    adapter.campusCommunities
      ..clear()
      ..add(chess);
    (h.container.read(onlineProvider.notifier) as _OnlineNotifier).set(online: true);
    await tester.pumpAndSettle();
    expect(find.text('Chess Club'), findsOneWidget);
    expect(find.text('IITD Design Society'), findsNothing, reason: 'the saved copy is replaced, not merged');
    expect(h.container.read(savedCopiesProvider), isNot(contains('/api/communities/campus')));
  });

  testWidgets('Unaffiliated join flow: CollegePicker -> RequestCollege -> OTP verify -> Campus Hub',
      (tester) async {
    final adapter = _MockCampusAdapter(affiliationActive: false);
    final h = await _pumpCampusApp(
      tester,
      userJson: _unaffiliatedUser(),
      adapter: adapter,
    );

    h.router.go('/campus');
    await tester.pumpAndSettle();

    expect(find.byType(CampusJoinFlow), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('IIT Delhi'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('IIT Delhi'), findsOneWidget);

    // Scroll back up to search bar, filter narrows grid and offers Add your campus when unmatched.
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 600));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Stanford');
    await tester.pumpAndSettle();
    expect(find.text('No match for “Stanford”'), findsOneWidget);

    await tester.tap(find.text('Add your campus'));
    await tester.pumpAndSettle();

    // The sheet's four fields are the last four: the page under the sheet's
    // shade stays built (no frozen backdrop since 2026-11-25).
    final fields = find.byType(EditableText);
    expect(fields, findsAtLeastNWidgets(4));
    final first = fields.evaluate().length - 4;
    await tester.enterText(fields.at(first), 'Aarav Sharma');
    await tester.enterText(fields.at(first + 1), 'Stanford University');
    await tester.enterText(fields.at(first + 2), 'aarav@stanford.edu');
    await tester.enterText(fields.at(first + 3), 'aarav@gmail.com');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Send request'));
    await tester.pumpAndSettle();
    expect(adapter.lastRequestCollegeBody, {
      'name': 'Aarav Sharma',
      'collegeName': 'Stanford University',
      'collegeEmail': 'aarav@stanford.edu',
      'personalEmail': 'aarav@gmail.com',
    });
    expect(find.text('Request sent'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Clear search and select IIT Delhi.
    await tester.enterText(find.byType(EditableText).first, '');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('IIT Delhi'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(find.text('IIT Delhi').first);
    await tester.pumpAndSettle();

    expect(find.text('Send code'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'aarav@iitd.ac.in');
    await tester.pumpAndSettle();
    await tester.tap(_pressable('Send code'));
    await tester.pumpAndSettle();

    expect(adapter.lastSendOtpBody?['collegeId'], 'col-1');
    expect(find.text('Enter the code'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).last, '123456');
    await tester.pumpAndSettle();
    expect(adapter.lastVerifyOtpBody?['code'], '123456');

    // Transitions automatically into verified Campus Hub and loads sections.
    expect(find.byType(CampusJoinFlow), findsNothing);
    expect(find.text('You may know'), findsOneWidget);
    expect(find.text('Up next'), findsOneWidget);
    // Each appears twice: its colour block and its section title.
    expect(find.text('Communities'), findsNWidgets(2));
    expect(find.text('Activities'), findsNWidgets(2));
  });

  testWidgets('Campus Hub: rep + menu shows Create event and ?verify=change returns on cancel',
      (tester) async {
    final adapter = _MockCampusAdapter(affiliationActive: true);
    final h = await _pumpCampusApp(
      tester,
      userJson: _verifiedUser(isCampusRep: true),
      adapter: adapter,
    );

    h.router.go('/campus?verify=change');
    await tester.pumpAndSettle();
    expect(find.byType(CampusJoinFlow), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Keep my current college email'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep my current college email'));
    await tester.pumpAndSettle();

    expect(find.byType(CampusJoinFlow), findsNothing);
    // The rep badge sits inline at the end of the name (a WidgetSpan).
    expect(find.textContaining('IIT Delhi'), findsOneWidget);

    await tester.tap(_pressable('Create menu'));
    await tester.pumpAndSettle();
    expect(find.text('Create event'), findsOneWidget);
    expect(find.text('Create community'), findsOneWidget);
  });

  testWidgets('DirectoryScreen: self-card, rep notch, blocked row, filters + toggle-clear, search',
      (tester) async {
    final adapter = _MockCampusAdapter(affiliationActive: true);
    final h = await _pumpCampusApp(
      tester,
      userJson: _verifiedUser(),
      adapter: adapter,
    );

    h.router.go('/campus/directory');
    await tester.pumpAndSettle();

    expect(find.text('Student Directory'), findsOneWidget);
    expect(find.text('Aarav Sharma'), findsOneWidget);
    expect(find.text('Diya Verma'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);

    // Selecting Course filter triggers backend query; selecting again clears to 'All'.
    await tester.tap(_pressable('Course: Course'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('M.Tech').last);
    await tester.pumpAndSettle();
    expect(adapter.directoryQueries.last['course'], 'course-mtech');
    expect(find.text('Aarav Sharma'), findsNothing);

    await tester.tap(_pressable('Course: M.Tech'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('M.Tech').last);
    await tester.pumpAndSettle();
    expect(adapter.directoryQueries.last.containsKey('course'), isFalse);
    expect(find.text('Aarav Sharma'), findsOneWidget);

    // Search debounce queries backend.
    await tester.tap(_pressable('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Diya');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(adapter.directoryQueries.last['search'], 'Diya');
  });

  testWidgets('the directory pages by cursor, skips repeats, and keeps its rows when a page fails', (tester) async {
    final many = [
      for (var i = 0; i < 70; i++)
        {
          'id': 'd-$i',
          'username': 'student$i',
          'displayName': 'Student $i',
          'course': 'B.Tech',
          'passingYear': 2027,
        },
    ];
    final adapter = _MockCampusAdapter(affiliationActive: true, directoryUsers: many);
    final h = await _pumpCampusApp(tester, userJson: _verifiedUser(), adapter: adapter);
    h.router.go('/campus/directory');
    await tester.pumpAndSettle();
    DirectoryState read() => h.container.read(directoryProvider);
    expect(read().users, hasLength(30));
    expect(read().hasNextPage, isTrue);

    adapter.failNextDirectoryPage = true;
    unawaited(h.container.read(directoryProvider.notifier).loadMore());
    await tester.pumpAndSettle();
    expect(read().users, hasLength(30), reason: 'a failed page keeps what is shown');
    expect(read().loadingMore, isFalse);
    expect(read().hasNextPage, isTrue, reason: 'and can be tried again');

    unawaited(h.container.read(directoryProvider.notifier).loadMore());
    await tester.pumpAndSettle();
    unawaited(h.container.read(directoryProvider.notifier).loadMore());
    await tester.pumpAndSettle();
    expect(read().users, hasLength(70));
    expect(read().users.map((u) => u.id).toSet(), hasLength(70));
    expect(read().hasNextPage, isFalse);
    final requests = adapter.directoryQueries.length;
    unawaited(h.container.read(directoryProvider.notifier).loadMore());
    await tester.pumpAndSettle();
    expect(adapter.directoryQueries.length, requests, reason: 'nothing is asked past the end');
  });

  testWidgets('CampusCommunitiesScreen: list, debounced search & empty match state',
      (tester) async {
    final adapter = _MockCampusAdapter(affiliationActive: true);
    final h = await _pumpCampusApp(
      tester,
      userJson: _verifiedUser(),
      adapter: adapter,
    );

    h.router.go('/campus/communities');
    await tester.pumpAndSettle();

    expect(find.text('Communities'), findsOneWidget);
    expect(find.text('IITD Design Society'), findsOneWidget);
    expect(find.text('Robotics Guild'), findsOneWidget);

    await tester.tap(_pressable('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Zebra Club');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(adapter.communitySearches.last, 'Zebra Club');
    expect(find.text('No matches'), findsOneWidget);
  });
}
