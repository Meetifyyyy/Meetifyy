import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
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
import 'package:meetifyy/features/instant_match/instant_match.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';
import 'package:meetifyy_test_support/phone.dart';

class _OnlineNotifier extends OnlineStatus {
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

class _FakeMatchRealtime implements RealtimeService {
  final StreamController<SocketEvent> _events =
      StreamController<SocketEvent>.broadcast();
  final StreamController<SocketLifecycle> _lifecycle =
      StreamController<SocketLifecycle>.broadcast();
  final List<(String, List<Object?>)> emitted = <(String, List<Object?>)>[];
  final List<(String, List<Object?>)> ackedCalls = <(String, List<Object?>)>[];

  List<Map<String, Object?>> rosterPeople = [
    {
      'userId': 'peer-1',
      'activity': 'coffee',
      'timePreference': 'now',
      'area': 'cafeteria',
      'optionalDetail': 'Iced latte',
      'user': {
        'id': 'peer-1',
        'username': 'meera',
        'displayName': 'Meera Nair',
        'collegeName': 'IIT Delhi',
      },
    },
  ];

  Map<String, Object?>? currentChatState;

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
    ackedCalls.add((event, args));
    switch (event) {
      case 'queue:sync':
        return [
          {
            'status': 'ok',
            'state': const <String, Object?>{},
            'chat': currentChatState,
          },
        ];
      case 'queue:list':
        return [
          {'status': 'ok', 'people': rosterPeople},
        ];
      case 'queue:join':
        return [
          {
            'status': 'ok',
            'queuedAt': DateTime.now().millisecondsSinceEpoch,
            'stats': {'sameActivity': 2, 'total': 4},
          },
        ];
      case 'queue:cancel':
        return [
          {'status': 'ok'},
        ];
      case 'match:respond':
        return [
          {'status': 'ok'},
        ];
      case 'instant_match:chat_state':
        return [
          {'status': 'ok', 'state': currentChatState},
        ];
      case 'instant_match:leave':
        currentChatState = null;
        return [
          {'status': 'ok'},
        ];
      default:
        return [
          {'status': 'ok'},
        ];
    }
  }

  void push(String name, Map<String, Object?> payload) {
    _events.add(SocketEvent(name, [payload]));
  }

  void dispose() {
    unawaited(_events.close());
    unawaited(_lifecycle.close());
  }
}

class _MockMatchAdapter implements HttpClientAdapter {
  final List<String> sentMessages = <String>[];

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

    if (path == '/api/instant-match/state') {
      return _json({'state': const <String, Object?>{}, 'chat': null});
    }
    if (path == '/api/posts') {
      return _json({'posts': <Object?>[], 'nextCursor': null});
    }
    if (path == '/api/messages/conv-im-1' && method == 'GET') {
      return _json({'messages': <Object?>[], 'hasMore': false});
    }
    if (path == '/api/dm/conv-im-1/messages' && method == 'POST') {
      final body = options.data is Map
          ? (options.data as Map).cast<String, Object?>()
          : const <String, Object?>{};
      final text = (body['text'] ?? '').toString();
      sentMessages.add(text);
      return _json({
        'id': 'msg-${sentMessages.length}',
        'conversationId': 'conv-im-1',
        'senderId': 'me-1',
        'text': text,
        'type': 'TEXT',
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      });
    }
    return _json({});
  }

  @override
  void close({bool force = false}) {}
}

