import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MeetifyyApi api;

  setUp(() {
    adapter = FakeAdapter((o) => jsonResponse(404, {}));
    api = MeetifyyApi(
      ApiClient(
        config: ApiConfig(
          baseUrl: Uri.parse('https://api.example.test'),
          userAgent: 'Meetifyy/2.0.0 (Android)',
        ),
        credentials:
            MemoryCredentials(tokens('a1', life: const Duration(hours: 1))),
        adapter: adapter,
        clock: () => epoch,
      ),
      clock: () => epoch,
    );
  });

  group('NotificationsApi P7', () {
    test('lists paginated notifications with optional cursor and type',
        () async {
      adapter.handler = (o) => jsonResponse(200, {
            'data': [
              {
                'id': 'n1',
                'type': 'LIKE',
                'entityType': 'POST',
                'entityId': 'p1',
                'metadata': {'postId': 'p1', 'postMedia': 'posts/img.webp'},
                'readAt': null,
                'createdAt': '2026-11-24T04:00:00.000Z',
                'actor': {
                  'id': 'u2',
                  'username': 'priya',
                  'displayName': 'Priya Nair',
                  'avatar': 'avatars/priya.webp',
                },
              },
            ],
            'nextCursor': 'n0',
          });

      final page = await api.notifications.list(limit: 15, cursor: 'n2');
      expect(page.data, hasLength(1));
      expect(page.data.first.id, 'n1');
      expect(page.data.first.isRead, isFalse);
      expect(page.data.first.actor?.username, 'priya');
      expect(page.nextCursor, 'n0');
      expect(page.hasMore, isTrue);

      final req = adapter.requests.single;
      expect(req.path, '/api/notifications');
      expect(req.queryParameters['limit'], '15');
      expect(req.queryParameters['cursor'], 'n2');
      expect(req.queryParameters.containsKey('type'), isFalse);
    });

    test('markAllRead, markRead, dismiss, and activity invitations work',
        () async {
      adapter.handler = (o) {
        if (o.path == '/api/activities/invitations/me') {
          return jsonResponse(200, [
            {
              'id': 'inv1',
              'activityId': 'act1',
              'title': 'Midnight Chai',
              'startDate': '2026-12-01T18:00:00.000Z',
              'status': 'PENDING',
              'hostId': 'u2',
              'hostName': 'Priya',
              'hostUsername': 'priya',
            },
          ]);
        }
        if (o.path == '/api/activities/invitations/inv1/accept') {
          return jsonResponse(200, {
            'success': true,
            'activityId': 'act1',
            'alreadyJoined': false,
          });
        }
        return jsonResponse(200, {'success': true});
      };

      await api.notifications.markAllRead();
      await api.notifications.markRead('n1');
      await api.notifications.dismiss('n1');
      final pending = await api.notifications.pendingInvitations();
      final accepted = await api.notifications.acceptInvitation('inv1');
      await api.notifications.declineInvitation('inv1');

      expect(pending.single.title, 'Midnight Chai');
      expect(accepted.success, isTrue);
      expect(accepted.activityId, 'act1');
      expect(adapter.requests[0].method, 'PATCH');
      expect(adapter.requests[0].path, '/api/notifications/read-all');
      expect(adapter.requests[1].method, 'PATCH');
      expect(adapter.requests[1].path, '/api/notifications/n1/read');
      expect(adapter.requests[2].method, 'DELETE');
      expect(adapter.requests[2].path, '/api/notifications/n1');
      expect(adapter.requests[5].method, 'POST');
      expect(
        adapter.requests[5].path,
        '/api/activities/invitations/inv1/decline',
      );
    });
  });

  group('SearchApi P7', () {
    test('discovery mode omits empty q and type=all', () async {
      adapter.handler = (o) => jsonResponse(200, {
            'users': [
              {
                'id': 'u2',
                'username': 'ananya',
                'displayName': 'Ananya',
                'isFollowing': true,
              },
            ],
            'communities': [
              {
                'id': 'c1',
                'name': 'Robotics',
                'slug': 'robotics',
                'memberCount': 12,
              },
            ],
            'posts': <Object?>[],
            'activities': [
              {
                'id': 'a1',
                'title': 'Bot Jam',
                'startDate': '2026-12-02T14:00:00.000Z',
                'slotsFilled': 3,
              },
            ],
          });

      final res = await api.search.globalSearch();
      expect(res.users.single.username, 'ananya');
      expect(res.communities.single.memberCount, 12);
      expect(res.activities.single.title, 'Bot Jam');
      expect(res.hasMore, isFalse);

      final req = adapter.requests.single;
      expect(req.path, '/api/search');
      expect(req.queryParameters.containsKey('q'), isFalse);
      expect(req.queryParameters.containsKey('type'), isFalse);
      expect(req.queryParameters['limit'], '30');
    });

    test('recent searches CRUD and hashtags', () async {
      adapter.handler = (o) {
        if (o.path == '/api/trending/hashtags') {
          return jsonResponse(200, {
            'scope': 'campus',
            'tags': [
              {'name': 'fest', 'posts': 5, 'authors': 3},
            ],
          });
        }
        if (o.path == '/api/search/recent/clear') {
          return jsonResponse(200, <Object?>[]);
        }
        return jsonResponse(200, ['robotics', 'design']);
      };

      expect(await api.search.recentSearches(), ['robotics', 'design']);
      expect(await api.search.addRecentSearch('robotics'), ['robotics', 'design']);
      await api.search.removeRecentSearch('bot jam');
      expect(
        adapter.requests.last.uri.queryParameters['term'],
        'bot jam',
      );
      expect(await api.search.clearRecentSearches(), isEmpty);

      final trending = await api.search.trendingHashtags();
      expect(trending.scope, 'campus');
      expect(trending.tags.single.name, 'fest');
    });
  });

  group('PushApi P7', () {
    test('registers Android device without p256dh/auth and parses config/prefs',
        () async {
      adapter.handler = (o) {
        if (o.path == '/api/push/config') {
          return jsonResponse(200, {
            'enabled': true,
            'webPushPublicKey': null,
            'web': false,
            'android': true,
          });
        }
        if (o.path == '/api/push/devices') {
          return jsonResponse(200, {'registered': true});
        }
        if (o.path == '/api/push/devices/unregister') {
          return jsonResponse(200, {'removed': true});
        }
        return jsonResponse(200, {
          'enabled': true,
          'categories': {
            'messages': true,
            'likes': false,
            'comments': true,
            'mentions': true,
            'follows': true,
            'activities': true,
            'communities': false,
          },
        });
      };

      final cfg = await api.push.config();
      expect(cfg.android, isTrue);

      final ok = await api.push.registerDevice(
        token: 'fcm-token-value-1234567890',
        appVersion: '2.0.0',
      );
      expect(ok, isTrue);
      final regBody = adapter.requests.last.data as Map<String, Object?>;
      expect(regBody['platform'], 'ANDROID');
      expect(regBody['token'], 'fcm-token-value-1234567890');
      expect(regBody['appVersion'], '2.0.0');
      expect(regBody.containsKey('p256dh'), isFalse);
      expect(regBody.containsKey('auth'), isFalse);

      final prefs = await api.push.preferences();
      expect(prefs.enabled, isTrue);
      expect(prefs.categories.likes, isFalse);
      expect(prefs.categories.communities, isFalse);

      final patched = await api.push.updatePreferences({'likes': true});
      expect(patched.enabled, isTrue);

      expect(
        await api.push.unregisterDevice('fcm-token-value-1234567890'),
        isTrue,
      );

      // Invalid or oversized appVersion values are omitted client-side.
      await api.push.registerDevice(
        token: 'fcm-token-value-1234567890',
        appVersion: 'bad version!',
      );
      final badVerBody = adapter.requests.last.data as Map<String, Object?>;
      expect(badVerBody.containsKey('appVersion'), isFalse);

      await api.push.registerDevice(
        token: 'fcm-token-value-1234567890',
        appVersion: 'v' * 40,
      );
      final longVerBody = adapter.requests.last.data as Map<String, Object?>;
      expect(longVerBody.containsKey('appVersion'), isFalse);
    });
  });
}
