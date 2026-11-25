import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/features/communities/communities.dart';
import 'package:meetifyy/features/messages/domain/message_preview.dart';
import 'package:meetifyy/features/messages/widgets/reply_preview_content.dart';
import 'package:meetifyy/shared/widgets/user_avatar.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The quote of a shared item, as the server sends it in a reply loaded from
/// history or pushed by the socket (backend reply-preview.util.ts
/// `buildReplyToSnapshot`): shareType, shareId, shareTitle, shareAvatar and
/// shareColor, with no inviteData and no post. These quotes used to read
/// "Message".
Map<String, Object?> _snapshot({
  required String? shareType,
  String? shareId,
  String? shareTitle,
  String? shareAvatar,
  String? shareColor,
  String text = '',
  bool isUnsent = false,
}) =>
    {
      'id': 'm-orig',
      'senderName': 'Bob',
      'from': 'them',
      'text': text,
      'mediaType': null,
      'mediaUrl': null,
      'thumbnailUrl': null,
      'shareType': shareType,
      'shareId': shareId,
      'shareTitle': shareTitle,
      'shareAvatar': shareAvatar,
      'shareColor': shareColor,
      'isUnsent': isUnsent,
    };

ReplyPreviewDescription _describe(Map<String, Object?> json) =>
    describeReplyPreview(MessageReplyTo.fromJson(json));

void main() {
  group('a quoted share from the server snapshot', () {
    test('a profile names the person and carries their avatar', () {
      final d = _describe(_snapshot(
        shareType: 'profile',
        shareId: 'u-meera',
        shareTitle: 'Meera Iyer',
        shareAvatar: 'avatars/meera.webp',
      ));
      expect(d.kind, ReplyPreviewKind.sharedProfile);
      expect(d.text, 'Meera Iyer');
      expect(d.avatarRef, 'avatars/meera.webp');
      expect(d.entityId, 'u-meera');
    });

    test('a community names itself and keeps its colour', () {
      final d = _describe(_snapshot(
        shareType: 'community',
        shareId: 'c-robotics',
        shareTitle: 'Robotics Club',
        shareColor: '#4F46E5',
      ));
      expect(d.kind, ReplyPreviewKind.sharedCommunity);
      expect(d.text, 'Robotics Club');
      expect(d.entityColor, '#4F46E5');
      expect(d.entityId, 'c-robotics');
    });

    test('post, activity and event quotes use their titles', () {
      expect(_describe(_snapshot(shareType: 'post', shareTitle: 'Hackathon tonight')).kind,
          ReplyPreviewKind.sharedPost);
      expect(_describe(_snapshot(shareType: 'activity', shareTitle: 'Badminton at 6')).text,
          'Badminton at 6');
      expect(_describe(_snapshot(shareType: 'event', shareTitle: 'Tech Fest')).kind,
          ReplyPreviewKind.sharedEvent);
    });

    test('a share with no title falls back to its kind, never "Message"', () {
      // A shared confession is stored as its id alone, so the server sends no
      // title for it.
      final confession = _describe(_snapshot(shareType: 'confession', shareId: 'cf-1'));
      expect(confession.kind, ReplyPreviewKind.sharedConfession);
      expect(confession.text, 'Shared confession');
      expect(_describe(_snapshot(shareType: 'post')).text, 'Shared post');
      expect(_describe(_snapshot(shareType: 'profile')).text, 'Shared profile');
    });

    test('a group invite names the group', () {
      final d = _describe(_snapshot(
        shareType: 'group_invite',
        shareId: 'g-1',
        shareTitle: 'Weekend Trek',
      ));
      expect(d.kind, ReplyPreviewKind.groupInvite);
      expect(d.text, 'Weekend Trek');
    });

    test('an unsent original still says it was deleted', () {
      final d = _describe(_snapshot(shareType: null, isUnsent: true));
      expect(d.kind, ReplyPreviewKind.unsent);
      expect(d.text, 'This message was deleted');
    });
  });

  testWidgets('the bubble quote shows the shared profile, community and group with their avatars',
      (tester) async {
    Future<void> pumpQuote(Map<String, Object?> json) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(
              AppConfig.parse(const {
                'MEETIFYY_ENV': 'development',
                'MEETIFYY_API_URL': 'https://api.example.test',
                'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
                'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
                'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
              }),
            ),
          ],
          child: MediaQuery(
            data: MediaQueryData.fromView(tester.view),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: MeetifyyTheme(
                data: MeetifyyThemeData.light,
                child: Center(
                  child: SizedBox(
                    width: 280,
                    child: ReplyPreviewContent(
                      replyTo: MessageReplyTo.fromJson(json),
                      isMe: false,
                      viewerId: 'u-me',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpQuote(_snapshot(shareType: 'profile', shareId: 'u-meera', shareTitle: 'Meera Iyer'));
    expect(find.text('Meera Iyer'), findsOneWidget);
    expect(find.text('Message'), findsNothing);
    expect(find.byType(UserAvatar), findsOneWidget);
    expect(tester.getSize(find.byType(UserAvatar)), const Size(26, 26));

    await pumpQuote(_snapshot(
      shareType: 'community',
      shareId: 'c-robotics',
      shareTitle: 'Robotics Club',
      shareColor: '#4F46E5',
    ));
    expect(find.text('Robotics Club'), findsOneWidget);
    expect(find.byType(CommunityAvatar), findsOneWidget);
    expect(tester.getSize(find.byType(CommunityAvatar)), const Size(26, 26));

    await pumpQuote(_snapshot(shareType: 'group_invite', shareId: 'g-1', shareTitle: 'Weekend Trek'));
    expect(find.text('Weekend Trek'), findsOneWidget);
    expect(find.byType(UserAvatar), findsOneWidget);
  });
}
