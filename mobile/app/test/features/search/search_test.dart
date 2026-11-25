import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/search/search.dart';
import 'package:meetifyy/features/search/widgets/search_result_tiles.dart';
import 'package:meetifyy/shared/richtext/rich_text_view.dart';
import 'package:meetifyy/shared/widgets/calendar_badge.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _AlwaysOnline extends OnlineStatus {
  @override
  bool build() => true;
}

class _MemoryFlags implements LocalFlagsStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> readString(String key) async => _map[key];

  @override
  Future<void> writeString(String key, String value) async => _map[key] = value;

  @override
  Future<void> remove(String key) async => _map.remove(key);
}

class _StubSessionStore implements SessionStore {
  @override
  Future<SessionTokens?> read() async => SessionTokens(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        sessionId: 'sess-1',
        accessExpiresAt: DateTime.now().add(const Duration(hours: 1)),
      );

  @override
  Future<void> save(SessionTokens tokens) async {}

  @override
  Future<void> clear() async {}

  @override
  Future<Map<String, Object?>?> readProfile() async => null;

  @override
  Future<void> saveProfile(Map<String, Object?> user) async {}

  @override
  Future<void> clearProfile() async {}
}

class _SearchMockAdapter implements HttpClientAdapter {
  bool shouldFail = false;

  /// The server answers 500: a failure that is not the connection's.
  bool serverFail = false;
  List<String> recent = <String>['design club'];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    ResponseBody jsonOk(Object data) => ResponseBody.fromString(
          jsonEncode(data),
          200,
          headers: const {
            Headers.contentTypeHeader: ['application/json'],
          },
        );

    if (options.uri.path == '/api/posts/p1/like') {
      return jsonOk({'liked': true, 'likesCount': 1});
    }

    if (options.uri.path == '/api/search/recent') {
      if (options.method == 'POST') {
        recent = ['music fest', ...recent];
      } else if (options.method == 'DELETE') {
        final t = options.uri.queryParameters['term'] ?? '';
        recent = recent.where((e) => e != t).toList();
      }
      return jsonOk(recent);
    }
    if (options.uri.path == '/api/search/recent/clear') {
      recent = <String>[];
      return jsonOk(const <Object?>[]);
    }

    if (serverFail) {
      return ResponseBody.fromString(
        jsonEncode({'message': 'Server error'}),
        500,
        headers: const {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    if (shouldFail) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        message: 'Network down',
      );
    }

    final q = options.uri.queryParameters['q'] ?? '';
    final cursor = options.uri.queryParameters['cursor'];
    if (q == 'zzznotfound') {
      return jsonOk({
        'users': const <Object?>[],
        'communities': const <Object?>[],
        'posts': const <Object?>[],
        'activities': const <Object?>[],
      });
    }
    if (cursor == 'page2') {
      return jsonOk({
        'users': const <Object?>[],
        'communities': const <Object?>[],
        'posts': [
          {
            'id': 'p2',
            'text': 'Second page post',
            'createdAt': '2026-11-24T01:00:00.000Z',
            'author': {'id': 'u2', 'username': 'priya', 'displayName': 'Priya'},
          },
        ],
        'activities': const <Object?>[],
      });
    }

    return jsonOk({
      'users': [
        {
          'id': 'u-me',
          'username': 'aarav',
          'displayName': 'Aarav Sharma',
        },
        {
          'id': 'u2',
          'username': 'priya',
          'displayName': 'Priya Nair',
          'isFollowing': false,
        },
      ],
      'communities': [
        {
          'id': 'c1',
          'name': 'Robotics',
          'slug': 'robotics',
          'description': 'Build cool robots',
          'memberCount': 24,
        },
      ],
      'posts': [
        {
          'id': 'p1',
          'text': q.isEmpty ? 'Discovery campus post' : 'Match for $q',
          'createdAt': '2026-11-24T04:00:00.000Z',
          'author': {'id': 'u2', 'username': 'priya', 'displayName': 'Priya'},
        },
      ],
      'activities': [
        {
          'id': 'a1',
          'title': 'Midnight Chai Walk',
          'startDate': '2026-12-01T18:00:00.000Z',
          'slotsFilled': 4,
        },
      ],
      if (q.isEmpty) 'nextCursor': 'page2',
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets(
      'SearchResultsScreen shows discovery feed, filter chips, recent searches CRUD, error, and empty states',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final adapter = _SearchMockAdapter();
    final flags = _MemoryFlags();
    final store = _StubSessionStore();
    final container = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(
          SessionState.signedIn(
            CurrentUser.fromJson({
              'id': 'u-me',
              'username': 'aarav',
              'displayName': 'Aarav Sharma',
              'verificationStatus': 'VERIFIED',
            }),
          ),
        ),
        onlineProvider.overrideWith(_AlwaysOnline.new),
        localFlagsProvider.overrideWithValue(flags),
        sessionStoreProvider.overrideWithValue(store),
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
                userAgent: 'Meetifyy/2.0.0 (Android)',
              ),
              credentials: store,
              adapter: adapter,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData.fromView(tester.view),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: const SearchResultsScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Discovery feed: self filtered out, interleaved entity tiles rendered.
    expect(
      find.descendant(
        of: find.bySemanticsLabel('Go back'),
        matching: find.byType(GlassSurface),
      ),
      findsOneWidget,
    );
    expect(find.text('Suggested for you'), findsOneWidget);
    expect(find.text('Recent searches'), findsOneWidget);
    expect(find.text('design club'), findsOneWidget);
    expect(find.byType(SearchUserTile), findsOneWidget);
    expect(find.text('Priya Nair'), findsOneWidget);
    expect(find.text('Aarav Sharma'), findsNothing);
    expect(find.byType(SearchActivityTile), findsOneWidget);
    expect(find.byType(CalendarBadge), findsOneWidget);
    expect(find.byType(SearchCommunityTile), findsOneWidget);
    expect(find.text('24 members'), findsOneWidget);
    // As on the website, the count follows the Users icon.
    final membersRow = find.ancestor(of: find.text('24 members'), matching: find.byType(Row)).first;
    expect(
      tester
          .widgetList<MeetifyyIcon>(find.descendant(of: membersRow, matching: find.byType(MeetifyyIcon)))
          .map((i) => i.icon),
      [MeetifyyIcons.users],
    );
    expect(find.text('Discovery campus post'), findsOneWidget);

    // Embedded PostCard is hydrated in postCacheControllerProvider so Like updates UI live.
    final likeFinder = find.byWidgetPredicate(
      (w) => w is Pressable && w.semanticLabel == 'Like post',
    );
    await tester.scrollUntilVisible(
      likeFinder,
      150,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(likeFinder);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is Pressable && w.semanticLabel == 'Unlike post',
      ),
      findsOneWidget,
    );

    // SearchActivityTile bookmark toggle works without overflow.
    await tester.scrollUntilVisible(
      find.bySemanticsLabel('Save activity'),
      -150,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Save activity'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Remove bookmark'), findsOneWidget);

    // Load more pagination.
    await tester.scrollUntilVisible(
      find.text('Load more'),
      150,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Second page post'), findsOneWidget);

    // Type query -> quick filter chips replace recent searches after 200ms debounce.
    await tester.enterText(find.byType(EditableText), 'music fest');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Showing results for "music fest"'), findsOneWidget);
    expect(find.text('Recent searches'), findsNothing);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('People'), findsOneWidget);
    expect(find.text('Activities'), findsOneWidget);

    // Horizontally scroll quick chips to reveal Communities & Posts under Ahem test font widths.
    final chipsScrollable = find.descendant(
      of: find.byType(SingleChildScrollView).first,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Communities'),
      120,
      scrollable: chipsScrollable,
    );
    await tester.drag(chipsScrollable, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('Communities'), findsOneWidget);

    // Filter to Communities only (must NOT flash "No results found" during RTT).
    await tester.tap(find.text('Communities'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchCommunityTile), findsOneWidget);
    expect(find.byType(SearchUserTile), findsNothing);

    // No-results state -> Error state + Retry -> Recovery -> "Show all items".
    await tester.enterText(find.byType(EditableText), 'zzznotfound');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('No results found'), findsOneWidget);

