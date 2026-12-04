import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/shared/social/follow_button.dart';
import 'package:meetifyy/app/navigation/intent_router_host.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/feedback/toasts.dart';
import 'package:meetifyy/core/navigation/deep_link_platform.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/push/push_controller.dart';
import 'package:meetifyy/core/push/push_platform.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/notifications/notifications.dart';
import 'package:meetifyy/features/notifications/widgets/notification_tile.dart';
import 'package:meetifyy/shared/banner/banner_controller.dart';
import 'package:meetifyy/shared/banner/notification_banner.dart';
import 'package:meetifyy/shared/widgets/activity_cover.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy/features/instant_match/instant_match.dart';

import '../../support/fake_realtime.dart';

class _AlwaysOnline extends OnlineStatus {
  @override
  bool build() => true;
}

class _MemoryLocalFlags implements LocalFlagsStore {
  final Map<String, String> data = <String, String>{};

  @override
  Future<String?> readString(String key) async => data[key];

  @override
  Future<void> writeString(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }
}

class _FakePushPlatform implements PushPlatform {
  _FakePushPlatform({
    this.configured = true,
  });

  bool configured;
  PushPermissionStatus permission = PushPermissionStatus.prompt;
  String? token = 'fcm-test-device-token-123456';
  int requestCount = 0;
  int deleteTokenCount = 0;
  int clearDeliveredCount = 0;

  final StreamController<Map<String, Object?>> _taps =
      StreamController<Map<String, Object?>>.broadcast();
  final StreamController<String> _tokens = StreamController<String>.broadcast();

  @override
  Future<bool> isConfigured() async => configured;

  @override
  Future<PushPermissionStatus> getPermissionStatus() async => permission;

  @override
  Future<PushPermissionStatus> requestPermission() async {
    requestCount++;
    permission = PushPermissionStatus.granted;
    return permission;
  }

  @override
  Future<void> ensureChannels() async {}

  @override
  Future<String?> getToken() async => token;

  @override
  Future<void> deleteToken() async {
    deleteTokenCount++;
  }

  @override
  Future<void> clearDelivered() async {
    clearDeliveredCount++;
  }

  @override
  Future<void> openSettings() async {}

  @override
  Future<Map<String, Object?>?> takeInitialTap() async => null;

  @override
  Stream<Map<String, Object?>> get notificationTaps => _taps.stream;

  @override
  Stream<String> get tokenRefreshes => _tokens.stream;

  @override
  void dispose() {
    unawaited(_taps.close());
    unawaited(_tokens.close());
  }
}

class _FakeDeepLinkPlatform implements DeepLinkPlatform {
  final StreamController<String> _links = StreamController<String>.broadcast();

  @override
  Future<String?> takeInitialLink() async => null;

  @override
  Stream<String> get links => _links.stream;

  @override
  void dispose() {
    unawaited(_links.close());
  }
}

class _FakeSessionStore implements SessionStore {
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

class _P7MockAdapter implements HttpClientAdapter {
  final List<String> calls = <String>[];
  bool markAllReadCalled = false;
  bool acceptInviteCalled = false;
  bool pushDeviceRegistered = false;
  bool failPushConfig = false;
  Completer<void>? initialNotificationsGate;
  Completer<void>? loadMoreNotificationsGate;
  bool multiBucketWithCursor = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add('${options.method} ${options.uri.path}');

    ResponseBody jsonOk(Object body) => ResponseBody.fromString(
          jsonEncode(body),
          200,
          headers: const {
            Headers.contentTypeHeader: ['application/json'],
          },
        );

