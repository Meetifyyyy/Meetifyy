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
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/app_directories.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/confessions/confessions.dart';
import 'package:meetifyy/shared/widgets/floating_glass_card.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fake_realtime.dart';

Finder _pressable(String label) =>
    find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label);

class _OnlineNotifier extends OnlineStatus {
  @override
  bool build() => true;
}

class _FakeRealtime extends FakeRealtime {
  void pushDomainReaction({
    required String confessionId,
    required Map<String, int> reactions,
    required int at,
  }) {
    pushEvent('domainEvent', [
      {
        'type': 'confession.reactions',
        'data': {
          'confessionId': confessionId,
          'reactions': reactions,
          'at': at,
        },
      },
    ]);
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

class _MockConfessionsAdapter implements HttpClientAdapter {
  _MockConfessionsAdapter({
    this.profileHandle,
    List<Map<String, Object?>>? confessions,
  }) : confessions = confessions ?? <Map<String, Object?>>[];

  String? profileHandle;
  final List<Map<String, Object?>> confessions;

  int reactionPutCalls = 0;
  int reactionDeleteCalls = 0;
  String? lastPutReactionType;
  bool failReactionWith500 = false;
  bool failReactionWith404 = false;
  String? lastCreatedContent;
  bool failList = false;
  int listCalls = 0;
  int profileCalls = 0;
  final List<Map<Object?, Object?>> syncBodies = <Map<Object?, Object?>>[];
  Map<String, Object?> syncAnswer = const {};

  ResponseBody _json(int status, Object? body) => ResponseBody.fromString(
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

    if (method == 'GET' && path == '/api/campus/affiliation') {
      return _json(200, {
        'affiliation': {
          'active': true,
          'collegeId': 'col-1',
          'collegeName': 'IIT Delhi',
          'collegeEmail': 'aarav@iitd.ac.in',
        },
      });
    }
    if (method == 'GET' && path == '/api/confessions/me') {
      profileCalls++;
      return _json(
        200,
        profileHandle == null ? {'profile': null} : {'profile': {'handle': profileHandle}},
      );
    }
    if (method == 'GET' && path == '/api/confessions/handle-availability') {
      final h = (qp['handle']?.toString() ?? '').toLowerCase();
      return _json(200, {
        'available': h != 'taken.user',
        if (h == 'taken.user') 'reason': 'taken',
      });
    }
    if (method == 'POST' && path == '/api/confessions/profile') {
      final body = options.data as Map;
      profileHandle = body['handle']?.toString();
      return _json(201, {'handle': profileHandle});
    }
    if (method == 'POST' && path == '/api/confessions/sync') {
      syncBodies.add(options.data as Map);
      return _json(200, syncAnswer);
    }
    if (method == 'GET' && path == '/api/confessions') {
      listCalls++;
      if (failList) return _json(403, {'message': 'nope'});
      return _json(200, {'confessions': confessions, 'nextCursor': null});
    }
    if (method == 'POST' && path == '/api/confessions') {
      final body = options.data as Map;
      final content = body['content']?.toString() ?? '';
      lastCreatedContent = content;
      final created = <String, Object?>{
        'id': 'cf-new',
        'handle': profileHandle ?? 'velvet.moth11',
        'content': content,
        'reactions': {'love': 0, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 0},
        'myReaction': null,
        'isMine': true,
        'createdAt': '2026-11-24T10:00:00.000Z',
      };
      confessions.insert(0, created);
      return _json(201, created);
    }
    if (method == 'GET' && path.startsWith('/api/confessions/')) {
      final id = Uri.decodeComponent(path.substring('/api/confessions/'.length));
      for (final c in confessions) {
        if (c['id'] == id) return _json(200, c);
      }
      return _json(404, {'message': 'Not found'});
    }
    if (method == 'PUT' && path.endsWith('/reaction')) {
      reactionPutCalls++;
      if (failReactionWith404) return _json(404, {'message': 'Gone'});
      if (failReactionWith500) return _json(500, {'message': 'Server error'});
      final type = (options.data as Map)['reaction']?.toString() ?? 'love';
      lastPutReactionType = type;
      return _json(200, {
        'reactions': {'love': type == 'love' ? 1 : 0, 'funny': type == 'funny' ? 1 : 0},
        'myReaction': type,
      });
    }
    if (method == 'DELETE' && path.endsWith('/reaction')) {
      reactionDeleteCalls++;
      return _json(200, {
        'reactions': {'love': 0, 'funny': 0},
        'myReaction': null,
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

Map<String, Object?> _confessionMap({
  required String id,
  required String handle,
  required String content,
  Map<String, int>? reactions,
  String? myReaction,
  bool isMine = false,
}) =>
    {
      'id': id,
      'handle': handle,
      'content': content,
      'reactions': reactions ?? const {'love': 0, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 0},
      'myReaction': myReaction,
      'isMine': isMine,
      'createdAt': '2026-11-24T09:00:00.000Z',
    };

Future<
    ({
      ProviderContainer container,
      GoRouter router,
      _MockConfessionsAdapter adapter,
      _MemoryFlagsStore flags,
      _FakeRealtime realtime,
    })> _pumpConfessionsApp(
  WidgetTester tester, {
  required _MockConfessionsAdapter adapter,
  _MemoryFlagsStore? flags,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final resolvedFlags = flags ?? _MemoryFlagsStore();
  final rt = _FakeRealtime();
  addTearDown(rt.dispose);
  final cacheDir = Directory.systemTemp.createTempSync('meetifyy_conf_test_');
  addTearDown(() {
    if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
  });

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(
        SessionState.signedIn(
          CurrentUser.fromJson({
            'id': 'u-me',
            'username': 'aarav',
            'displayName': 'Aarav Sharma',
            'email': 'aarav@gmail.com',
            'collegeEmail': 'sharma.aarav@iitd.ac.in',
            'verificationStatus': 'VERIFIED',
            'campusAffiliation': const {
              'active': true,
              'collegeId': 'col-1',
              'collegeName': 'IIT Delhi',
              'collegeEmail': 'sharma.aarav@iitd.ac.in',
            },
            'collegeId': 'col-1',
            'collegeName': 'IIT Delhi',
          }),
        ),
      ),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
      localFlagsProvider.overrideWithValue(resolvedFlags),
      appCacheDirectoryProvider.overrideWithValue(() async => cacheDir),
      onlineProvider.overrideWith(_OnlineNotifier.new),
      realtimeProvider.overrideWithValue(rt),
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
    adapter: adapter,
    flags: resolvedFlags,
    realtime: rt,
  );
}

void main() {
  group('confession_rules', () {
    test('handle validation, identifying warning, Unicode code points & FNV-1a palette',
        () {
      expect(validateConfessionHandle('ab').ok, isFalse);
      expect(validateConfessionHandle('9start').ok, isFalse);
      expect(validateConfessionHandle('a..b').ok, isFalse);
      expect(validateConfessionHandle('admin').reason, HandleValidationReason.reserved);
      expect(validateConfessionHandle('velvet.moth12').ok, isTrue);

      final user = CurrentUser.fromJson({
        'id': 'u1',
        'username': 'aarav',
        'displayName': 'Aarav Sharma',
        'collegeEmail': 'sharma.aarav@iitd.ac.in',
      });
      expect(looksIdentifyingHandle('aarav.reads', user: user), isTrue);
      expect(looksIdentifyingHandle('lunar.owl44', user: user), isFalse);

      // Single emoji counts as 1 Unicode code point (not 2 UTF-16 code units).
      expect(confessionRuneLength('😊👍🔥'), 3);
      expect(confessionTextSizeOf('hi'), ConfessionTextSize.xl);

      final a = handleMarkAppearance('Velvet.Moth');
      final b = handleMarkAppearance('velvet.moth');
      expect(a.letter, 'V');
      expect(a.colorHex, b.colorHex);
    });
  });

  testWidgets('Onboarding Deck -> HandleSetup -> boolean-only local persistence (never handle string)',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: null,
      confessions: [
        _confessionMap(
          id: 'cf-1',
          handle: 'quiet.fox',
          content: 'Library AC at 3am hits completely different during finals.',
        ),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);

    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();

    expect(find.byType(ConfessionsDeck), findsOneWidget);
    expect(find.text('Say it,'), findsOneWidget);

    await tester.tap(_pressable('Next'));
    await tester.pumpAndSettle();
    expect(find.text('One name.'), findsOneWidget);

    await tester.tap(_pressable('Previous slide'));
    await tester.pumpAndSettle();
    expect(find.text('Say it,'), findsOneWidget);

    await tester.tap(_pressable('Skip'));
    await tester.pumpAndSettle();

    expect(find.byType(HandleSetup), findsOneWidget);
    expect(h.flags.values[deckSeenFlagKey('u-me')], '1');

    // Traceable name triggers warning without blocking format.
    await tester.enterText(find.byType(EditableText).first, 'aarav.secret');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('looks like part of your name'),
      findsOneWidget,
    );

    const chosen = 'cobalt.owl77';
    await tester.enterText(find.byType(EditableText).first, chosen);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text("It's yours if you want it."), findsOneWidget);

    await tester.tap(_pressable('Slip in unseen'));
    await tester.pumpAndSettle();

    // Entered home feed; assert NO handle string was ever written to disk.
    expect(find.byType(ConfessionsDeck), findsNothing);
    expect(find.byType(HandleSetup), findsNothing);
    expect(h.flags.values[hasProfileFlagKey('u-me')], '1');
    for (final v in h.flags.values.values) {
      expect(v.contains(chosen), isFalse);
      expect(v.contains('aarav'), isFalse);
    }
    expect(find.text('@$chosen'), findsOneWidget);
  });

  testWidgets('Confessions feed: socket room, focused dedupe & domainEvent monotonic guard',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [
        _confessionMap(
          id: 'cf-1',
          handle: 'quiet.fox',
          content: 'Coffee at Nescafe hits different after morning labs.',
          reactions: const {'love': 2, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 0},
        ),
        _confessionMap(
          id: 'cf-2',
          handle: 'amber.fern',
          content: 'Anyone else heard the peacocks near Hostel 4 tonight?',
          reactions: const {'love': 0, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 0},
        ),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);

    // Focused confession route deduplicates cf-2 from main feed.
    h.router.go('/campus/confessions/cf-2');
    await tester.pumpAndSettle();

    expect(
      h.realtime.emitted.where((e) => e.$1 == 'confessions:join').length,
      1,
    );
    expect(find.textContaining('peacocks near Hostel 4'), findsOneWidget);
    expect(find.textContaining('Nescafe hits different'), findsOneWidget);
    // Ensure cf-2 card appears once, not duplicated.
    expect(find.text('@amber.fern'), findsOneWidget);

    // Out-of-order stale domainEvent (lower `at`) is ignored, newer `at` updates card.
    h.realtime.pushDomainReaction(
      confessionId: 'cf-1',
      reactions: const {'love': 5},
      at: 200,
    );
    await tester.pumpAndSettle();
    h.realtime.pushDomainReaction(
      confessionId: 'cf-1',
      reactions: const {'love': 99},
      at: 100,
    );
    await tester.pumpAndSettle();
    expect(_pressable('5 reactions. See all reactions'), findsOneWidget);
    expect(_pressable('99 reactions. See all reactions'), findsNothing);

    // Leaving Confessions emits confessions:leave.
    h.router.go('/campus');
    await tester.pumpAndSettle();
    expect(
      h.realtime.emitted.where((e) => e.$1 == 'confessions:leave').length,
      1,
    );
  });

  testWidgets('Confession cards and the composer trigger wear the post card surface (FloatingGlassCard, 24 px)',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [
        _confessionMap(
          id: 'cf-1',
          handle: 'quiet.fox',
          content: 'Coffee at Nescafe hits different after morning labs.',
          reactions: const {'love': 0, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 0},
        ),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();

    // What the post card is built with (post_card.dart: FloatingGlassCard(child: ...)).
    const post = FloatingGlassCard(child: SizedBox());
    for (final host in [find.byType(ConfessionCard), find.byType(ConfessionComposerTrigger)]) {
      expect(host, findsWidgets);
      final glass = find.descendant(of: host.first, matching: find.byType(FloatingGlassCard));
      expect(glass, findsOneWidget, reason: 'the shared card surface');
      final card = tester.widget<FloatingGlassCard>(glass);
      expect(card.radius, 24);
      expect(card.radius, post.radius);
      expect(card.showShadow, post.showShadow);
      expect(card.clipChild, post.clipChild);
      // No second, differently rounded surface of its own under it.
      final own = find.descendant(
        of: host.first,
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).borderRadius == BorderRadius.circular(16),
        ),
      );
      expect(own, findsNothing);
    }
  });

  testWidgets('Confessions reactions: 250 ms coalescing cancels cleanly & ReactionCountsSheet toggles',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [
        _confessionMap(
          id: 'cf-2',
          handle: 'amber.fern',
          content: 'Anyone else heard the peacocks near Hostel 4 tonight?',
          reactions: const {'love': 0, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 0},
        ),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();

    // Zero-reaction card (cf-2) -> React popover -> toggle then cancel back to null within 250 ms = 0 HTTP calls!
    await tester.tap(_pressable('React'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(_pressable('Love'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_pressable('1 reactions. See all reactions'), findsOneWidget);

    await tester.tap(_pressable('1 reactions. See all reactions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(_pressable('Love, 1. Remove your reaction'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 300));
    expect(adapter.reactionPutCalls, 0);
    expect(adapter.reactionDeleteCalls, 0);

    // Live reaction put after 250 ms debounce.
    await tester.tap(_pressable('React'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(_pressable('Funny'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(adapter.reactionPutCalls, 1);
    expect(adapter.lastPutReactionType, 'funny');
  });

  testWidgets('ConfessionComposer: <15 chars tooltip, draft retention across dismiss, 201 clears draft',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [
        _confessionMap(
          id: 'cf-1',
          handle: 'quiet.fox',
          content: 'Coffee at Nescafe hits different after morning labs.',
        ),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();

    await tester.tap(_pressable('Write a confession'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(EditableText).last, 'Too short');
    await tester.pump();
    await tester.tap(_pressable('Post'));
    await tester.pump();
    expect(find.text('Write at least 15 characters'), findsOneWidget);

    await tester.tap(_pressable('Close').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_pressable('Write a confession'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester.widget<EditableText>(find.byType(EditableText).last).controller.text,
      'Too short',
    );

    await tester.enterText(
      find.byType(EditableText).last,
      'Midnight chai near WindT is undefeated.',
    );
    await tester.pump();
    await tester.tap(_pressable('Post'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(adapter.lastCreatedContent, 'Midnight chai near WindT is undefeated.');
    expect(find.text('Midnight chai near WindT is undefeated.'), findsOneWidget);
  });

  testWidgets('Catching up: asks from the newest one in the server\'s cursor form, at most 100 ids, and shows what is new',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [
        for (var i = 0; i < 130; i++)
          _confessionMap(id: 'cf-$i', handle: 'quiet.fox', content: 'Confession number $i from the library.'),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();
    // Built as they scroll in, not all at once.
    expect(find.byType(ConfessionCard).evaluate().length, lessThan(15));

    adapter.syncAnswer = {
      'newer': [_confessionMap(id: 'cf-new', handle: 'amber.fern', content: 'Posted while you were away.')],
      'gone': ['cf-0'],
    };
    unawaited(h.container.read(confessionsProvider.notifier).syncFeed(force: true));
    await tester.pumpAndSettle();

    expect(adapter.syncBodies.single['after'], '2026-11-24T09:00:00.000Z|cf-0');
    expect((adapter.syncBodies.single['ids']! as List).length, 100);
    expect(find.text('Posted while you were away.'), findsOneWidget);
    expect(find.text('Confession number 0 from the library.'), findsNothing);
  });

  testWidgets('A live reaction rebuilds its own card only, and nothing for one that is not loaded',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [
        _confessionMap(id: 'cf-1', handle: 'quiet.fox', content: 'First one, from the library.'),
        _confessionMap(id: 'cf-2', handle: 'amber.fern', content: 'Second one, from the canteen.'),
      ],
    );
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();
    Widget card(String id) => tester.widgetList<ConfessionCard>(find.byType(ConfessionCard)).firstWhere((c) => c.confession.id == id);
    final first = card('cf-1');
    final second = card('cf-2');
    final before = h.container.read(confessionsProvider);

    h.realtime.pushDomainReaction(confessionId: 'elsewhere', reactions: const {'love': 3}, at: 10);
    await tester.pumpAndSettle();
    expect(identical(h.container.read(confessionsProvider), before), isTrue);

    h.realtime.pushDomainReaction(confessionId: 'cf-1', reactions: const {'love': 3}, at: 20);
    await tester.pumpAndSettle();
    expect(identical(card('cf-1'), first), isFalse);
    expect(identical(card('cf-2'), second), isTrue);
  });

  testWidgets('A failed first load says so and retries; off the page nothing is fetched or joined; the profile is asked for once',
      (tester) async {
    final adapter = _MockConfessionsAdapter(
      profileHandle: 'lunar.owl22',
      confessions: [_confessionMap(id: 'cf-1', handle: 'quiet.fox', content: 'First one, from the library.')],
    )..failList = true;
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load confessions."), findsOneWidget);
    expect(find.text('Nothing confessed yet'), findsNothing);

    adapter.failList = false;
    unawaited(h.container.read(confessionsProvider.notifier).refreshFeed());
    await tester.pumpAndSettle();
    expect(find.text('First one, from the library.'), findsOneWidget);

    h.router.go('/campus');
    await tester.pumpAndSettle();
    final joins = h.realtime.emitted.where((e) => e.$1 == 'confessions:join').length;
    final lists = adapter.listCalls;
    h.realtime
      ..drop()
      ..connect();
    await tester.pumpAndSettle();
    expect(h.realtime.emitted.where((e) => e.$1 == 'confessions:join').length, joins);
    expect(adapter.listCalls, lists);
    expect(adapter.syncBodies, isEmpty);

    h.router.go('/campus/confessions');
    await tester.pumpAndSettle();
    expect(adapter.profileCalls, 1);
  });

  testWidgets('Changing account drops the previous one\'s anonymous name, even from a late answer', (tester) async {
    final adapter = _MockConfessionsAdapter(profileHandle: 'lunar.owl22');
    final h = await _pumpConfessionsApp(tester, adapter: adapter);
    final ctrl = h.container.read(confessionsProvider.notifier);
    unawaited(ctrl.enterScreen());
    // The account changes while the answer is still on its way.
    h.container.invalidate(confessionsProvider);
    h.container.read(confessionsProvider);
    await tester.pumpAndSettle();
    expect(h.container.read(confessionsProvider).profile, isNull);
  });
}