    adapter.shouldFail = true;
    await tester.enterText(find.byType(EditableText), 'retry-me');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Network error'), findsOneWidget);
    adapter.shouldFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Match for retry-me'), findsOneWidget);

    // A server failure is not a connection problem, and does not say it is.
    // (From an empty result: a failure keeps results already on screen.)
    await tester.enterText(find.byType(EditableText), 'zzznotfound');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    adapter.serverFail = true;
    await tester.enterText(find.byType(EditableText), 'server-down');
    await tester.pump(const Duration(milliseconds: 250));
    // GETs are retried on a 5xx with backoff before the failure surfaces.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    await tester.pumpAndSettle();
    expect(find.text('Network error'), findsNothing);
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.text('Could not load search results. Please try again.'), findsOneWidget);
    adapter.serverFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Match for server-down'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'zzznotfound');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show all items'));
    await tester.pumpAndSettle();
    expect(find.text('Suggested for you'), findsOneWidget);
  });

  testWidgets(
      'RichTextView links valid hashtags only when linkHashtags is true and long recent chip never overflows',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final adapter = _SearchMockAdapter()..recent = ['a' * 95];
    final flags = _MemoryFlags();
    final store = _StubSessionStore();
    final container = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(
          SessionState.signedIn(
            CurrentUser.fromJson({
              'id': 'u-me',
              'username': 'aarav',
              'displayName': 'Aarav Sharma',
              'verificationStatus': 'VERIFIED',
            }),
          ),
        ),
        onlineProvider.overrideWith(_AlwaysOnline.new),
        localFlagsProvider.overrideWithValue(flags),
        sessionStoreProvider.overrideWithValue(store),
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
                userAgent: 'Meetifyy/2.0.0 (Android)',
              ),
              credentials: store,
              adapter: adapter,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData.fromView(tester.view),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: const Column(
                children: [
                  RichTextView(text: 'Chat #campus #123', linkHashtags: false),
                  RichTextView(text: 'Post #Campus #123', linkHashtags: true),
                  Expanded(child: SearchResultsScreen()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Chat #campus #123', findRichText: true), findsOneWidget);
    expect(find.textContaining('Post #Campus #123', findRichText: true), findsOneWidget);
    expect(find.text('a' * 95), findsOneWidget);
  });
}
