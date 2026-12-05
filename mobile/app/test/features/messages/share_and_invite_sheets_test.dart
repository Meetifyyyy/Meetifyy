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
import 'package:meetifyy/features/crew/sheets/invite_friends_sheet.dart';
import 'package:meetifyy/features/messages/application/conversations_controller.dart';
import 'package:meetifyy/features/messages/application/group_details_controller.dart';
import 'package:meetifyy/features/messages/sheets/forward_sheet.dart';
import 'package:meetifyy/features/messages/sheets/invite_sheet.dart';
import 'package:meetifyy/shared/share/share_picker.dart';
import 'package:meetifyy/shared/share/share_sheet.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// What the share, forward and invite sheets do, on the phone, with the real
/// API client against a canned server (paths and bodies as the backend sends).

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

class _Session implements SessionStore {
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

class _Server implements HttpClientAdapter {
  _Server(this.handler);

  final (int, Object?) Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final (status, body) = handler(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeConversations extends ConversationsController {
  _FakeConversations(this.items);
  final List<ConversationSummary> items;

  @override
  ConversationsState build() => ConversationsState(items: items);
  @override
  Future<void> refresh() async {}
  @override
  String applyMessageToList(ChatMessage message, {bool countUnread = false}) =>
      '';
}

class _FakeGroup extends GroupDetailsController {
  _FakeGroup(super.groupId, this.details);
  final GroupDetails details;

  @override
  GroupDetailsState build() => GroupDetailsState(details: details);
}

const _group = ConversationSummary(
  id: 'c_g1',
  publicId: 'c_g1',
  internalId: 'i_g1',
  type: 'GROUP',
  isGroup: true,
  name: 'Study group',
);
const _dm = ConversationSummary(
  id: 'dm1',
  publicId: 'dm1',
  internalId: 'i_dm1',
  targetUser: ConversationPartner(
    id: 'u2',
    username: 'ananya',
    displayName: 'Ananya',
  ),
);
const _dm2 = ConversationSummary(
  id: 'dm2',
  publicId: 'dm2',
  internalId: 'i_dm2',
  targetUser: ConversationPartner(
    id: 'u3',
    username: 'bina',
    displayName: 'Bina',
  ),
);

(int, Object?) _ok(RequestOptions o, {Set<String> failSendTo = const {}, bool Function()? failStatuses}) {
  final path = o.path;
  if (path == '/api/users/connections') {
    return (
      200,
      [
        {'id': 'u9', 'username': 'dev', 'displayName': 'Dev'},
        {'id': 'u8', 'username': 'esha', 'displayName': 'Esha'},
        // Found by searching only: not followed, and one not verified yet.
        if (o.uri.queryParameters['q'] != null) ...[
          {'id': 'u6', 'username': 'newbie', 'displayName': 'New Bie', 'contactable': true},
          {'id': 'u7', 'username': 'newton', 'displayName': 'New Ton', 'contactable': false},
        ],
      ],
    );
  }
  if (path.endsWith('/messages') && path.startsWith('/api/messages/')) {
    final conv = path.split('/')[3];
    if (failSendTo.contains(conv)) return (500, {'message': 'boom'});
    return (
      200,
      {
        'id': 'm-$conv',
        'conversationId': conv,
        'senderId': 'me',
        'text': '',
        'createdAt': '2026-11-25T10:00:00.000Z',
      },
    );
  }
  if (path == '/api/dm/invite') {
    final body = o.data as Map;
    if (body['targetUserId'] == 'u8') {
      return (409, {'message': 'Already in group', 'code': 'ALREADY_MEMBER'});
    }
    return (
      200,
      {
        'id': 'm-inv',
        'conversationId': 'dm-x',
        'senderId': 'me',
        'text': '',
        'createdAt': '2026-11-25T10:00:00.000Z',
      },
    );
  }
  if (path.endsWith('/invite-link') || path.contains('invite-link')) {
    return (200, {'code': 'abc123'});
  }
  if (path.endsWith('/invitations/status')) {
    if (failStatuses?.call() ?? false) return (500, {'message': 'down'});
    return (
      200,
      {
        'u9': 'PENDING',
        'u8': {'status': 'MEMBER'},
      },
    );
  }
  if (path.endsWith('/invite')) return (200, {'success': true});
  return (200, {});
}

Future<_Server> _open(
  WidgetTester tester,
  Brightness brightness,
  Future<void> Function(BuildContext context) open, {
  List<ConversationSummary> conversations = const [],
  Set<String> failSendTo = const {},
  GroupDetails? groupDetails,
  bool Function()? failStatuses,
}) async {
  usePhone(tester);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final server = _Server((o) => _ok(o, failSendTo: failSendTo, failStatuses: failStatuses));
  final scope = ProviderScope(
    overrides: [
      initialSessionProvider.overrideWithValue(
        SessionState.signedIn(
          CurrentUser.fromJson(const {
            'id': 'me',
            'username': 'me',
            'verificationStatus': 'VERIFIED',
          }),
        ),
      ),
      onlineProvider.overrideWith(_Online.new),
      appConfigProvider.overrideWithValue(
        AppConfig.parse(const {
          'MEETIFYY_ENV': 'development',
          'MEETIFYY_API_URL': 'https://api.example.test',
          'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
          'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
          'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
        }),
      ),
      conversationsProvider.overrideWith(
        () => _FakeConversations(conversations),
      ),
      if (groupDetails != null)
        groupDetailsControllerProvider.overrideWith2(
          (id) => _FakeGroup(id, groupDetails),
        ),
      apiProvider.overrideWith(
        (ref) => MeetifyyApi(
          ApiClient(
            config: ApiConfig(
              baseUrl: Uri.parse('https://api.example.test'),
              userAgent: 'Meetifyy/test (Android)',
            ),
            credentials: _Session(),
            onSessionExpired: () {},
            adapter: server,
          ),
        ),
      ),
    ],
    child: ShareChatsSectionScope(
      builder:
          ({
            customText,
            customInviteData,
            idleFooter,
            emptySelectionNote,
            onSent,
          }) => ShareSheetChatsSection(
            customText: customText,
            customInviteData: customInviteData,
            idleFooter: idleFooter,
            emptySelectionNote: emptySelectionNote,
            onSent: onSent,
          ),
      child: MeetifyyTheme(
        data: MeetifyyThemeData.of(brightness),
        child: WidgetsApp(
          color: const Color(0xFFFFFFFF),
          pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (c, _, _) => builder(c),
          ),
          home: Builder(
            builder: (context) => GestureDetector(
              onTap: () => open(context),
              child: const ColoredBox(
                color: Color(0xFFFFFFFF),
                child: SizedBox.expand(child: Text('open')),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return server;
}

const _post = Post(
  id: 'p1',
  authorId: 'u2',
  author: PostAuthor(id: 'u2', username: 'ananya', displayName: 'Ananya'),
  text: 'Hello campus',
);

void main() {
  for (final brightness in Brightness.values) {
    final colors = MeetifyyThemeData.of(brightness).colors;

    group('share sheet (${brightness.name})', () {
      testWidgets(
        'a share sheet is search, chats and the destinations row; the search narrows the chats',
        (tester) async {
          await _open(
            tester,
            brightness,
            (c) => showSharePostSheet(context: c, post: _post),
            conversations: [_group, _dm, _dm2],
          );
          expect(find.text('Study group'), findsOneWidget);
          expect(find.text('Ananya'), findsOneWidget);
          // The connections without a chat follow the chats.
          expect(find.text('Dev'), findsOneWidget);
          for (final label in [
            'Copy link',
            'WhatsApp',
            'X',
            'LinkedIn',
            'Reddit',
          ]) {
            expect(find.text(label), findsOneWidget);
          }
          // The app's Instagram Story step is second: after Copy link,
          // before WhatsApp.
          expect(find.text('Story'), findsOneWidget);
          final storyX = tester.getCenter(find.text('Story')).dx;
          expect(storyX, greaterThan(tester.getCenter(find.text('Copy link')).dx));
          expect(storyX, lessThan(tester.getCenter(find.text('WhatsApp')).dx));
          // The group is a rounded square, the people circles.
          expect(
            find.byWidgetPredicate(
              (w) => w is MeetifyyAvatar && w.group && w.size == 60,
            ),
            findsOneWidget,
          );
          // The sheet's own corner is the share sheet's 28 px.
          final surface = tester.widget<CustomPaint>(
            find.byWidgetPredicate(
              (w) =>
                  w is CustomPaint &&
                  w.painter.toString().contains('SheetSurfacePainter'),
            ),
          );
          expect((surface.painter! as dynamic).topRadius, 28);
          expect(find.text('Share post'), findsNothing);

          await tester.enterText(find.byType(EditableText), 'ana');
          await tester.pump();
          expect(find.text('Ananya'), findsOneWidget);
          expect(find.text('Bina'), findsNothing);
          expect(find.text('Study group'), findsNothing);

          await tester.enterText(find.byType(EditableText), 'zzz');
          await tester.pump();
          expect(find.text('Searching…'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump();
          expect(find.text('No matching people.'), findsOneWidget);
        },
      );

      testWidgets(
        'with nobody followed or messaged, a search finds anyone; an unverified person cannot be picked',
        (tester) async {
          await _open(
            tester,
            brightness,
            (c) => showSharePostSheet(context: c, post: _post),
          );
          expect(find.text('New Bie'), findsNothing);
          await tester.enterText(find.byType(EditableText), 'new');
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump();
          expect(find.text('New Bie'), findsOneWidget);
          expect(find.text('New Ton'), findsOneWidget);
          expect(find.text(sharePickerNotVerified), findsOneWidget);

          await tester.tap(find.text('New Ton'));
          await tester.pump();
          expect(find.byType(SharePickerSendButton), findsNothing);
          await tester.tap(find.text('New Bie'));
          await tester.pump();
          expect(find.text('Send'), findsOneWidget);
        },
      );

      testWidgets(
        'picking replaces the destinations with Send / Send to N, and the button sends then reads Sent',
        (tester) async {
          final server = await _open(
            tester,
            brightness,
            (c) => showSharePostSheet(context: c, post: _post),
            conversations: [_group, _dm, _dm2],
          );
          await tester.tap(find.text('Ananya'));
          await tester.pump();
          expect(find.text('Copy link'), findsNothing);
          expect(find.text('Send'), findsOneWidget);
          await tester.tap(find.text('Bina'));
          await tester.pump();
          expect(find.text('Send to 2'), findsOneWidget);
          final glass = tester.widget<GlassSurface>(
            find.descendant(
              of: find.byType(SharePickerSendButton),
              matching: find.byType(GlassSurface),
            ),
          );
          expect(glass.tone, GlassTone.primary);

          await tester.tap(find.text('Send to 2'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          final sends = server.requests
              .where((r) => r.path.endsWith('/messages') && r.method == 'POST')
              .toList();
          expect(sends.map((r) => r.path).toSet(), {
            '/api/messages/dm1/messages',
            '/api/messages/dm2/messages',
          });
          expect(
            (sends.first.data as Map<String, Object?>)['inviteData'],
            isA<Map<String, Object?>>(),
          );
          // Only the button says Sent; nothing under the avatars (owner, 2026-12-05).
          expect(find.text('Sent'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 900));
          await tester.pumpAndSettle();
          // The sheet closed itself after the 0.9 s "Sent".
          expect(find.byType(SharePickerSendButton), findsNothing);
        },
      );

      testWidgets(
        'a chat that failed reads Not sent, the button Retry 1 chat, and a retry sends only that chat',
        (tester) async {
          final server = await _open(
            tester,
            brightness,
            (c) => showSharePostSheet(context: c, post: _post),
            conversations: [_dm, _dm2],
            failSendTo: {'dm2'},
          );
          await tester.tap(find.text('Ananya'));
          await tester.tap(find.text('Bina'));
          await tester.pump();
          await tester.tap(find.text('Send to 2'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.text('Not sent'), findsOneWidget);
          expect(
            tester.widget<Text>(find.text('Not sent')).style!.color,
            colors.danger,
          );
          expect(find.text('Retry 1 chat'), findsOneWidget);
          final before = server.requests
              .where((r) => r.path == '/api/messages/dm1/messages')
              .length;
          await tester.tap(find.text('Retry 1 chat'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            server.requests
                .where((r) => r.path == '/api/messages/dm1/messages')
                .length,
            before,
          );
          expect(
            server.requests
                .where((r) => r.path == '/api/messages/dm2/messages')
                .length,
            2,
          );
        },
      );

      testWidgets(
        'with no chats the grid says so; a confession shows the campus note and no destinations',
        (tester) async {
          await _open(
            tester,
            brightness,
            (c) => showShareConfessionSheet(
              context: c,
              confession: Confession(
                id: 'cf1',
                handle: 'anon',
                content: 'hi',
                createdAt: DateTime.utc(2026, 11, 25),
              ),
            ),
          );
          expect(
            find.text('Only students on your campus can open a confession.'),
            findsOneWidget,
          );
          expect(find.text('Copy link'), findsNothing);
        },
      );

      testWidgets('Forward is the same picker without the destinations', (
        tester,
      ) async {
        await _open(
          tester,
          brightness,
          (c) => showForwardSheet(
            c,
            message: const ChatMessage(
              id: 'm1',
              conversationId: 'dm1',
              senderId: 'u2',
              createdAt: '2026-11-25T10:00:00.000Z',
              text: 'hi',
            ),
          ),
          conversations: [_dm],
        );
        expect(find.text('Ananya'), findsOneWidget);
        expect(find.text('Copy link'), findsNothing);
        expect(find.text('Send'), findsNothing);
        await tester.tap(find.text('Ananya'));
        await tester.pump();
        expect(find.text('Send'), findsOneWidget);
      });
    });

    group('invites (${brightness.name})', () {
      testWidgets(
        'activity invite: titled sheet, people already in or invited are dimmed with their status and cannot be picked',
        (tester) async {
          final server = await _open(
            tester,
            brightness,
            (c) => showInviteFriendsSheet(context: c, activityId: 'a1'),
          );
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.text('Invite friends'), findsOneWidget);
          expect(find.text('Dev'), findsOneWidget);
          expect(find.text('Invited'), findsOneWidget);
          expect(find.text('Joined'), findsOneWidget);
          expect(find.byType(SharePickerSendButton), findsNothing);
          await tester.tap(find.text('Dev'));
          await tester.pump();
          expect(find.byType(SharePickerSendButton), findsNothing);
          expect(
            server.requests.where((r) => r.path.endsWith('/invite')),
            isEmpty,
          );
        },
      );

      testWidgets(
        'activity invite: when who is in cannot be checked nobody can be picked until Retry succeeds',
        (tester) async {
          // R-23: a failed status load read as "nobody is in", so someone
          // already in could be invited again.
          var failing = true;
          final server = await _open(
            tester,
            brightness,
            (c) => showInviteFriendsSheet(context: c, activityId: 'a1'),
            failStatuses: () => failing,
          );
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.text('Esha'), findsOneWidget);
          expect(find.textContaining('Couldn’t check who is already in.'), findsOneWidget);
          await tester.tap(find.text('Esha'));
          await tester.pump();
          expect(find.byType(SharePickerSendButton), findsNothing, reason: 'unknown statuses block picking');
          failing = false;
          await tester.tap(find.text('Retry'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.textContaining('Couldn’t check who is already in.'), findsNothing);
          expect(find.text('Joined'), findsOneWidget, reason: 'the statuses arrived on Retry');
          expect(find.text('Invited'), findsOneWidget);
          expect(server.requests.where((r) => r.path.endsWith('/invite')), isEmpty);
        },
      );

      testWidgets(
        'activity invite: picking shows Invite, a failure shows the notice and keeps the pick',
        (tester) async {
          final server = await _open(
            tester,
            brightness,
            (c) => showInviteFriendsSheet(context: c),
          );
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.text('Dev'), findsOneWidget);
          expect(find.text('Esha'), findsOneWidget);
          await tester.tap(find.text('Dev'));
          await tester.pump();
          expect(find.text('Invite'), findsOneWidget);
          await tester.tap(find.text('Esha'));
          await tester.pump();
          expect(find.text('Invite 2'), findsOneWidget);
          // No activity to invite to (nothing pending): the sheet says so, inline.
          await tester.tap(find.text('Invite 2'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            find.text('Couldn’t send the invitations. Try again.'),
            findsOneWidget,
          );
          expect(
            tester
                .widget<Text>(find.textContaining('Couldn’t send'))
                .textSpan!
                .style!
                .color,
            colors.danger,
          );
          expect(find.text('Invite 2'), findsOneWidget);
          expect(
            server.requests.where((r) => r.path.endsWith('/invite')),
            isEmpty,
          );
        },
      );

      testWidgets(
        'group invite: the invite link row while nobody is picked; picking sends one invite each and reads In group for a member',
        (tester) async {
          const details = GroupDetails(
            id: 'c_g1',
            publicId: 'c_g1',
            internalId: 'i_g1',
            name: 'Study group',
            ownerId: 'me',
          );
          final server = await _open(
            tester,
            brightness,
            (c) => showGroupInviteSheet(c, groupId: 'c_g1', details: details),
            groupDetails: details,
          );
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.text('Dev'), findsOneWidget);
          expect(find.text('Copy link'), findsOneWidget);
          await tester.tap(find.text('Dev'));
          await tester.tap(find.text('Esha'));
          await tester.pump();
          expect(find.text('Copy link'), findsNothing);
          expect(find.text('Invite 2'), findsOneWidget);
          await tester.tap(find.text('Invite 2'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          final invites = server.requests
              .where((r) => r.path == '/api/dm/invite')
              .map((r) => (r.data as Map)['targetUserId'])
              .toSet();
          expect(invites, {'u9', 'u8'});
          expect(find.text('Invited'), findsNWidgets(2));
          expect(find.text('In group'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 900));
          await tester.pumpAndSettle();
        },
      );
    });
  }
}
