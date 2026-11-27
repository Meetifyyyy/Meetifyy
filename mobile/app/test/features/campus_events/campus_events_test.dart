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
import 'package:meetifyy/core/media/image_upload.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/app_directories.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/campus_events/campus_events.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Finder _pressable(String label) =>
    find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label);

// Valid 1x1 transparent GIF bytes (avoids ui.Image raster stall in headless widget tests).
final Uint8List _tinyGif = Uint8List.fromList(const <int>[
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00,
  0x01, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00,
  0xFF, 0xFF, 0xFF, 0x21, 0xF9, 0x04, 0x01, 0x00,
  0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00, 0x00,
  0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02, 0x44,
  0x01, 0x00, 0x3B,
]);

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
  @override
  Future<String?> readString(String key) async => null;
  @override
  Future<void> writeString(String key, String value) async {}
  @override
  Future<void> remove(String key) async {}
}

class _MockEventsAdapter implements HttpClientAdapter {
  _MockEventsAdapter({
    this.affiliationActive = true,
    List<Map<String, Object?>>? ongoing,
    List<Map<String, Object?>>? upcoming,
    List<Map<String, Object?>>? past,
  })  : ongoing = ongoing ?? <Map<String, Object?>>[],
        upcoming = upcoming ?? <Map<String, Object?>>[],
        past = past ?? <Map<String, Object?>>[];

  final bool affiliationActive;
  final List<Map<String, Object?>> ongoing;
  final List<Map<String, Object?>> upcoming;
  final List<Map<String, Object?>> past;

  Map<String, Object?>? lastCreateBody;
  String? deletedEventId;
  final List<String> discardedKeys = <String>[];
  final Set<String> force404Ids = <String>{};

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

    if (method == 'GET' && path == '/api/campus/affiliation') {
      return _json(200, {
        'affiliation': affiliationActive
            ? {
                'active': true,
                'collegeId': 'col-1',
                'collegeName': 'IIT Delhi',
              }
            : {'active': false},
      });
    }
    if (method == 'GET' && path == '/api/academics/colleges') {
      return _json(200, {'colleges': const <Object?>[]});
    }
    if (method == 'POST' && path == '/api/media/presigned-url') {
      return _json(200, {
        'uploadUrl': '/api/media/direct-upload?key=events/poster-1.png',
        'publicUrl': 'https://cdn.example.test/events/poster-1.png',
        'key': 'events/poster-1.png',
      });
    }
    if (method == 'PUT' && path.startsWith('/api/media/direct-upload')) {
      return _json(200, {});
    }
    if (method == 'POST' && path == '/api/media/upload') {
      return _json(200, {
        'publicUrl': 'https://cdn.example.test/events/poster-1.png',
        'key': 'events/poster-1.png',
      });
    }
    if (method == 'POST' && path == '/api/media/discard') {
      final body = options.data is Map ? options.data! as Map : const <Object?, Object?>{};
      final key = body['key']?.toString();
      if (key != null) discardedKeys.add(key);
      return _json(200, {'ok': true});
    }
    if (method == 'GET' && path == '/api/campus-events') {
      final scope = qp['scope']?.toString() ?? 'upcoming';
      final list = switch (scope) {
        'ongoing' => ongoing,
        'past' => past,
        _ => upcoming,
      };
      return _json(200, {'events': list, 'nextCursor': null});
    }
    if (method == 'GET' && path.startsWith('/api/campus-events/')) {
      final id = Uri.decodeComponent(path.substring('/api/campus-events/'.length));
      if (force404Ids.contains(id)) {
        return _json(404, {'message': 'Event not found'});
      }
      for (final list in [ongoing, upcoming, past]) {
        for (final ev in list) {
          if (ev['id'] == id) return _json(200, ev);
        }
      }
      return _json(404, {'message': 'Event not found'});
    }
    if (method == 'POST' && path == '/api/campus-events') {
      final body = Map<String, Object?>.from(options.data! as Map);
      lastCreateBody = body;
      final created = <String, Object?>{
        'id': 'ev-created',
        'title': body['title'],
        'description': body['description'],
        'hostedBy': body['hostedBy'],
        'venue': body['venue'],
        'posterUrl': body['posterUrl'],
        'registrationUrl': body['registrationUrl'],
        'startTime': body['startTime'],
        'endTime': body['endTime'],
        'status': 'PUBLISHED',
      };
      upcoming.insert(0, created);
      return _json(201, created);
    }
    if (method == 'DELETE' && path.startsWith('/api/campus-events/')) {
      final id = Uri.decodeComponent(path.substring('/api/campus-events/'.length));
      deletedEventId = id;
      ongoing.removeWhere((e) => e['id'] == id);
      upcoming.removeWhere((e) => e['id'] == id);
      past.removeWhere((e) => e['id'] == id);
      return _json(200, {'ok': true});
    }
    if (method == 'GET' && path == '/api/notifications/unread-count') {
      return _json(200, {'count': 0});
    }
    return _json(200, {});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _eventMap({
  required String id,
  required String title,
  required DateTime startTime,
  required DateTime endTime,
  String? registrationUrl,
  String hostedBy = 'ACM Chapter',
  String venue = 'Auditorium',
}) =>
    {
      'id': id,
      'title': title,
      'hostedBy': hostedBy,
      'venue': venue,
      'description': 'Annual meetup.',
      'registrationUrl': registrationUrl,
      'startTime': startTime.toUtc().toIso8601String(),
      'endTime': endTime.toUtc().toIso8601String(),
      'status': 'PUBLISHED',
    };

Future<({ProviderContainer container, GoRouter router, _MockEventsAdapter adapter})>
    _pumpEventsApp(
  WidgetTester tester, {
  required _MockEventsAdapter adapter,
  bool isCampusRep = false,
  bool affiliationActive = true,
  PickedImage? pickedImage,
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _MemorySessionStore();
  final cacheDir = Directory.systemTemp.createTempSync('meetifyy_events_test_');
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
            'verificationStatus': 'VERIFIED',
            'isCampusRep': isCampusRep,
            if (affiliationActive) ...{
              'campusAffiliation': const {
                'active': true,
                'collegeId': 'col-1',
                'collegeName': 'IIT Delhi',
              },
              'collegeId': 'col-1',
              'collegeName': 'IIT Delhi',
            },
          }),
        ),
      ),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      appCacheDirectoryProvider.overrideWithValue(() async => cacheDir),
      onlineProvider.overrideWith(_OnlineNotifier.new),
      realtimeProvider.overrideWithValue(null),
      if (pickedImage != null)
        imagePickerProvider.overrideWithValue((_) async => pickedImage),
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
  return (container: container, router: router, adapter: adapter);
}