Future<(ProviderContainer, GoRouter)> _pumpMatchApp(
  WidgetTester tester, {
  required _MockMatchAdapter adapter,
  required _FakeMatchRealtime realtime,
  bool verified = true,
  GpsLocationFetcher? gpsFetcher,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final cacheDir = Directory.systemTemp.createTempSync('meetifyy_im_test_');
  addTearDown(() {
    if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
  });

  final userJson = <String, Object?>{
    'id': 'me-1',
    'username': 'aarav',
    'displayName': 'Aarav Sharma',
    'email': 'aarav@iitd.ac.in',
    'verificationStatus': verified ? 'VERIFIED' : 'UNVERIFIED',
    'collegeName': 'IIT Delhi',
    // AffiliationView (campus-affiliation.util.ts presentAffiliation).
    'campusAffiliation': {
      'collegeId': 'col-1',
      'collegeName': 'IIT Delhi',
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
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      realtimeProvider.overrideWithValue(realtime),
      gpsLocationFetcherProvider.overrideWithValue(
        gpsFetcher ??
            ({Duration timeout = const Duration(seconds: 8)}) async =>
                const GpsCoordinates(latitude: 28.5450, longitude: 77.1926),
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

  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MeetifyyApp(),
    ),
  );
  await tester.pumpAndSettle();
  router.go('/home');
  await tester.pumpAndSettle();
  return (container, router);
}

void main() {
  group('Instant Match domain rules', () {
    test('classifyMatchActivity, accept timers, starters, and formatters', () {
      expect(classifyMatchActivity('study'), MatchActivityCategory.indoor);
      expect(classifyMatchActivity('sports'), MatchActivityCategory.outdoor);
      expect(classifyMatchActivity('walk'), MatchActivityCategory.outdoor);
      expect(getAcceptTimerSecs('study', 'now'), 30);
      expect(getAcceptTimerSecs('sports', 'now'), 60);
      expect(getAcceptTimerSecs('study', 'today'), 90);

      final studyStarters = getConversationStarters('study');
      expect(studyStarters.length, 3);
      expect(studyStarters.first, contains('subject'));
      expect(getConversationStarters('other').length, 3);

      expect(formatMatchRemaining(const Duration(hours: 23, minutes: 14)), '23h 14m');
      expect(formatMatchRemaining(const Duration(minutes: 12)), '12m');
      expect(formatMatchRemaining(const Duration(minutes: 2, seconds: 5)), '2m 05s');
      expect(formatMatchRemaining(Duration.zero), '0m');
    });

    test('evaluateInstantMatchUnread deduplicates, ignores self, and marks read while viewing', () {
      const session = InstantMatchChatState(
        matchId: 'm-1',
        otherUserId: 'peer-1',
        activity: 'study',
        status: InstantMatchChatStatus.active,
        isActive: true,
        createdAtMs: 1700000000000,
        conversationId: 'conv-1',
      );
      final counted = <String>{};

      // Partner message when not viewing -> counts.
      final r1 = evaluateInstantMatchUnread(
        message: {'id': 'msg-1', 'conversationId': 'conv-1', 'senderId': 'peer-1'},
        envelopeConversationId: 'conv-1',
        session: session,
        currentUserId: 'me-1',
        countedMessageIds: counted,
        isViewing: false,
      );
      expect(r1.count, isTrue);
      expect(r1.markRead, isFalse);
      counted.add(r1.messageId!);

      // Same message again -> deduplicated.
      final rDup = evaluateInstantMatchUnread(
        message: {'id': 'msg-1', 'conversationId': 'conv-1', 'senderId': 'peer-1'},
        envelopeConversationId: 'conv-1',
        session: session,
        currentUserId: 'me-1',
        countedMessageIds: counted,
        isViewing: false,
      );
      expect(rDup.count, isFalse);

      // Self message -> ignored.
      final rSelf = evaluateInstantMatchUnread(
        message: {'id': 'msg-2', 'conversationId': 'conv-1', 'senderId': 'me-1'},
        envelopeConversationId: 'conv-1',
        session: session,
        currentUserId: 'me-1',
        countedMessageIds: counted,
        isViewing: false,
      );
      expect(rSelf.count, isFalse);

      // Partner message while actively viewing -> markRead instead of count.
      final rViewing = evaluateInstantMatchUnread(
        message: {'id': 'msg-3', 'conversationId': 'conv-1', 'senderId': 'peer-1'},
        envelopeConversationId: 'conv-1',
        session: session,
        currentUserId: 'me-1',
        countedMessageIds: counted,
        isViewing: true,
      );
      expect(rViewing.count, isFalse);
      expect(rViewing.markRead, isTrue);
    });

    test('resolveInstantMatchSheetPanel and matchTagLabel', () {
      const activeChat = InstantMatchChatState(
        matchId: 'm-1',
        otherUserId: 'p-1',
        activity: 'coffee',
        status: InstantMatchChatStatus.active,
        isActive: true,
        createdAtMs: 1700000000000,
      );
      const endedChat = InstantMatchChatState(
        matchId: 'm-1',
        otherUserId: 'p-1',
        activity: 'coffee',
        status: InstantMatchChatStatus.endedByUser,
        isActive: false,
        createdAtMs: 1700000000000,
      );
      expect(
        resolveInstantMatchSheetPanel(
          isIdleOrMatched: true,
          searching: false,
          chat: activeChat,
          recentMatch: null,
        ),
        InstantMatchSheetPanel.matched,
      );
      expect(
        resolveInstantMatchSheetPanel(
          isIdleOrMatched: true,
          searching: false,
          chat: endedChat,
          recentMatch: null,
        ),
        InstantMatchSheetPanel.ended,
      );
      expect(
        matchTagLabel(
          const MatchFoundPayload(
            matchId: 'm-1',
            candidate: MatchCandidate(
              id: 'p-1',
              username: 'meera',
              displayName: 'Meera',
            ),
            activity: 'coffee',
            timerSecs: 30,
            expiresAtMs: 1700000030000,
            partnerAccepted: true,
          ),
        ),
        "They're in",
      );
    });
  });

  group('Instant Match end-to-end flow', () {
    testWidgets('FAB -> Sheet wizard -> GPS -> Searching -> MatchPopup -> Celebration -> Chat -> Leave',
        (tester) async {
      final adapter = _MockMatchAdapter();
      final rt = _FakeMatchRealtime();
      addTearDown(rt.dispose);
      var gpsInvoked = false;

      final (container, _) = await _pumpMatchApp(
        tester,
        adapter: adapter,
        realtime: rt,
        gpsFetcher: ({Duration timeout = const Duration(seconds: 8)}) async {
          gpsInvoked = true;
          return const GpsCoordinates(latitude: 28.5450, longitude: 77.1926);
        },
      );

      // FAB is visible on /home for verified user.
      expect(find.byType(InstantMatchFab), findsOneWidget);
      await tester.tap(find.byType(InstantMatchFab));
      await tester.pumpAndSettle();

      // Step 0: Roster summary displays SearchingNowEntry ("Meera is searching right now").
      expect(find.text('Meera is searching right now'), findsOneWidget);
      await tester.tap(find.text('Find my match'));
      await tester.pumpAndSettle();

      // Step 1: Activity grid -> select Study (which has a detail step).
      expect(find.text('Study'), findsOneWidget);
      await tester.tap(find.text('Study'));
      await tester.pumpAndSettle();

      // Step 2: Time preference -> Right now.
      expect(find.text('Right now'), findsOneWidget);
      await tester.tap(find.text('Right now'));
      await tester.pumpAndSettle();

      // Step 3: Details ("Which subject?") -> Skip.
      expect(find.text('Which subject?'), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      // Step 4: Location -> toggle GPS, then Find my match.
      await tester.tap(find.text('Use my location'));
      await tester.pumpAndSettle();
      expect(gpsInvoked, isTrue);

      await tester.tap(find.text('Find my match'));
      await tester.pumpAndSettle();
      expect(rt.ackedCalls.any((c) => c.$1 == 'queue:join'), isTrue);

      // Server emits match:found -> non-dismissible MatchPopup appears.
      // (MatchPopup runs a 500ms countdown timer, so use explicit pumps here.)
      rt.push('match:found', {
        'matchId': 'match-42',
        'activity': 'study',
        'timePreference': 'now',
        'timeoutSeconds': 30,
        'candidate': {
          'id': 'peer-1',
          'username': 'meera',
          'displayName': 'Meera Nair',
          'collegeName': 'IIT Delhi',
        },
      });
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Match found'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);

      // Partner accepts -> badge flips to "They're in".
      rt.push('match:partner_accepted', {'matchId': 'match-42'});
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text("They're in"), findsOneWidget);

      // User accepts -> sends match:respond.
      await tester.tap(find.text('Accept'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(rt.ackedCalls.any((c) => c.$1 == 'match:respond'), isTrue);

      // Server emits match:accepted -> 1.6s celebration -> opens InstantMatchChatOverlay.
      final expiresAt =
          DateTime.now().add(const Duration(hours: 24)).millisecondsSinceEpoch;
      rt.currentChatState = {
        'matchId': 'match-42',
        'otherUserId': 'peer-1',
        'otherUser': {
          'id': 'peer-1',
          'username': 'meera',
          'displayName': 'Meera Nair',
        },
        'activity': 'study',
        'status': 'ACTIVE',
        'isActive': true,
        'expiresAt': expiresAt,
        'conversationId': 'conv-im-1',
      };
      rt.push('match:accepted', {
        'matchId': 'match-42',
        'activity': 'study',
        'chatId': 'pub-im-1',
        'internalId': 'conv-im-1',
        'expiresAt': expiresAt,
        'candidate': {
          'id': 'peer-1',
          'username': 'meera',
          'displayName': 'Meera Nair',
        },
      });
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text("It's a match"), findsOneWidget);

      // Advance past 1.6s celebration timer -> chat overlay opens with study starters.
      await tester.pump(const Duration(milliseconds: 1700));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('What subject are you tackling today?'), findsOneWidget);

      // Tap starter chip -> sends direct message.
      await tester.tap(find.text('What subject are you tackling today?'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(adapter.sentMessages, contains('What subject are you tackling today?'));

      // Server ends chat -> ended card shown, tapping "Find someone new" leaves cleanly.
      rt.push('instant_match:chat_ended', {
        'matchId': 'match-42',
        'otherUserId': 'peer-1',
        'activity': 'study',
        'status': 'ENDED_BY_USER',
        'isActive': false,
        'endReason': 'they_left',
      });
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Find someone new'), findsOneWidget);

      await tester.tap(find.text('Find someone new'));
      await tester.pumpAndSettle();
      final imAfter = container.read(instantMatchProvider);
      expect(imAfter.chatOverlayOpen, isFalse);
      expect(imAfter.chat, isNull);
      expect(imAfter.status, InstantMatchStatus.idle);
    });

    testWidgets('the server decides what follows a match: decline, requeue, resume, waiting, stats', (tester) async {
      final adapter = _MockMatchAdapter();
      final rt = _FakeMatchRealtime();
      addTearDown(rt.dispose);
      final (c, _) = await _pumpMatchApp(tester, adapter: adapter, realtime: rt);
      InstantMatchState read() => c.read(instantMatchProvider);
      Map<String, Object?> found(String id, {bool awaitingOther = false}) => {
            'matchId': id,
            'activity': 'study',
            'timePreference': 'now',
            'timeoutSeconds': 30,
            'awaitingOther': awaitingOther,
            'candidate': {'id': 'peer-1', 'username': 'meera', 'displayName': 'Meera Nair'},
          };

      rt.push('queue:stats', {'count': 7, 'sameActivity': 3, 'avgWaitSecs': 45});
      await tester.pump();
      expect(read().stats?.count, 7);
      expect(read().stats?.sameActivity, 3);

      rt.push('match:found', found('m-1'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.matchFound);

      // Declined and put back in the queue: searching again, no match held.
      rt.push('match:declined', {'matchId': 'm-1', 'requeued': true});
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.searching);
      expect(read().activeMatch, isNull);

      // A match the other person still has to answer is a wait.
      rt.push('match:found', found('m-2', awaitingOther: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.waiting);
      // A wait for some other match is ignored.
      rt.push('match:found', found('m-3'));
      await tester.pump(const Duration(milliseconds: 50));
      rt.push('match:waiting', {'matchId': 'm-other'});
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.matchFound);
      rt.push('match:waiting', {'matchId': 'm-3'});
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.waiting);

      rt.push('search:resumed', const {});
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.searching);
      expect(read().activeMatch, isNull);

      // Declined and not requeued: back to the start, sheet closed, reason shown.
      rt.push('match:found', found('m-4'));
      await tester.pump(const Duration(milliseconds: 50));
      rt.push('match:declined', {'matchId': 'm-4', 'requeued': false, 'reason': 'Meera passed this time.'});
      await tester.pump(const Duration(milliseconds: 50));
      expect(read().status, InstantMatchStatus.idle);
      expect(read().sheetOpen, isFalse);
      expect(read().selectedActivity, isNull);
      expect(find.text('Meera passed this time.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('InstantMatchSheet unwinds steps via Back and closes via vertical drag-to-dismiss',
        (tester) async {
      final adapter = _MockMatchAdapter();
      final rt = _FakeMatchRealtime();
      addTearDown(rt.dispose);

      final (container, _) = await _pumpMatchApp(
        tester,
        adapter: adapter,
        realtime: rt,
      );

      await tester.tap(find.byType(InstantMatchFab));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find my match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gaming')); // no details step -> skips straight to Time
      await tester.pumpAndSettle();
      expect(find.text('Right now'), findsOneWidget);

      // Back from Time returns to Activity, then People.
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Gaming'), findsOneWidget);

      // Drag down on the sheet header closes it.
      await tester.drag(find.bySemanticsLabel('Back'), const Offset(0, 260));
      await tester.pumpAndSettle();
      expect(container.read(instantMatchProvider).sheetOpen, isFalse);
    });
  });
}