    if (options.uri.path == '/api/notifications/unread-count') {
      return jsonOk({'count': 2});
    }
    if (options.uri.path == '/api/notifications/read-all') {
      markAllReadCalled = true;
      return jsonOk({'success': true});
    }
    if (options.uri.path == '/api/notifications') {
      final type = options.uri.queryParameters['type'];
      final cursor = options.uri.queryParameters['cursor'];
      if (type == 'ACTIVITY_INVITE') {
        return jsonOk({
          'data': [
            {
              'id': 'n-inv-1',
              'type': 'ACTIVITY_INVITE',
              'entityType': 'ACTIVITY',
              'entityId': 'act-9',
              'title': 'Sunset Walk',
              'metadata': {
                'invitationId': 'inv-9',
                'activityId': 'act-9',
                'activityTitle': 'Sunset Walk',
                'startDate': '2026-12-10T17:30:00.000Z',
              },
              'readAt': null,
              'createdAt': '2026-11-24T04:00:00.000Z',
              'actor': {
                'id': 'u2',
                'username': 'priya',
                'displayName': 'Priya Nair',
              },
            },
          ],
        });
      }
      if (cursor == 'cursor-2') {
        if (loadMoreNotificationsGate != null &&
            !loadMoreNotificationsGate!.isCompleted) {
          await loadMoreNotificationsGate!.future;
        }
        return jsonOk({
          'data': [
            {
              'id': 'n-page-2',
              'type': 'COMMENT',
              'entityType': 'POST',
              'entityId': 'p-9',
              'metadata': {'postId': 'p-9'},
              'readAt': '2026-11-01T04:00:00.000Z',
              'createdAt': DateTime.now()
                  .toUtc()
                  .subtract(const Duration(days: 14))
                  .toIso8601String(),
              'actor': {
                'id': 'u5',
                'username': 'zoya',
                'displayName': 'Zoya',
              },
            },
          ],
          'nextCursor': null,
        });
      }
      if (initialNotificationsGate != null &&
          !initialNotificationsGate!.isCompleted) {
        await initialNotificationsGate!.future;
      }
      if (multiBucketWithCursor) {
        final now = DateTime.now().toUtc();
        return jsonOk({
          'data': [
            {
              'id': 'n-today-1',
              'type': 'LIKE',
              'entityType': 'POST',
              'entityId': 'p-1',
              'metadata': {'postId': 'p-1'},
              'readAt': null,
              'createdAt': now
                  .subtract(const Duration(hours: 1))
                  .toIso8601String(),
              'actor': {
                'id': 'u2',
                'username': 'priya',
                'displayName': 'Priya Nair',
              },
            },
            {
              'id': 'n-earlier-1',
              'type': 'FOLLOW',
              'entityType': 'USER',
              'entityId': 'u4',
              'metadata': <String, Object?>{},
              'readAt': now
                  .subtract(const Duration(days: 9))
                  .toIso8601String(),
              'createdAt': now
                  .subtract(const Duration(days: 10))
                  .toIso8601String(),
              'actor': {
                'id': 'u4',
                'username': 'rohan',
                'displayName': 'Rohan',
                'isFollowing': false,
              },
            },
          ],
          'nextCursor': 'cursor-2',
        });
      }
      return jsonOk({
        'data': [
          {
            'id': 'n-like-1',
            'type': 'LIKE',
            'entityType': 'POST',
            'entityId': 'p-1',
            'metadata': {'postId': 'p-1'},
            'readAt': null,
            // Today, whenever the test runs (the screen groups by the real date).
            'createdAt': DateTime.now().toUtc().subtract(const Duration(seconds: 10)).toIso8601String(),
            'actor': {
              'id': 'u2',
              'username': 'priya',
              'displayName': 'Priya Nair',
            },
          },
          {
            'id': 'n-like-2',
            'type': 'LIKE',
            'entityType': 'POST',
            'entityId': 'p-1',
            'metadata': {'postId': 'p-1'},
            'readAt': null,
            // Today, whenever the test runs (the screen groups by the real date).
            'createdAt': DateTime.now().toUtc().subtract(const Duration(seconds: 20)).toIso8601String(),
            'actor': {
              'id': 'u3',
              'username': 'kabir',
              'displayName': 'Kabir',
            },
          },
          {
            'id': 'n-follow-1',
            'type': 'FOLLOW',
            'entityType': 'USER',
            'entityId': 'u4',
            'metadata': <String, Object?>{},
            'readAt': '2026-11-23T01:00:00.000Z',
            'createdAt': '2026-11-22T01:00:00.000Z',
            'actor': {
              'id': 'u4',
              'username': 'rohan',
              'displayName': 'Rohan',
              'isFollowing': false,
            },
          },
        ],
      });
    }
    if (options.uri.path == '/api/activities/invitations/me') {
      return jsonOk(const <Object?>[]);
    }
    if (options.uri.path == '/api/activities/invitations/inv-9/accept') {
      acceptInviteCalled = true;
      return jsonOk({'success': true, 'activityId': 'act-9'});
    }
    if (options.uri.path == '/api/follow-requests') {
      return jsonOk({
        'requests': [
          {
            'user': {
              'id': 'u-req',
              'username': 'meera',
              'displayName': 'Meera Rao',
            },
            'createdAt': '2026-11-24T03:00:00.000Z',
          },
        ],
        'total': 1,
        'nextCursor': null,
      });
    }
    if (options.uri.path == '/api/push/config') {
      if (failPushConfig) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: 'offline',
        );
      }
      return jsonOk({
        'enabled': true,
        'webPushPublicKey': null,
        'web': false,
        'android': true,
      });
    }
    if (options.uri.path == '/api/push/preferences') {
      return jsonOk({
        'enabled': options.method == 'PATCH',
        'categories': {
          'messages': true,
          'likes': true,
          'comments': true,
          'mentions': true,
          'follows': true,
          'activities': true,
          'communities': true,
        },
      });
    }
    if (options.uri.path == '/api/push/devices') {
      pushDeviceRegistered = true;
      return jsonOk({'registered': true});
    }
    return jsonOk(<String, Object?>{});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('Notifications domain logic', () {
    test('buckets by rolling date, excludes ACTIVITY_INVITE, and collapses per-bucket groups',
        () {
      final now = DateTime.utc(2026, 11, 24, 10, 0);
      final items = [
        AppNotification.fromJson({
          'id': 'n1',
          'type': 'LIKE',
          'entityId': 'p1',
          'metadata': {'postId': 'p1'},
          'createdAt': '2026-11-24T09:00:00.000Z',
          'actor': {'id': 'u2', 'username': 'a', 'displayName': 'Alice'},
        }),
        AppNotification.fromJson({
          'id': 'n2',
          'type': 'LIKE',
          'entityId': 'p1',
          'metadata': {'postId': 'p1'},
          'createdAt': '2026-11-24T08:00:00.000Z',
          'actor': {'id': 'u3', 'username': 'b', 'displayName': 'Bob'},
        }),
        AppNotification.fromJson({
          'id': 'n-inv',
          'type': 'ACTIVITY_INVITE',
          'entityId': 'act1',
          'createdAt': '2026-11-24T07:00:00.000Z',
        }),
        AppNotification.fromJson({
          'id': 'n3',
          'type': 'LIKE',
          'entityId': 'p1',
          'metadata': {'postId': 'p1'},
          'readAt': '2026-11-23T06:00:00.000Z',
          'createdAt': '2026-11-23T05:00:00.000Z',
          'actor': {'id': 'u4', 'username': 'c', 'displayName': 'Cara'},
        }),
      ];

      final sections = bucketAndGroupNotifications(items, now: now);
      expect(sections.length, 2);
      expect(sections[0].bucket, DateBucket.today);
      expect(sections[0].items.length, 1);
      expect(sections[0].items.first.groupCount, 2);
      expect(sections[0].items.first.groupIds, ['n1', 'n2']);
      expect(sections[1].bucket, DateBucket.yesterday);
      expect(sections[1].items.single.lead.id, 'n3');
      expect(othersLabel(2), 'and 1 other');
      expect(othersLabel(4), 'and 3 others');
    });

    test('resolves notification targets and short timestamps accurately', () {
      final comment = AppNotification.fromJson({
        'id': 'nc',
        'type': 'COMMENT',
        'entityId': 'p7',
        'metadata': {'postId': 'p7', 'commentId': 'c9'},
      });
      expect(notificationTargetPath(comment), '/post/p7#comment-c9');

      final mod = AppNotification.fromJson({
        'id': 'nm',
        'type': 'SYSTEM',
        'metadata': {'kind': 'content_removed', 'communityId': 'comm1'},
      });
      expect(notificationTargetPath(mod), '/communities/comm1');

      // Personal moderation removal (without communityId) must NOT route to /communities/<entityId>.
      final personalMod = AppNotification.fromJson({
        'id': 'nm2',
        'type': 'SYSTEM',
        'entityId': 'deleted-post-99',
        'metadata': {'kind': 'content_removed'},
      });
      expect(notificationTargetPath(personalMod), isNull);

      // COMMENT notification with entityType == COMMENT resolves commentId from entityId.
      final commentEntity = AppNotification.fromJson({
        'id': 'nc2',
        'type': 'COMMENT',
        'entityType': 'COMMENT',
        'entityId': 'c42',
        'metadata': {'postId': 'p7'},
      });
      expect(notificationTargetPath(commentEntity), '/post/p7#comment-c42');

      // ACTIVITY_INVITE routes directly to /crew/<activityId>.
      final inviteNotif = AppNotification.fromJson({
        'id': 'ni1',
        'type': 'ACTIVITY_INVITE',
        'entityId': 'act-5',
        'title': 'Activity Invitation',
        'metadata': {
          'invitationId': 'inv-5',
          'activityId': 'act-5',
          'title': 'Campus Astronomy',
          'coverImage': 'covers/astro.jpg',
          'hostName': 'Priya',
          'hostUsername': 'priya',
        },
      });
      expect(notificationTargetPath(inviteNotif), '/crew/act-5');
      final mappedInvite = inviteFromNotification(inviteNotif);
      expect(mappedInvite.title, 'Campus Astronomy');
      expect(mappedInvite.coverImage, 'covers/astro.jpg');
      expect(mappedInvite.hostUsername, 'priya');

      // 8-digit CSS hex #RRGGBBAA converts cleanly to Dart ARGB 0xAARRGGBB.
      expect(parseCssColor('#11223380'), const Color(0x80112233));

      expect(
        resolveInviteStatus(
          lifecycleStatus: 'PENDING',
          startDate: '2026-11-20T00:00:00.000Z',
          now: DateTime.utc(2026, 11, 24),
        ),
        InviteLifecycleStatus.expired,
      );
      expect(
        formatNotificationTime(
          '2026-11-24T09:50:00.000Z',
          now: DateTime.utc(2026, 11, 24, 10, 0),
        ),
        '10m',
      );
    });
  });

  group('NotificationsScreen, NotificationBanner, and PushController', () {
    testWidgets(
        'NotificationsScreen renders tabs, follow requests row, grouped rows, push opt-in, and invitation acceptance',
        (tester) async {
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final flags = _MemoryLocalFlags()
        ..data[pushFirstPromptDoneFlag] = '1';
      final push = _FakePushPlatform();
      final adapter = _P7MockAdapter();
      final store = _FakeSessionStore();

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
          realtimeProvider.overrideWithValue(null),
          localFlagsProvider.overrideWithValue(flags),
          pushPlatformProvider.overrideWithValue(push),
          deepLinkPlatformProvider.overrideWithValue(_FakeDeepLinkPlatform()),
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

      final router = GoRouter(
        initialLocation: '/notifications',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const SizedBox.shrink(),
          ),
          GoRoute(
            path: '/notifications',
            builder: (_, state) => NotificationsScreen(
              initialTab: state.uri.queryParameters['tab'] ?? 'all',
            ),
          ),
          GoRoute(
            path: '/activity/:id',
            builder: (_, state) => Text('Activity ${state.pathParameters['id']}'),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: WidgetsApp.router(
            color: MeetifyyThemeData.light.colors.bgWhite,
            routerConfig: router,
            localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
            builder: (context, child) => MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byType(NotificationsScreen), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(
        find.descendant(
          of: find.bySemanticsLabel('Go back'),
          matching: find.byType(GlassSurface),
        ),
        findsOneWidget,
      );
      expect(find.text('Follow requests'), findsOneWidget);
      expect(find.text('1 request'), findsOneWidget);
      expect(find.text('Know when it happens'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.textContaining('and 1 other liked your post', findRichText: true), findsOneWidget);
      expect(adapter.markAllReadCalled, isTrue);

      // Tap "Turn on" on the push opt-in card.
      await tester.tap(find.text('Turn on'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(push.requestCount, 1);
      expect(adapter.pushDeviceRegistered, isTrue);
      expect(find.text('Know when it happens'), findsNothing);

      // Switch to Invitations tab and accept the pending invite.
      await tester.tap(find.text('Invitations'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('Sunset Walk', findRichText: true), findsOneWidget);

      await tester.tap(find.text('Accept'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(adapter.acceptInviteCalled, isTrue);
      expect(
        container.read(notificationsControllerProvider).mergedInvitations.first.status,
        'ACCEPTED',
      );
    });

    testWidgets(
        'NotificationsScreen shows skeleton cards on initial load and load-more without dual section borders',
        (tester) async {
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final flags = _MemoryLocalFlags()
        ..data[pushFirstPromptDoneFlag] = '1';
      final initialGate = Completer<void>();
      final loadMoreGate = Completer<void>();
      final adapter = _P7MockAdapter()
        ..multiBucketWithCursor = true
        ..initialNotificationsGate = initialGate
        ..loadMoreNotificationsGate = loadMoreGate;
      final store = _FakeSessionStore();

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
          realtimeProvider.overrideWithValue(null),
          localFlagsProvider.overrideWithValue(flags),
          pushPlatformProvider.overrideWithValue(_FakePushPlatform()),
          deepLinkPlatformProvider.overrideWithValue(_FakeDeepLinkPlatform()),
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
          child: WidgetsApp(
            color: MeetifyyThemeData.light.colors.bgWhite,
            localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
            builder: (context, _) => MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: const NotificationsScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Initial load renders shimmer skeleton cards instead of a spinner.
      expect(find.bySemanticsLabel('Loading notifications'), findsOneWidget);
      expect(find.byType(Skeleton), findsWidgets);
      expect(find.byType(MeetifyySpinner), findsNothing);

      // Complete initial fetch with 2 date buckets + nextCursor.
      initialGate.complete();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.bySemanticsLabel('Loading notifications'), findsNothing);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Earlier'), findsOneWidget);
      expect(find.byType(DecoratedSliver), findsOneWidget);
      expect(find.text('Load more'), findsOneWidget);

      // Default NotificationTile must not draw per-row bottom borders (prevents dual section lines).
      final tiles = tester.widgetList<NotificationTile>(find.byType(NotificationTile));
      expect(tiles, hasLength(2));
      expect(tiles.every((t) => !t.showDivider), isTrue);

      // A row with a Follow button: the sentence keeps its lines and the date
      // gets its own line under it, instead of wrapping into a narrow column
      // with the date stranded at its end (owner, 2026-11-26).
      final followTile = find.ancestor(of: find.byType(FollowButton), matching: find.byType(NotificationTile));
      final sentence = find.descendant(
        of: followTile,
        matching: find.textContaining('Rohan', findRichText: true),
      );
      expect(sentence, findsOneWidget);
      expect(tester.widget<RichText>(sentence).text.toPlainText(), isNot(contains('•')));
      final date = find.descendant(
        of: followTile,
        matching: find.byWidgetPredicate((w) => w is Text && w.data != null && w.data!.isNotEmpty),
      ).evaluate().where((e) => find.descendant(of: find.byType(FollowButton), matching: find.byWidget(e.widget)).evaluate().isEmpty);
      expect(date, hasLength(1));
      expect(tester.getTopLeft(find.byWidget(date.single.widget)).dy, greaterThan(tester.getBottomLeft(sentence).dy - 1));
      expect(tester.getSize(find.byType(FollowButton)).width, greaterThan(60), reason: 'the button is not squashed');
      // `.item { padding: 0.55rem 1rem }`: one-line rows are 57.8 px apart in
      // the Capacitor app on the I2208 (2026-11-25); they were 62.2 here.
      expect(tester.getSize(find.byType(NotificationTile).first).height, closeTo(57.8, 1));

      // Tapping Load more hides the button and renders inline card skeleton rows instead of a spinner.
      await tester.tap(find.text('Load more'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(find.text('Load more'), findsNothing);
      expect(find.bySemanticsLabel('Loading more notifications'), findsOneWidget);
      expect(find.byType(Skeleton), findsWidgets);
      expect(find.byType(MeetifyySpinner), findsNothing);

      // Complete page 2 fetch.
      loadMoreGate.complete();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.bySemanticsLabel('Loading more notifications'), findsNothing);
      expect(find.textContaining('Zoya', findRichText: true), findsOneWidget);
    });

    testWidgets(
        'IntentRouterHost routes push taps and allowed App Links while ignoring foreign hosts',
        (tester) async {
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final flags = _MemoryLocalFlags()
        ..data[pushFirstPromptDoneFlag] = '1';
      final push = _FakePushPlatform();
      final deepLinks = _FakeDeepLinkPlatform();
      final adapter = _P7MockAdapter();
      final store = _FakeSessionStore();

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
          realtimeProvider.overrideWithValue(null),
          localFlagsProvider.overrideWithValue(flags),
          pushPlatformProvider.overrideWithValue(push),
          deepLinkPlatformProvider.overrideWithValue(deepLinks),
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

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('Home')),
          GoRoute(
            path: '/notifications',
            builder: (_, _) => const Text('Notifications'),
          ),
          GoRoute(
            path: '/post/:postId',
            builder: (_, s) => Text('Post ${s.pathParameters['postId']}'),
          ),
          GoRoute(
            path: '/messages/:conversationId',
            builder: (_, s) =>
                Text('Chat ${s.pathParameters['conversationId']}'),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: WidgetsApp.router(
            color: MeetifyyThemeData.light.colors.bgWhite,
            routerConfig: router,
            localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
            builder: (context, child) => MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: IntentRouterHost(
                router: router,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      push._taps.add({'v': 1, 't': 'post', 'id': 'p9'});
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/post/p9',
      );
      expect(find.text('Post p9'), findsOneWidget);

      deepLinks._links.add('https://evil.example/messages/c7');
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/post/p9',
      );

      deepLinks._links.add('https://meetifyy.example.test/messages/c7');
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/messages/c7',
      );
      expect(find.text('Chat c7'), findsOneWidget);

      // Advance past IntentRouterHost startup timers (1500/3000/4000ms) cleanly.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Instant Match alerts: the socket alert shows a banner, and its push opens the sheet',
        (tester) async {
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final push = _FakePushPlatform();
      final rt = FakeRealtime();
      addTearDown(rt.dispose);
      final store = _FakeSessionStore();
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
          realtimeProvider.overrideWithValue(rt),
          localFlagsProvider.overrideWithValue(
            _MemoryLocalFlags()..data[pushFirstPromptDoneFlag] = '1',
          ),
          pushPlatformProvider.overrideWithValue(push),
          deepLinkPlatformProvider.overrideWithValue(_FakeDeepLinkPlatform()),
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
                adapter: _P7MockAdapter(),
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        initialLocation: '/notifications',
        routes: [
          GoRoute(path: '/home', builder: (_, _) => const Text('Home')),
          GoRoute(
            path: '/notifications',
            builder: (_, _) => const Text('Notifications'),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: WidgetsApp.router(
            color: MeetifyyThemeData.light.colors.bgWhite,
            routerConfig: router,
            localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
            builder: (context, child) => MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: IntentRouterHost(
                router: router,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      rt.pushEvent('instant_match:alert', [
        {
          'kind': 'following',
          'text': 'Meera is looking for an Instant Match!',
          'activity': 'coffee',
          'searcher': {'username': 'meera', 'displayName': 'Meera', 'avatar': null},
          'searchStartedAt': 1,
        },
      ]);
      await tester.pump();
      final shown = [
        ...container.read(bannerControllerProvider).visible,
        ...container.read(bannerControllerProvider).queued,
      ];
      expect(shown.map((i) => i.body), ['Meera is looking for an Instant Match!']);

      // Already in Instant Match: no alert on top of it.
      container.read(instantMatchProvider.notifier).openSheet();
      rt.pushEvent('instant_match:alert', [
        {'kind': 'college', 'text': 'Someone from your college is looking for an Instant Match!', 'searchStartedAt': 2},
      ]);
      await tester.pump();
      final after = [
        ...container.read(bannerControllerProvider).visible,
        ...container.read(bannerControllerProvider).queued,
      ];
      expect(after, hasLength(1));
      container.read(instantMatchProvider.notifier).closeSheet();

      push._taps.add({'v': '1', 't': 'instantMatch'});
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
      expect(container.read(instantMatchProvider).sheetOpen, isTrue);

      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'NotificationBanner groups by groupKey, dismisses by path, and swipes cleanly',
        (tester) async {
      usePhone(tester, top: 30, bottom: 48);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      var tappedCount = 0;
      final container = ProviderContainer();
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
                child: const Stack(
                  children: [
                    Positioned.fill(child: ColoredBox(color: Color(0xFFFFFFFF))),
                    NotificationBanner(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final ctrl = container.read(bannerControllerProvider.notifier);
      ctrl.notify(
        BannerItem(
          id: 'message:m1',
          key: 'message:m1',
          groupKey: 'conversation:c1',
          title: 'Priya',
          body: 'Hey!',
          relevantPath: '/messages/c1',
          onOpen: () => tappedCount++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Priya'), findsOneWidget);
      expect(find.text('Hey!'), findsOneWidget);

      // Group update increments badge count in place and separates actor with a colon.
      ctrl.notify(
        BannerItem(
          id: 'message:m2',
          key: 'message:m2',
          groupKey: 'conversation:c1',
          title: 'Priya',
          actor: 'Priya',
          body: 'Where are you?',
          relevantPath: '/messages/c1',
          onOpen: () => tappedCount++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      expect(find.textContaining('Priya: ', findRichText: true), findsOneWidget);
      expect(find.textContaining('Where are you?', findRichText: true), findsOneWidget);

      // Pressing down & cancelling on a single-row banner pauses/resumes without firing onTap or throwing.
      final downGesture = await tester.startGesture(
        tester.getCenter(find.textContaining('Where are you?', findRichText: true)),
      );
      await tester.pump();
      expect(container.read(bannerControllerProvider).paused, isTrue);
      await downGesture.cancel();
      await tester.pump();
      expect(container.read(bannerControllerProvider).paused, isFalse);

      // Horizontal swipe flings it away.
      await tester.fling(
        find.textContaining('Where are you?', findRichText: true),
        const Offset(220, 0),
        900,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Where are you?', findRichText: true), findsNothing);

      // Path dismissal strips #fragment before comparing.
      ctrl.notify(
        BannerItem(
          id: 'notification:n1',
          key: 'notification:n1',
          title: 'Kabir',
          body: 'liked your post.',
          relevantPath: '/post/p55#comment-9',
          onOpen: () => tappedCount++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Kabir'), findsOneWidget);
      ctrl.dismissForPath('/post/p55');
      await tester.pumpAndSettle();
      expect(find.text('Kabir'), findsNothing);
      expect(tappedCount, 0);
    });

    testWidgets('The notification banner comes down from the top centre, growing, and leaves the same way', (tester) async {
      usePhone(tester, top: 30, bottom: 48);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MediaQuery(
            data: MediaQueryData.fromView(tester.view),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: MeetifyyTheme(data: MeetifyyThemeData.light, child: const Stack(children: [NotificationBanner()])),
            ),
          ),
        ),
      );
      BannerItem item(String id, String title) =>
          BannerItem(id: id, key: id, title: title, body: 'Hello', onOpen: () {});
      RRect shape() {
        final clip = find.byType(ClipRRect).evaluate().first;
        final box = clip.renderObject! as RenderBox;
        return (clip.widget as ClipRRect).clipper!.getClip(box.size).shift(box.localToGlobal(Offset.zero));
      }

      container.read(bannerControllerProvider.notifier).notify(item('a', 'Priya'));
      await tester.pump();
      expect(shape().bottom, lessThanOrEqualTo(0), reason: 'starts above the screen');

      var last = shape();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = shape();
        expect(now.center.dx, closeTo(tester.view.physicalSize.width / tester.view.devicePixelRatio / 2, 0.01));
        expect(now.top, greaterThanOrEqualTo(last.top));
        expect(now.width, greaterThanOrEqualTo(last.width));
        last = now;
      }
      await tester.pump(const Duration(milliseconds: 1200));
      expect(shape().top, closeTo(36, 0.5));
      expect(shape().height, 64);

      // A second one pushes the first down; swiping it off leaves the first.
      container.read(bannerControllerProvider.notifier).notify(item('b', 'Kabir'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(shape().height, 128);
      await tester.fling(find.text('Kabir'), const Offset(220, 0), 900);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Kabir'), findsNothing);
      expect(find.text('Priya'), findsOneWidget);

      // Its time runs out: it goes, and nothing is left behind.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Priya'), findsNothing);
      expect(container.read(bannerControllerProvider).phase, BannerPhase.hidden);
    });

    test('PushController degrades safely, skips markAllRead while backgrounded, and handles errors',
        () async {
      final push = _FakePushPlatform(configured: false);
      final flags = _MemoryLocalFlags();
      final adapter = _P7MockAdapter();
      final store = _FakeSessionStore();
      final container = ProviderContainer(
        overrides: [
          pushPlatformProvider.overrideWithValue(push),
          localFlagsProvider.overrideWithValue(flags),
          sessionStoreProvider.overrideWithValue(store),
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
          initialSessionProvider.overrideWithValue(
            SessionState.signedIn(
              CurrentUser.fromJson({
                'id': 'u-me',
                'username': 'aarav',
                'displayName': 'Aarav',
              }),
            ),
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

      // Background loadInitial without NotificationsScreen visible never calls markAllRead.
      await container.read(notificationsControllerProvider.notifier).loadInitial();
      expect(adapter.markAllReadCalled, isFalse);

      // Making screen visible triggers markAllRead cleanly.
      container.read(notificationsControllerProvider.notifier).setScreenVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(adapter.markAllReadCalled, isTrue);

      final st = await container
          .read(pushControllerProvider.notifier)
          .refreshStatus(loadPreferences: false);
      expect(st.available, isFalse);
      expect(st.unavailableReason, PushUnavailableReason.notConfigured);
      expect(st.permission, PushPermissionStatus.unsupported);

      // Transient config error must NOT set pushFirstPromptDoneFlag permanently.
      push.configured = true;
      adapter.failPushConfig = true;
      await container.read(pushControllerProvider.notifier).maybePromptFirstSignIn();
      expect(await flags.readString(pushFirstPromptDoneFlag), isNull);

      // Silent decline must NOT emit an error toast.
      adapter.failPushConfig = false;
      push.permission = PushPermissionStatus.denied;
      final ok = await container
          .read(pushControllerProvider.notifier)
          .enablePush(silent: true);
      expect(ok, isFalse);
      expect(container.read(toastsProvider).current, isNull);

      await container
          .read(pushControllerProvider.notifier)
          .forgetThisDevice();
      expect(push.deleteTokenCount, 1);
      expect(push.clearDeliveredCount, 1);
    });
  });
}
