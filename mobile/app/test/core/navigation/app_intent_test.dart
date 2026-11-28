import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/navigation/app_intent.dart';

void main() {
  group('parseIntent', () {
    test('parses all 12 supported wire intent payloads and maps routes', () {
      final cases = <(Map<String, Object?>, AppIntent, String)>[
        ({'v': '1', 't': 'feed'}, const FeedIntent(), '/home'),
        (
          {'v': '1', 't': 'notifications'},
          const NotificationsIntent(),
          '/notifications',
        ),
        ({'v': '1', 't': 'saved'}, const SavedIntent(), '/saved'),
        // The sheet opens over Home (IntentRouterHost).
        ({'v': '1', 't': 'instantMatch'}, const InstantMatchIntent(), '/home'),
        ({'v': '1', 't': 'post', 'id': 'p-1/a'}, const PostIntent('p-1/a'), '/post/p-1%2Fa'),
        (
          {'v': '1', 't': 'profile', 'username': 'priya'},
          const ProfileIntent('priya'),
          '/profile/priya',
        ),
        (
          {'v': '1', 't': 'community', 'id': 'c9'},
          const CommunityIntent('c9'),
          '/communities/c9',
        ),
        (
          {'v': '1', 't': 'activity', 'id': 'a1'},
          const ActivityIntent('a1'),
          '/crew/a1',
        ),
        (
          {'v': '1', 't': 'event', 'id': 'ev1'},
          const EventIntent('ev1'),
          '/campus/events/ev1',
        ),
        (
          {'v': '1', 't': 'confession', 'id': 'cf1'},
          const ConfessionIntent('cf1'),
          '/campus/confessions/cf1',
        ),
        (
          {'v': '1', 't': 'chat', 'conversationId': 'conv1', 'panel': 'requests'},
          const ChatIntent('conv1', panel: 'requests'),
          '/messages/conv1?panel=requests',
        ),
        (
          {'v': '1', 't': 'groupInvite', 'code': 'AbCd1234'},
          const GroupInviteIntent('AbCd1234'),
          '/g/AbCd1234',
        ),
        (
          {'v': '1', 't': 'settings', 'panel': 'notifications'},
          const SettingsIntent(panel: 'notifications'),
          '/settings/notifications',
        ),
      ];

      for (final (raw, expectedIntent, expectedRoute) in cases) {
        final parsed = parseIntent(raw);
        expect(parsed, expectedIntent);
        expect(intentToRoute(parsed!), expectedRoute);
      }
    });

    test('rejects unknown types, oversized ids, bad groupInvite codes, and unknown panels',
        () {
      expect(parseIntent({'t': 'futureType', 'id': '1'}), isNull);
      expect(parseIntent({'t': 'post', 'id': ''}), isNull);
      expect(parseIntent({'t': 'post', 'id': 'x' * 201}), isNull);
      expect(parseIntent({'t': 'groupInvite', 'code': '../etc'}), isNull);
      expect(parseIntent({'t': 'groupInvite', 'code': 'too-long-code-here-1'}), isNull);

      final chat = parseIntent({
        't': 'chat',
        'conversationId': 'conv1',
        'panel': 'evil',
      });
      expect(chat, const ChatIntent('conv1', panel: null));
    });
  });

  group('parseIntentFromPath & parseDeepLinkUri', () {
    test('handles /inbox alias, UUID vs slug 2-segment chats, and rejects invalid routes',
        () {
      expect(
        parseIntentFromPath('/inbox/550e8400-e29b-41d4-a716-446655440000/slug-name?panel=requests'),
        const ChatIntent(
          '550e8400-e29b-41d4-a716-446655440000',
          panel: 'requests',
        ),
      );
      expect(
        parseIntentFromPath('/messages/c_grp123/study-squad'),
        const ChatIntent('c_grp123'),
      );
      expect(
        parseIntentFromPath('/messages/alice-verma/pub-dm-1'),
        const ChatIntent('pub-dm-1'),
      );
      expect(
        parseIntentFromPath('/post/p42#comment-c9'),
        const PostIntent('p42'),
      );
      expect(
        parseIntentFromPath('/campus/confessions/cf-9'),
        const ConfessionIntent('cf-9'),
      );
      expect(
        parseIntentFromPath('/messages/c1?bad=%ZZ&panel=requests'),
        const ChatIntent('c1', panel: 'requests'),
      );
      expect(
        parseIntentFromPath('/messages/c1?bad=%ZZ'),
        const ChatIntent('c1'),
      );
      expect(parseIntentFromPath('/crew/create'), isNull);
      expect(parseIntentFromPath('/crew/search'), isNull);
      expect(parseIntentFromPath('/crew/act-1'), const ActivityIntent('act-1'));
      expect(parseIntentFromPath('/crew'), isNull);
      expect(parseIntentFromPath('/profile'), isNull);
      expect(parseIntentFromPath('/communities'), isNull);
      expect(parseIntentFromPath('/settings'), const SettingsIntent());
    });

    test('enforces https and allowedHosts on external App Links', () {
      const allowed = {'dev.meetifyy.app'};
      expect(
        parseDeepLinkUri(
          Uri.parse('https://dev.meetifyy.app/post/p9'),
          allowedHosts: allowed,
        ),
        const PostIntent('p9'),
      );
      expect(
        parseDeepLinkUri(
          Uri.parse('https://DEV.MEETIFYY.APP/g/Code12'),
          allowedHosts: allowed,
        ),
        const GroupInviteIntent('Code12'),
      );
      expect(
        parseDeepLinkUri(
          Uri.parse('http://dev.meetifyy.app/post/p9'),
          allowedHosts: allowed,
        ),
        isNull,
      );
      expect(
        parseDeepLinkUri(
          Uri.parse('https://evil.example/post/p9'),
          allowedHosts: allowed,
        ),
        isNull,
      );
    });
  });
}