void main() {
  group('CampusEmptyState', () {
    testWidgets('is a quiet centred message in a rounded card (redesign 2026-11-27)', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.dark,
            child: const Align(
              alignment: Alignment.topCenter,
              child: CampusEmptyState(text: 'No events yet.', emoji: '🎟️'),
            ),
          ),
        ),
      );
      final text = tester.widget<Text>(find.text('No events yet.'));
      expect(text.textAlign, TextAlign.center);
      expect(find.text('🎟️'), findsNothing, reason: 'the redesign shows no emoji');
    });
  });

  group('event_date_time helpers', () {
    test('formats cards ("05 SEP"), detail dates/times, shifts duration, validates URLs',
        () {
      final start = DateTime(2026, 9, 5, 16, 0);
      final sameDayEnd = DateTime(2026, 9, 5, 18, 30);
      final multiDayEnd = DateTime(2026, 9, 7, 18, 0);

      expect(formatEventCardDate(start), '05 SEP');
      expect(formatEventDetailDate(start, sameDayEnd), 'Saturday, 5 Sep 2026');
      expect(formatEventDetailDate(start, multiDayEnd), '5 Sep – 7 Sep 2026');
      expect(
        formatEventDetailTime(start, sameDayEnd),
        '4:00 PM – 6:30 PM',
      );

      expect(
        shiftEndKeepingDuration(
          prevStartTime: '14:00',
          nextStartTime: '15:00',
          currentEndTime: '16:00',
          sameDay: true,
        ),
        '17:00',
      );
      expect(
        shiftEndKeepingDuration(
          prevStartTime: '',
          nextStartTime: '10:00',
          currentEndTime: '',
          sameDay: true,
        ),
        '11:00',
      );

      final warn = buildWhenSummary(
        multiDay: false,
        startDate: '2026-09-05',
        startTime: '18:00',
        endDate: '2026-09-05',
        endTime: '17:00',
      );
      expect(warn?.tone, WhenSummaryTone.warning);

      final ok = buildWhenSummary(
        multiDay: false,
        startDate: '2026-09-05',
        startTime: '16:00',
        endDate: '2026-09-05',
        endTime: '17:30',
      );
      expect(ok?.tone, WhenSummaryTone.ok);
      expect(ok?.text, 'Sep 5, 2026 · 4:00 PM to 5:30 PM · 1h 30m');

      expect(isSafeRegistrationUrl('https://forms.gle/abc'), isTrue);
      expect(isSafeRegistrationUrl('http://campus.edu/rsvp'), isTrue);
      expect(isSafeRegistrationUrl('javascript:alert(1)'), isFalse);
      expect(isSafeRegistrationUrl(''), isFalse);
    });
  });

  testWidgets('a tap on the bottom nav never reaches an event card scrolled under it', (tester) async {
    final now = DateTime.now();
    final adapter = _MockEventsAdapter(
      upcoming: [
        _eventMap(
          id: 'ev-up',
          title: 'Hackathon Kickoff',
          startTime: now.add(const Duration(days: 2)),
          endTime: now.add(const Duration(days: 2, hours: 3)),
        ),
      ],
    );
    final h = await _pumpEventsApp(tester, adapter: adapter);
    // A shorter screen, so the "Up next" card starts under the nav as it
    // does on the phone.
    usePhone(tester, height: 780, top: 30, bottom: 48);
    h.router.go('/campus');
    await tester.pumpAndSettle();

    final card = find.text('Hackathon Kickoff');
    expect(card, findsOneWidget);
    final home = find.bySemanticsLabel('Home');
    expect(home, findsWidgets);
    final navTop = tester.getRect(home.first).top;

    expect(tester.getRect(find.byType(CampusEventCard)).bottom, greaterThan(navTop));

    // As on the phone: animations on, and an event opened and closed first.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
    // Tap the part of the card still above the nav.
    final visible = tester.getRect(find.byType(CampusEventCard));
    await tester.tapAt(Offset(visible.center.dx, (visible.top + navTop) / 2));
    await tester.pumpAndSettle();
    expect(find.byType(CampusEventDetailScreen), findsOneWidget);
    h.router.pop();
    await tester.pumpAndSettle();
    final cardRect = tester.getRect(find.byType(CampusEventCard));
    final homeRect = tester.getRect(home.first);
    expect(cardRect.overlaps(homeRect), isTrue, reason: 'the card must be under the Home icon');

    await tester.tapAt(homeRect.center);
    await tester.pumpAndSettle();
    expect(find.byType(CampusEventDetailScreen), findsNothing, reason: 'the nav tap opened the card under it');
  });

  testWidgets('CampusEventsScreen & DetailScreen: sections, rep delete, Register/Ended, 404 override',
      (tester) async {
    final now = DateTime.now();
    final adapter = _MockEventsAdapter(
      upcoming: [
        _eventMap(
          id: 'ev-up',
          title: 'Hackathon Kickoff',
          startTime: now.add(const Duration(days: 2)),
          endTime: now.add(const Duration(days: 2, hours: 3)),
          registrationUrl: 'https://forms.gle/hack',
        ),
      ],
      past: [
        _eventMap(
          id: 'ev-past',
          title: 'Orientation Night',
          startTime: now.subtract(const Duration(days: 5)),
          endTime: now.subtract(const Duration(days: 5, hours: -2)),
          registrationUrl: 'https://forms.gle/old',
        ),
      ],
    );

    final h = await _pumpEventsApp(
      tester,
      adapter: adapter,
      isCampusRep: true,
    );

    h.router.go('/campus/events');
    await tester.pumpAndSettle();

    expect(find.text('Events'), findsOneWidget);
    // One switch (Live · Upcoming · Past); it opens on Upcoming.
    expect(_pressable('Live'), findsOneWidget);
    expect(_pressable('Upcoming'), findsOneWidget);
    expect(_pressable('Past'), findsOneWidget);
    expect(find.text('Hackathon Kickoff'), findsOneWidget);
    expect(find.text('Orientation Night'), findsNothing);
    expect(_pressable('Create Event'), findsOneWidget);

    await tester.tap(_pressable('Live'));
    await tester.pumpAndSettle();
    expect(find.text('No events are live right now.'), findsOneWidget);

    await tester.tap(_pressable('Past'));
    await tester.pumpAndSettle();
    expect(find.text('Orientation Night'), findsOneWidget);
    expect(find.bySemanticsLabel('Delete event'), findsNothing, reason: 'past events are not managed');

    await tester.tap(_pressable('Upcoming'));
    await tester.pumpAndSettle();

    // Navigate to Upcoming Detail -> shows Register button.
    await tester.tap(find.text('Hackathon Kickoff'));
    await tester.pumpAndSettle();
    expect(find.text('Register'), findsOneWidget);

    // Navigate to Past Detail -> shows Ended pill.
    h.router.go('/campus/events/ev-past');
    await tester.pumpAndSettle();
    expect(find.text('Ended'), findsOneWidget);

    // Confirmed 404 on detail screen renders NotFoundState (even when id isn't missing or forced 404).
    adapter.force404Ids.add('ev-up');
    h.container.invalidate(campusEventDetailProvider('ev-up'));
    h.router.go('/campus/events/ev-up');
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsOneWidget);

    // Delete event from board (rep flow).
    h.router.go('/campus/events');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Delete event').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(adapter.deletedEventId, 'ev-up');
  });

  testWidgets('EventDetailScreen: gates unaffiliated users instead of 404 NotFoundState',
      (tester) async {
    final adapter = _MockEventsAdapter(affiliationActive: false);
    final h = await _pumpEventsApp(
      tester,
      adapter: adapter,
      affiliationActive: false,
    );

    h.router.go('/campus/events/ev-1');
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsNothing);
    expect(find.text('No colleges yet'), findsOneWidget);
  });

  testWidgets('EventFormSheet: uploads bare R2 poster key, validates required fields, discards on cancel',
      (tester) async {
    final now = DateTime.now();
    final picked = PickedImage(
      bytes: _tinyGif,
      filename: 'poster.gif',
      contentType: 'image/gif',
      width: 1,
      height: 1,
    );
    final adapter = _MockEventsAdapter(
      upcoming: [
        _eventMap(
          id: 'ev-1',
          title: 'Demo',
          startTime: now.add(const Duration(days: 1)),
          endTime: now.add(const Duration(days: 1, hours: 2)),
        ),
      ],
    );

    final h = await _pumpEventsApp(
      tester,
      adapter: adapter,
      isCampusRep: true,
      pickedImage: picked,
    );

    h.router.go('/campus/events');
    await tester.pumpAndSettle();

    // Open form and test upload + cancel -> discards uncommitted poster key.
    await tester.tap(_pressable('Create Event'));
    await tester.pumpAndSettle();
    await tester.tap(_pressable('Choose event poster'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();
    await tester.tap(_pressable('Close'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(adapter.discardedKeys, ['events/poster-1.png']);

    // Reopen form, fill all required fields + poster + date/times, and publish!
    await tester.tap(_pressable('Create Event'));
    await tester.pumpAndSettle();

    // Validation failure when submitted empty (shown inline & via toast).
    await tester.tap(find.text('Publish event'));
    await tester.pumpAndSettle();
    expect(find.text('Event title is required.'), findsAtLeastNWidgets(1));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    await tester.tap(_pressable('Choose event poster'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'Robotics Expo');
    await tester.enterText(fields.at(1), 'Robotics Club');

    // Scroll Venue & date/time card into view and fill them.
    await tester.scrollUntilVisible(
      find.text('Venue *'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(EditableText).at(find.byType(EditableText).evaluate().length - 2),
      'Main Ground',
    );

    await tester.scrollUntilVisible(
      find.text('Multi-day'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Multi-day'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select date').first);
    await tester.pumpAndSettle();
    await tester.tap(_pressable('Next month').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('15').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select time').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('12:30 AM'));
    await tester.pumpAndSettle();

    // Wait for EventFormSheet start-time auto-shift or pick explicit End time if shown.
    if (find.text('Select time').evaluate().isNotEmpty) {
      await tester.tap(find.text('Select time').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2:00 AM'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Publish event'));
    await tester.pumpAndSettle();

    expect(adapter.lastCreateBody, isNotNull);
    expect(adapter.lastCreateBody!['title'], 'Robotics Expo');
    expect(adapter.lastCreateBody!['hostedBy'], 'Robotics Club');
    expect(adapter.lastCreateBody!['venue'], 'Main Ground');
    expect(adapter.lastCreateBody!['posterUrl'], 'events/poster-1.png');
    expect(adapter.lastCreateBody!['publish'], isTrue);
    expect(adapter.lastCreateBody!['idempotencyKey'], isNotEmpty);
  });
}
