import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/media/voice_recorder.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/core/storage/messages_store.dart';
import 'package:meetifyy/features/instant_match/widgets/instant_match_fab.dart';
import 'package:meetifyy/features/messages/application/voice_note_controller.dart';
import 'package:meetifyy/features/messages/messages.dart';
import 'package:meetifyy/features/messages/screens/chat_details_screen.dart';
import 'package:meetifyy/features/messages/screens/chat_gallery_screen.dart';
import 'package:meetifyy/features/messages/screens/group_edit_screen.dart';
import 'package:meetifyy/features/messages/screens/group_join_requests_screen.dart';
import 'package:meetifyy/features/messages/screens/group_settings_screen.dart';
import 'package:meetifyy/features/messages/widgets/chat_header.dart';
import 'package:meetifyy/features/messages/widgets/chat_input_bar.dart';
import 'package:meetifyy/features/messages/widgets/chat_media_widgets.dart';
import 'package:meetifyy/features/messages/widgets/conversation_tile.dart';
import 'package:meetifyy/features/messages/widgets/live_waveform.dart';
import 'package:meetifyy/features/messages/widgets/message_list.dart';
import 'package:meetifyy/features/messages/widgets/reply_preview_content.dart';
import 'package:meetifyy/features/messages/widgets/swipe_to_reply.dart';
import 'package:meetifyy/features/messages/widgets/voice_message_player.dart';
import 'package:meetifyy/features/posts/posts.dart';
import 'package:meetifyy/shared/richtext/rich_text_view.dart';
import 'package:meetifyy/shared/widgets/floating_glass_button.dart';
import 'package:meetifyy/shared/widgets/floating_glass_card.dart';
import 'package:meetifyy/shared/widgets/user_avatar.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/keyboard.dart';

class _AlwaysOnline extends OnlineStatus {
  @override
  bool build() => true;
}

class _FakeVoiceRecorderBackend implements VoiceRecorderBackend {
  int startCount = 0;
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  int cancelCount = 0;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> start() async {
    startCount++;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
  }

  @override
  Future<void> resume() async {
    resumeCount++;
  }

  @override
  Future<double> sampleAmplitude() async => 0.45;

  @override
  Future<RecordedVoiceTake?> stop() async {
    stopCount++;
    return const RecordedVoiceTake(
      filePath: '/tmp/fake_voice_note.m4a',
      durationSec: 2.4,
      sizeBytes: 12000,
    );
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
  }

  @override
  Future<Uint8List> readBytes(String filePath) async =>
      Uint8List.fromList(const [1, 2, 3, 4]);

  @override
  Future<void> deleteFile(String filePath) async {}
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

class _MemoryOutboxStore implements OutboxStore {
  final Map<String, OutboxEntry> entries = <String, OutboxEntry>{};
  int _epoch = 0;

  @override
  int get epoch => _epoch;

  @override
  Future<List<OutboxEntry>> all(String userId) async => entries.values
      .where((e) => e.userId == userId)
      .toList(growable: false);

  @override
  List<OutboxEntry>? peekAll(String userId) =>
      entries.values.where((e) => e.userId == userId).toList(growable: false);

  @override
  Future<bool> put(OutboxEntry entry, {int? expectedEpoch}) async {
    if (expectedEpoch != null && expectedEpoch != _epoch) return false;
    entries[entry.clientId] = entry;
    return true;
  }

  @override
  Future<void> delete(String clientId) async => entries.remove(clientId);

  @override
  Future<void> clearAll() async {
    _epoch++;
    entries.clear();
  }
}

class _MemoryMessagesLocalStore implements MessagesLocalStore {
  final Map<String, List<ConversationSummary>> convs =
      <String, List<ConversationSummary>>{};
  final Map<String, List<ChatMessage>> msgs = <String, List<ChatMessage>>{};
  final Map<String, String> syncIso = <String, String>{};

  @override
  Future<List<ConversationSummary>> restoreConversations(String userId) async =>
      convs[userId] ?? const <ConversationSummary>[];

  @override
  Future<void> saveConversations(
    String userId,
    List<ConversationSummary> conversations,
  ) async {
    convs[userId] = conversations;
  }

  @override
  List<ChatMessage>? peekMessages(String userId, String conversationKey) =>
      msgs['$userId::$conversationKey'] ?? const <ChatMessage>[];

  @override
  Future<List<ChatMessage>> restoreMessages(
    String userId,
    String conversationKey,
  ) async =>
      msgs['$userId::$conversationKey'] ?? const <ChatMessage>[];

  @override
  Future<void> saveMessages(
    String userId,
    String conversationKey,
    List<ChatMessage> messages,
  ) async {
    msgs['$userId::$conversationKey'] = messages;
  }

  @override
  Future<String?> readLastSyncIso(String userId) async => syncIso[userId];

  @override
  Future<void> writeLastSyncIso(String userId, String iso) async {
    syncIso[userId] = iso;
  }

  @override
  Future<void> clear() async {
    convs.clear();
    msgs.clear();
    syncIso.clear();
  }
}

class _MessagesMockAdapter implements HttpClientAdapter {
  _MessagesMockAdapter({
    required this.conversations,
    required this.histories,
    this.groupDetails = const <String, Map<String, Object?>>{},
    this.mediaByConv = const <String, List<Map<String, Object?>>>{},
    this.invitesByCode = const <String, Map<String, Object?>>{},
    this.connections = const <Map<String, Object?>>[],
    this.posts = const <String, Map<String, Object?>>{},
  });

  final List<Map<String, Object?>> conversations;
  final Map<String, List<Map<String, Object?>>> histories;
  final Map<String, Map<String, Object?>> groupDetails;
  final Map<String, List<Map<String, Object?>>> mediaByConv;
  final Map<String, Map<String, Object?>> invitesByCode;
  final List<Map<String, Object?>> connections;

  /// `GET /api/posts/:id` (posts.service.ts getPostById), by id.
  final Map<String, Map<String, Object?>> posts;
  final List<String> calls = <String>[];
  String lastJoinState = 'APPROVAL_REQUIRED';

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
    calls.add('$method $path');

    if (method == 'GET' && path == '/api/messages') {
      final q = (options.queryParameters['search']?.toString() ?? '')
          .trim()
          .toLowerCase();
      if (q.isEmpty) {
        return _json(200, conversations);
      }
      final filtered = [
        for (final c in conversations)
          if ((c['name']?.toString().toLowerCase().contains(q) ?? false) ||
              ((c['targetUser'] as Map?)?['displayName']
                      ?.toString()
                      .toLowerCase()
                      .contains(q) ??
                  false) ||
              ((c['targetUser'] as Map?)?['username']
                      ?.toString()
                      .toLowerCase()
                      .contains(q) ??
                  false))
            c,
      ];
      return _json(200, filtered);
    }
    if (method == 'GET' && path == '/api/users/connections') {
      final q = (options.queryParameters['query']?.toString() ?? '')
          .trim()
          .toLowerCase();
      final list = q.isEmpty
          ? connections
          : [
              for (final u in connections)
                if ((u['displayName']?.toString().toLowerCase().contains(q) ??
                        false) ||
                    (u['username']?.toString().toLowerCase().contains(q) ??
                        false))
                  u,
            ];
      return _json(200, {'users': list});
    }
    if (method == 'POST' && path == '/api/group-chats') {
      final data = options.data is Map
          ? options.data as Map<Object?, Object?>
          : const <String, Object?>{};
      final name = data['name']?.toString() ?? 'New Group';
      final members = data['userIds'] is List
          ? (data['userIds'] as List<Object?>)
          : const <Object?>[];
      return _json(200, {
        'id': 'c_newgrp',
        'publicId': 'c_newgrp',
        'internalId': 'int-newgrp',
        'type': 'GROUP',
        'isGroup': true,
        'isMember': true,
        'name': name,
        'memberCount': members.length + 1,
        'canSendMessages': true,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
    }
    if (method == 'GET' && path == '/api/messages/unread-summary') {
      return _json(200, {'conversations': const <Object?>[]});
    }
    if (method == 'GET' && path.endsWith('/media')) {
      final convId = path.split('/')[3];
      return _json(200, {
        'items': mediaByConv[convId] ?? const <Object?>[],
        'nextCursor': null,
      });
    }
    if (method == 'GET' && path.startsWith('/api/group-chats/') && path.endsWith('/details')) {
      final gid = path.split('/')[3];
      return _json(200, groupDetails[gid] ?? groupDetails['c_$gid'] ?? {});
    }
    if (method == 'GET' && path.startsWith('/api/group-chats/') && path.endsWith('/requests/activity')) {
      return _json(200, {'activity': const <Object?>[]});
    }
    if (method == 'GET' && path.startsWith('/api/group-invites/')) {
      final code = path.split('/').last;
      final base = Map<String, Object?>.of(invitesByCode[code] ?? {});
      base['joinState'] = lastJoinState;
      return _json(200, base);
    }
    if (method == 'POST' && path.startsWith('/api/group-chats/') && path.endsWith('/join')) {
      lastJoinState = 'REQUESTED';
      return _json(200, {
        'status': 'PENDING',
        'alreadyMember': false,
        'newRequest': true,
        'conversationId': 'g-1',
        'publicId': 'g-1',
        'internalId': 'int-g-1',
      });
    }
    if (method == 'GET' && path.startsWith('/api/dm/eligibility/')) {
      return _json(200, {
        'targetUserId': path.split('/').last,
        'selfEligible': true,
        'targetEligible': true,
        'messagingRestricted': false,
        'canMessage': true,
      });
    }
    if (method == 'GET' && path.startsWith('/api/messages/')) {
      final convId = path.split('/')[3];
      return _json(200, {
        'messages': histories[convId] ?? const <Object?>[],
        'canSendMessages': true,
        'targetUserUnavailable': false,
        'isMember': true,
        'participants': [
          {
            'userId': 'u-alice',
            'lastReadAt': DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 5))
                .toIso8601String(),
          },
        ],
        'nextCursor': null,
      });
    }
    if (method == 'POST' && path.endsWith('/read')) {
      return _json(200, {'success': true});
    }
    if (method == 'GET' && path == '/api/communities/mine') {
      return _json(200, const <Object?>[]);
    }
    if (method == 'GET' && path == '/api/posts/feed') {
      return _json(200, {'posts': const <Object?>[], 'nextCursor': null});
    }
    if (method == 'GET' && path.startsWith('/api/posts/')) {
      final post = posts[path.substring('/api/posts/'.length)];
      return post == null
          ? _json(404, {'message': 'Post not found'})
          : _json(200, post);
    }
    if (method == 'GET' && path == '/api/notifications/unread-count') {
      return _json(200, {'count': 0});
    }
    return _json(200, {'success': true});
  }

  @override
  void close({bool force = false}) {}
}

List<Map<String, Object?>> _fixtureConversations() => [
      {
        'id': 'pub-dm-1',
        'publicId': 'pub-dm-1',
        'internalId': 'int-dm-1',
        'type': 'DM',
        'isGroup': false,
        'pinned': true,
        'pinnedAt': '2026-11-23T08:00:00.000Z',
        'muted': false,
        'unreadCount': 3,
        'canSendMessages': true,
        'updatedAt': '2026-11-23T09:05:00.000Z',
        'targetUser': {
          'id': 'u-alice',
          'username': 'alice',
          'displayName': 'Alice Verma',
          'verificationStatus': 'VERIFIED',
          'isOnline': true,
        },
        'lastMessage': {
          'id': 'm-alice-1',
          'createdAt': '2026-11-23T09:05:00.000Z',
          'senderId': 'u-alice',
          'senderName': 'Alice Verma',
          'text': 'Are we meeting at the library?',
          'type': 'chat',
        },
      },
      {
        'id': 'c_grp1',
        'publicId': 'c_grp1',
        'internalId': 'int-grp-1',
        'type': 'GROUP',
        'isGroup': true,
        'isMember': true,
        'name': 'Study Squad',
        'pinned': false,
        'muted': true,
        'unreadCount': 5,
        'memberCount': 4,
        'canSendMessages': true,
        'updatedAt': '2026-11-23T07:30:00.000Z',
        'lastMessage': {
          'id': 'm-grp-1',
          'createdAt': '2026-11-23T07:30:00.000Z',
          'senderId': 'u-bob',
          'senderName': 'Bob Rao',
          'text': 'Uploaded OS notes!',
          'type': 'chat',
        },
      },
    ];

Map<String, List<Map<String, Object?>>> _fixtureHistories() {
  final now = DateTime.now().toUtc();
  final recentOwn = now.subtract(const Duration(minutes: 2)).toIso8601String();
  final earlier = now.subtract(const Duration(minutes: 6)).toIso8601String();
  return {
    'pub-dm-1': [
      {
        'id': 'm-alice-1',
        'conversationId': 'int-dm-1',
        'senderId': 'u-alice',
        'senderName': 'Alice Verma',
        'from': 'them',
        'createdAt': earlier,
        'timestamp': now.subtract(const Duration(minutes: 6)).millisecondsSinceEpoch,
        'type': 'chat',
        'text': 'Are we meeting at the library?',
        'status': 'read',
        'state': 'NORMAL',
      },
      {
        'id': 'm-own-unsent',
        'conversationId': 'int-dm-1',
        'senderId': 'u-me',
        'senderName': 'Aarav Sharma',
        'from': 'me',
        'createdAt': now.subtract(const Duration(minutes: 4)).toIso8601String(),
        'timestamp': now.subtract(const Duration(minutes: 4)).millisecondsSinceEpoch,
        'type': 'chat',
        'state': 'UNSENT',
        'isUnsent': true,
      },
      {
        'id': 'm-own-voice',
        'conversationId': 'int-dm-1',
        'senderId': 'u-me',
        'senderName': 'Aarav Sharma',
        'from': 'me',
        'createdAt': now.subtract(const Duration(minutes: 3)).toIso8601String(),
        'timestamp': now.subtract(const Duration(minutes: 3)).millisecondsSinceEpoch,
        'type': 'voice',
        'payload': {
          'mediaUrl': '/api/media/voice/sample.m4a',
          'mediaType': 'audio/mp4',
          'duration': 18.0,
        },
        'status': 'sent',
      },
      {
        'id': 'm-own-latest',
        'conversationId': 'int-dm-1',
        'senderId': 'u-me',
        'senderName': 'Aarav Sharma',
        'from': 'me',
        'createdAt': recentOwn,
        'timestamp': now.subtract(const Duration(minutes: 2)).millisecondsSinceEpoch,
        'type': 'chat',
        'text': 'On my way now!',
        'status': 'delivered',
        'state': 'NORMAL',
      },
    ],
    'c_grp1': [
      {
        'id': 'm-grp-1',
        'conversationId': 'int-grp-1',
        'senderId': 'u-bob',
        'senderName': 'Bob Rao',
        'from': 'them',
        'createdAt': earlier,
        'timestamp': now.subtract(const Duration(minutes: 6)).millisecondsSinceEpoch,
        'type': 'chat',
        'text': 'Uploaded OS notes!',
        'status': 'read',
        'state': 'NORMAL',
      },
    ],
  };
}

Future<({ProviderContainer container, GoRouter router, _MessagesMockAdapter adapter})>
    _pumpMessagesApp(
  WidgetTester tester, {
  List<Map<String, Object?>> requests = const <Map<String, Object?>>[],
}) async {
  usePhone(tester, top: 30, bottom: 48);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('app.meetifyy/voice'),
    (call) async => null,
  );
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('app.meetifyy/voice'), null),
  );

  final store = _MemorySessionStore();
  final adapter = _MessagesMockAdapter(
    conversations: [..._fixtureConversations(), ...requests],
    histories: _fixtureHistories(),
    groupDetails: {
      'c_grp1': {
        'id': 'c_grp1',
        'publicId': 'c_grp1',
        'internalId': 'int-grp-1',
        'name': 'Study Squad',
        'description': 'Final semester prep',
        'ownerId': 'u-me',
        'myRole': 'OWNER',
        'whoCanJoin': 'APPROVAL',
        'editGroupPermission': 'ADMIN',
        'memberCount': 2,
        'memberDetails': [
          {
            'userId': 'u-me',
            'role': 'OWNER',
            'displayName': 'Aarav Sharma',
            'username': 'aarav',
          },
          {
            'userId': 'u-bob',
            'role': 'MEMBER',
            'displayName': 'Bob Rao',
            'username': 'bob',
          },
        ],
        'pendingRequests': [
          {
            'id': 'req-1',
            'userId': 'u-rina',
            'username': 'rina',
            'displayName': 'Rina Patel',
            'createdAt': '2026-11-23T08:30:00.000Z',
          },
        ],
      },
    },
    mediaByConv: {
      'c_grp1': [
        {
          'messageId': 'm-media-1',
          'senderId': 'u-bob',
          'kind': 'image',
          'mediaUrl': '/api/media/chat/whiteboard.png',
          'width': 800,
          'height': 600,
          'createdAt': '2026-11-23T07:00:00.000Z',
        },
      ],
    },
    invitesByCode: {
      'AbCd1234EfGh': {
        'id': 'g-1',
        'publicId': 'g-1',
        'internalId': 'int-g-1',
        'name': 'Study Squad',
        'memberCount': 12,
        'joinState': 'APPROVAL_REQUIRED',
        'invite': {'status': 'VALID', 'expiresAt': '2026-11-30T00:00:00.000Z'},
        'memberPreview': [
          {'userId': 'u-bob', 'displayName': 'Bob Rao', 'username': 'bob'},
        ],
      },
    },
    connections: [
      {
        'id': 'u-alice',
        'username': 'alice',
        'displayName': 'Alice Verma',
        'contactable': true,
      },
      {
        'id': 'u-bob',
        'username': 'bob',
        'displayName': 'Bob Rao',
        'contactable': true,
      },
      {
        'id': 'u-samira',
        'username': 'samira',
        'displayName': 'Samira Khan',
        'contactable': false,
      },
    ],
  );

  final session = SessionState.signedIn(
    CurrentUser.fromJson({
      'id': 'u-me',
      'username': 'aarav',
      'displayName': 'Aarav Sharma',
      'verificationStatus': 'VERIFIED',
    }),
  );

  final container = ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(session),
      sessionStoreProvider.overrideWithValue(store),
      feedSnapshotStoreProvider.overrideWithValue(_MemoryFeedSnapshotStore()),
      draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
      localFlagsProvider.overrideWithValue(_MemoryFlagsStore()),
      messagesLocalStoreProvider.overrideWithValue(_MemoryMessagesLocalStore()),
      outboxStoreProvider.overrideWithValue(_MemoryOutboxStore()),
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

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MeetifyyApp()),
  );
  await tester.pumpAndSettle();
  final router = container.read(appRouterProvider);
  return (container: container, router: router, adapter: adapter);
}

void main() {
  testWidgets(
      '/messages inbox shows pinned/muted chats, search filtering, context menu, and feeds BottomNav unread total',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages');
    await tester.pumpAndSettle();

    expect(find.byType(ConversationsScreen), findsOneWidget);
    expect(find.byType(ConversationTile), findsNWidgets(2));
    expect(find.text('Alice Verma'), findsOneWidget);
    expect(find.text('Study Squad'), findsOneWidget);

    // Muted group's 5 unread messages must not inflate the BottomNav badge.
    final nav = tester.widget<BottomNav>(find.byType(BottomNav).last);
    expect(nav.activeIndex, 2);
    expect(nav.unreadMessages, 3);

    // Search filters live.
    await tester.enterText(find.byType(EditableText).first, 'Study');
    await tester.pumpAndSettle();
    expect(find.text('Alice Verma'), findsNothing);
    expect(find.text('Study Squad'), findsOneWidget);

    // Clear search and long-press a conversation row.
    await tester.enterText(find.byType(EditableText).first, '');
    await tester.pumpAndSettle();
    expect(find.byType(ConversationTile), findsNWidgets(2));

    await tester.longPress(find.text('Alice Verma'));
    await tester.pumpAndSettle();
    expect(find.text('Unpin'), findsOneWidget);
    expect(find.text('Mute alerts'), findsOneWidget);
  });

  testWidgets('The keyboard leaves both fields of a group being edited in view', (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Study Squad'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('Open (chat|group) details')));
    await tester.pumpAndSettle();
    // The group's picture opens the editor.
    await tester.tap(
      find
          .descendant(
            of: find.byType(ChatDetailsScreen),
            matching: find.byWidgetPredicate((w) => w is Pressable && w.onTap != null && w.child is DecoratedBox),
          )
          .first,
    );
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(GroupEditScreen), matching: find.byType(EditableText));
    expect(fields, findsNWidgets(2));
    await expectClearOfKeyboard(tester, fields.first);
    await expectClearOfKeyboard(tester, fields.last);
  });

  testWidgets(
      'A stranger waits in Requests, outside the inbox and its badge, until accepted; a blocked one is not listed',
      (tester) async {
    Map<String, Object?> request(String id, String name, {bool blocked = false}) => {
          'id': id,
          'publicId': id,
          'internalId': 'int-$id',
          'type': 'DM',
          'isRequest': true,
          'isBlockedByMe': blocked,
          'unreadCount': 1,
          'lastMsg': 'Hello there',
          'updatedAt': '2026-11-23T08:05:00.000Z',
          'targetUser': {'id': 'u-$id', 'username': id, 'displayName': name},
        };
    final env = await _pumpMessagesApp(
      tester,
      requests: [
        request('req-zoya', 'Zoya Ali'),
        request('req-omar', 'Omar Das'),
        request('req-blocked', 'Blocked One', blocked: true),
      ],
    );
    env.router.go('/messages');
    await tester.pumpAndSettle();

    expect(find.byType(ConversationTile), findsNWidgets(2));
    expect(find.text('Zoya Ali'), findsNothing);
    expect(tester.widget<BottomNav>(find.byType(BottomNav).last).unreadMessages, 3);

    final searchBox = tester.getRect(find.byType(EditableText).last);
    final title = tester.getRect(find.text('Messages').first);
    await tester.tap(find.text('Requests'));
    await tester.pumpAndSettle();
    // Both pages have the same header.
    expect(tester.getRect(find.byType(EditableText).last), searchBox);
    expect(tester.getRect(find.text('Requests').last).top, title.top);
    expect(tester.getRect(find.text('Requests').last).height, title.height);
    expect(find.text('Zoya Ali'), findsOneWidget);
    expect(find.text('Omar Das'), findsOneWidget);
    expect(find.text('Blocked One'), findsNothing);
    expect(find.text('Alice Verma'), findsNothing);

    // The composer waits for an answer.
    await tester.tap(find.text('Zoya Ali'));
    await tester.pumpAndSettle();
    expect(find.text('Accept to reply'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(env.adapter.calls, contains('POST /api/messages/req-zoya/accept'));
    expect(find.text('Accept to reply'), findsNothing);
    expect(find.byType(EditableText), findsOneWidget);

    // Back on the list it is gone; deleting the other empties it.
    env.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Zoya Ali'), findsNothing);
    await tester.tap(find.text('Omar Das'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('No requests'), findsOneWidget);

    env.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Zoya Ali'), findsOneWidget);
  });

  testWidgets(
      'DM chat thread renders uniform 22 px bubbles, unsent/voice/delivered states, swipe-to-reply, long-press menu, and 1x/1.5x/2x voice toggle',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages/alice-verma/pub-dm-1');
    await tester.pumpAndSettle();

    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(MessageList), findsOneWidget);
    expect(find.byType(BottomNav), findsNothing);

    // Confirm uniform 22 px corners on bubbles.
    final bubbleDecorated = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(MessageBubble),
            matching: find.byType(Container),
          ),
        )
        .where(
          (c) =>
              c.decoration is BoxDecoration &&
              (c.decoration! as BoxDecoration).borderRadius ==
                  BorderRadius.circular(22),
        );
    expect(bubbleDecorated, isNotEmpty);

    expect(find.text('Are we meeting at the library?'), findsOneWidget);
    expect(find.text('This message was unsent'), findsOneWidget);
    expect(find.text('On my way now!'), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);

    // Voice player 1x -> 1.5x -> 2x speed cycle without any layout shift.
    expect(find.byType(VoiceMessagePlayer), findsOneWidget);
    final playerRect1 = tester.getRect(find.byType(VoiceMessagePlayer));
    final speedRect1 = tester.getRect(
      find.ancestor(of: find.text('1×'), matching: find.byType(Pressable)),
    );
    final waveRect1 = tester.getRect(
      find.descendant(
        of: find.byType(VoiceMessagePlayer),
        matching: find.byType(CustomPaint),
      ).first,
    );
    expect(find.text('1×'), findsOneWidget);
    await tester.tap(find.text('1×'));
    await tester.pumpAndSettle();
    expect(find.text('1.5×'), findsOneWidget);
    expect(tester.getRect(find.byType(VoiceMessagePlayer)), playerRect1);
    expect(
      tester.getRect(
        find.ancestor(of: find.text('1.5×'), matching: find.byType(Pressable)),
      ),
      speedRect1,
    );
    expect(
      tester.getRect(
        find.descendant(
          of: find.byType(VoiceMessagePlayer),
          matching: find.byType(CustomPaint),
        ).first,
      ),
      waveRect1,
    );
    await tester.tap(find.text('1.5×'));
    await tester.pumpAndSettle();
    expect(find.text('2×'), findsOneWidget);
    expect(tester.getRect(find.byType(VoiceMessagePlayer)), playerRect1);
    expect(
      tester.getRect(
        find.ancestor(of: find.text('2×'), matching: find.byType(Pressable)),
      ),
      speedRect1,
    );

    // Horizontal swipe right on incoming bubble activates ComposerReplyBar.
    final incomingSwipe = find
        .ancestor(
          of: find.text('Are we meeting at the library?'),
          matching: find.byType(SwipeToReply),
        )
        .first;
    // Keyboard down, no reply: the plain clearance (nav bar 48 + 72), with
    // the nav bar counted once even though the composer pads itself by it.
    expect(tester.widget<MessageList>(find.byType(MessageList)).bottomClearance, 48 + 72);

    // Typing with the keyboard open when the swipe starts.
    final composerField = find.descendant(of: find.byType(ChatInputBar), matching: find.byType(EditableText)).first;
    await tester.tap(composerField);
    await tester.pumpAndSettle();
    final composerFocus = tester.widget<EditableText>(composerField).focusNode;
    expect(composerFocus.hasFocus, isTrue);
    usePhone(tester, top: 30, bottom: 48, keyboard: 300); // as the system reports an open keyboard
    await tester.pumpAndSettle();

    final clearanceBefore = tester.widget<MessageList>(find.byType(MessageList)).bottomClearance;
    // Every moment the composer loses focus closes the keyboard; the reply
    // then reopens it (the down-up-down bounce). Count losses, not the end.
    var focusLosses = 0;
    void onFocus() {
      if (!composerFocus.hasFocus) focusLosses++;
    }

    composerFocus.addListener(onFocus);
    await tester.drag(incomingSwipe, const Offset(80, 0));
    await tester.pumpAndSettle();
    composerFocus.removeListener(onFocus);
    // The swipe is not a tap outside the composer: the keyboard stays.
    expect(focusLosses, 0, reason: 'swiping to reply never drops the keyboard');
    expect(composerFocus.hasFocus, isTrue);
    expect(find.byType(ComposerReplyBar), findsOneWidget);
    expect(find.text('Replying to Alice Verma'), findsOneWidget);
    // The list (and its jump-to-latest button) clears the reply dock: no
    // message sits behind it.
    final dockTop = tester.getRect(find.byType(ComposerReplyBar)).top;
    final listBottom = tester.getRect(find.byType(MessageList)).bottom;
    final clearanceWithReply = tester.widget<MessageList>(find.byType(MessageList)).bottomClearance;
    expect(clearanceWithReply, greaterThan(clearanceBefore));
    expect(clearanceWithReply, greaterThanOrEqualTo(listBottom - dockTop));
    // ...and no more: the keyboard and the nav bar are not both added (that
    // left a 48 px gap under the newest message while typing).
    expect(clearanceWithReply, lessThan(listBottom - dockTop + 20));

    await tester.tap(find.bySemanticsLabel('Cancel reply'));
    await tester.pumpAndSettle();
    expect(find.byType(ComposerReplyBar), findsNothing);
    expect(tester.widget<MessageList>(find.byType(MessageList)).bottomClearance, clearanceBefore);
    usePhone(tester, top: 30, bottom: 48);
    await tester.pumpAndSettle();

    // Tapping DM chat header opens ChatDetailsScreen (not user profile).
    await tester.tap(find.bySemanticsLabel(RegExp('Open chat details')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatDetailsScreen), findsOneWidget);
    expect(find.text('Chat details'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back to chat'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatDetailsScreen), findsNothing);

    // Long-press recent own message opens full context menu.
    await tester.longPress(find.text('On my way now!'));
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Forward'), findsOneWidget);
    expect(find.text('Unsend'), findsOneWidget);
    expect(find.text('Delete for me'), findsOneWidget);
  });

  testWidgets(
      'Group chat shows incoming sender attribution and navigates details, gallery, settings, join requests, and /g/:code invite route',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages/study-squad/c_grp1');
    await tester.pumpAndSettle();

    expect(find.text('Study Squad'), findsOneWidget);
    expect(find.text('Bob Rao'), findsOneWidget);
    expect(find.text('Uploaded OS notes!'), findsOneWidget);

    // Tap header to open Group Details.
    await tester.tap(find.bySemanticsLabel(RegExp('Open chat details')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatDetailsScreen), findsOneWidget);
    expect(find.text('Members (2)'), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);

    // Open Join Requests and pop back to Details.
    await tester.tap(find.text('Requests'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupJoinRequestsScreen), findsOneWidget);
    expect(find.text('Rina Patel'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back to group details'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatDetailsScreen), findsOneWidget);

    // Open Shared Media Gallery and pop back to Details.
    await tester.tap(find.text('Gallery'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatGalleryScreen), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back to details'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatDetailsScreen), findsOneWidget);

    // Open Group Settings.
    await tester.tap(find.text('Group settings'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupSettingsScreen), findsOneWidget);

    // Deep link /g/:code preview screen & request-to-join flow.
    env.router.go('/g/AbCd1234EfGh');
    await tester.pumpAndSettle();
    expect(find.byType(GroupInviteRouteScreen), findsOneWidget);
    expect(find.text('Study Squad'), findsOneWidget);
    await tester.tap(find.text('Request to join'));
    await tester.pumpAndSettle();
    expect(find.text('Request pending'), findsOneWidget);
  });

  testWidgets(
      'MessageBubble renders shared activity (270x330), shared post, post reply preview, video tile duration, and inline timestamps',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('app.meetifyy/voice'),
      (call) async => null,
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('app.meetifyy/voice'), null),
    );

    final ts = DateTime(2026, 11, 23, 14, 5).millisecondsSinceEpoch;
    final store = _MemorySessionStore();
    final adapter = _MessagesMockAdapter(
      conversations: const [],
      histories: const {},
      posts: const {
        'post-99': {
          'id': 'post-99',
          'content': 'Hackathon tonight in Lab 3',
          'authorId': 'u-bob',
          'author': {'id': 'u-bob', 'username': 'bob', 'displayName': 'Bob Rao', 'avatar': null},
          'createdAt': '2026-11-23T07:00:00.000Z',
          'media': <Object?>[],
          'community': null,
        },
      },
    );
    final container = ProviderContainer(
      overrides: [
        onlineProvider.overrideWith(_AlwaysOnline.new),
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

    final activityMsg = ChatMessage(
      id: 'm-act',
      conversationId: 'c1',
      senderId: 'u-me',
      senderName: 'You',
      from: 'me',
      createdAt: '2026-11-23T08:35:00.000Z',
      timestamp: ts,
      inviteData: const {
        'type': 'activityShare',
        'activity': {
          'id': 'act-1',
          'title': "Let's play UNO",
          'startDate': '2026-11-25T16:00:00.000Z',
          'time': '4:00 PM',
          'location': 'MATHURA',
        },
      },
    );

    final videoMsg = ChatMessage(
      id: 'm-vid',
      conversationId: 'c1',
      senderId: 'u-other',
      senderName: 'Rohan',
      from: 'them',
      createdAt: '2026-11-23T08:36:00.000Z',
      timestamp: ts + 60000,
      mediaUrl: 'chats/demo.mp4',
      thumbnailUrl: 'chats/demo.mp4',
      mediaType: 'video/mp4',
      width: 1280,
      height: 720,
      duration: 65,
    );

    final postReplyMsg = ChatMessage(
      id: 'm-pr',
      conversationId: 'c1',
      senderId: 'u-me',
      senderName: 'You',
      from: 'me',
      createdAt: '2026-11-23T08:37:00.000Z',
      timestamp: ts + 120000,
      text: 'Count me in @bob!',
      mentions: const [
        PostMention(userId: 'u-bob', username: 'bob', start: 12, end: 16),
      ],
      // The server's reply snapshot (reply-preview.util.ts): the quoted post
      // is `shareId` alone, so the card fetches it.
      replyTo: const MessageReplyTo(
        id: 'orig-post',
        senderId: 'u-bob',
        senderName: 'Bob',
        shareType: 'post',
        shareId: 'post-99',
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData.fromView(tester.view),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: ListView(
                children: [
                  MessageBubble(
                    message: activityMsg,
                    isMe: true,
                    isGroup: false,
                    showStatusLine: false,
                    isRunContinuation: false,
                    viewerId: 'u-me',
                    onReply: () {},
                  ),
                  MessageBubble(
                    message: videoMsg,
                    isMe: false,
                    isGroup: false,
                    showStatusLine: false,
                    isRunContinuation: false,
                    viewerId: 'u-me',
                    onReply: () {},
                  ),
                  MessageBubble(
                    message: postReplyMsg,
                    isMe: true,
                    isGroup: true,
                    showStatusLine: true,
                    isRunContinuation: false,
                    viewerId: 'u-me',
                    onReply: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("Let's play UNO"), findsOneWidget);
    expect(find.text('MATHURA'), findsOneWidget);
    expect(find.text('1:05'), findsOneWidget);
    expect(find.text('You replied to Bob Rao\'s post'), findsOneWidget);
    expect(find.text('Hackathon tonight in Lab 3'), findsOneWidget);
  });

  testWidgets(
      'Reply bubble pins timestamp to far right edge and constrains quoted text to single line',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final ts = DateTime(2026, 11, 23, 21, 31).millisecondsSinceEpoch;
    final store = _MemorySessionStore();
    final container = ProviderContainer(
      overrides: [
        onlineProvider.overrideWith(_AlwaysOnline.new),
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
                userAgent: 'Meetifyy/test (Android)',
              ),
              credentials: store,
              onSessionExpired: () {},
              adapter: _MessagesMockAdapter(
                conversations: const [],
                histories: const {},
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final replyMsg = ChatMessage(
      id: 'm-rep-short',
      conversationId: 'c1',
      senderId: 'u-sid',
      senderName: 'Sid',
      from: 'them',
      createdAt: '2026-11-23T16:01:00.000Z',
      timestamp: ts,
      text: '?',
      replyTo: const MessageReplyTo(
        id: 'orig-1',
        senderId: 'u-sid',
        senderName: 'Sid',
        text: 'UI ka font size and object size kuch pixels se chota ho sakta hai!',
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData.fromView(tester.view),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.dark,
              child: ListView(
                children: [
                  MessageBubble(
                    message: replyMsg,
                    isMe: false,
                    isGroup: false,
                    showStatusLine: false,
                    isRunContinuation: false,
                    viewerId: 'u-me',
                    onReply: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final replyQuoteText = tester.widget<Text>(
      find.text(
        'UI ka font size and object size kuch pixels se chota ho sakta hai!',
      ),
    );
    expect(replyQuoteText.maxLines, 1);
    expect(replyQuoteText.overflow, TextOverflow.ellipsis);

    final questionRect = tester.getRect(find.text('?'));
    final timeRect = tester.getRect(find.text('9:31 PM'));
    final quoteRect = tester.getRect(find.byType(ReplyPreviewContent));

    expect(timeRect.right, closeTo(quoteRect.right, 2.0));
    expect(timeRect.left - questionRect.right, greaterThan(40.0));
    expect((questionRect.bottom - timeRect.bottom).abs(), lessThan(4.0));
  });

  testWidgets(
      'ConversationsScreen has bottom-right blue glass FAB, unfocuses search on outside tap & keyboard close, and pull-to-refreshes',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages');
    await tester.pumpAndSettle();

    // Sticky bottom-right blue primary glass pill New Message button above BottomNav.
    final fabFinder = find.bySemanticsLabel('New message');
    expect(fabFinder, findsOneWidget);
    final fabGlass = tester.widget<GlassSurface>(
      find.descendant(of: fabFinder, matching: find.byType(GlassSurface)),
    );
    expect(fabGlass.tone, GlassTone.primary);
    expect(fabGlass.shape, GlassShape.circle);

    final fabRect = tester.getRect(fabFinder);
    final navRect = tester.getRect(find.byType(BottomNav).last);
    final screenRect = tester.getRect(find.byType(ConversationsScreen));
    expect(fabRect.right, greaterThan(screenRect.center.dx));

    // The same button in the same place as Home's Instant Match.
    env.router.go('/home');
    await tester.pumpAndSettle();
    expect(
      tester.getRect(
        find.descendant(of: find.byType(InstantMatchFab), matching: find.byType(FloatingGlassButton)),
      ),
      fabRect,
    );
    env.router.go('/messages');
    await tester.pumpAndSettle();
    expect(fabRect.bottom, lessThanOrEqualTo(navRect.top));

    // Focus search box, then tap outside -> focus is cleared.
    final searchEditable = find.byType(EditableText).first;
    await tester.tap(searchEditable);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(searchEditable).focusNode.hasFocus, isTrue);

    await tester.tap(find.text('Messages').first);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(searchEditable).focusNode.hasFocus, isFalse);

    // Focus search box while fake IME inset is open, then close keyboard -> unfocuses.
    await tester.tap(searchEditable);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(searchEditable).focusNode.hasFocus, isTrue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(searchEditable).focusNode.hasFocus, isFalse);

    // Pull-to-refresh on ConversationsScreen calls GET /api/messages.
    final initialFetches =
        env.adapter.calls.where((c) => c == 'GET /api/messages').length;
    await tester.drag(find.byType(ConversationsScreen), const Offset(0, 140));
    await tester.pumpAndSettle();
    final afterFetches =
        env.adapter.calls.where((c) => c == 'GET /api/messages').length;
    expect(afterFetches, greaterThan(initialFetches));
  });

  testWidgets(
      'Headers remove bottom borders & use glass circles on Back/Menu buttons, and NewMessageSheet matches 2-step flow',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages/study-squad/c_grp1');
    await tester.pumpAndSettle();

    // ChatHeader: no bottom border + GlassSurface(circle) on Back and Menu.
    final headerContainer = tester.widget<Container>(
      find.descendant(
        of: find.byType(ChatHeader),
        matching: find.byType(Container),
      ).first,
    );
    expect(headerContainer.decoration, isNull);

    final backGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.bySemanticsLabel('Back'),
        matching: find.byType(GlassSurface),
      ),
    );
    final menuGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.bySemanticsLabel('More options'),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(backGlass.shape, GlassShape.circle);
    expect(menuGlass.shape, GlassShape.circle);

    // Open Group Details -> check glass circle on Back and More options.
    await tester.tap(find.bySemanticsLabel(RegExp('Open chat details')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<GlassSurface>(
            find.descendant(
              of: find.bySemanticsLabel('Back to chat'),
              matching: find.byType(GlassSurface),
            ),
          )
          .shape,
      GlassShape.circle,
    );
    expect(
      tester
          .widget<GlassSurface>(
            find.descendant(
              of: find.descendant(
                of: find.byType(ChatDetailsScreen),
                matching: find.bySemanticsLabel('More options'),
              ),
              matching: find.byType(GlassSurface),
            ),
          )
          .shape,
      GlassShape.circle,
    );

    // Navigate back to /messages and open the 2-step NewMessageSheet.
    env.router.go('/messages');
    await tester.pumpAndSettle();
    // The search box is 14 px (the title's padding) plus the box's inset below the title.
    final searchBox = tester.getRect(find.byType(EditableText).first);
    final titleBottom = tester.getRect(find.text('Messages').first).bottom;
    final searchTop = searchBox.top - (40 - searchBox.height) / 2;
    expect(searchTop - titleBottom, closeTo(14, 0.5));
    await tester.tap(find.bySemanticsLabel('New message'));
    await tester.pumpAndSettle();

    expect(find.text('New message'), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    expect(find.text('All people'), findsOneWidget);
    await expectClearOfKeyboard(tester, find.byType(EditableText).last);
    await tester.enterText(find.byType(EditableText).last, '');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    // Drag handle pill sits >= 10 px inside the top of the sheet.
    final sheetTitleRect = tester.getRect(find.text('New message'));
    final handleRect = tester.getRect(find.byType(DragSheetHandle));
    expect(sheetTitleRect.top - handleRect.bottom, greaterThanOrEqualTo(6.0));

    // Unverified person shows explanation inline when tapped.
    await tester.tap(find.text('Samira Khan'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('hasn’t verified their account yet'),
      findsOneWidget,
    );

    // Pick 1 person -> "Chat with Alice". The chat list stays built under the
    // sheet's shade (no frozen backdrop since 2026-11-25): the sheet's is last.
    // The chat opens with the keyboard still up from the search.
    usePhone(tester, top: 30, bottom: 48, keyboard: 330);
    await tester.pump();
    await tester.tap(find.text('Alice Verma').last);
    await tester.pumpAndSettle();
    expect(find.text('Chat with Alice'), findsOneWidget);
    // The picked avatar's ring is the same as the share sheet's: a 4 px gap, then a 2 px ring.
    final rings = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          ((w.decoration as BoxDecoration).boxShadow?.map((s) => s.spreadRadius).toList() ?? const []).join(',') == '4.5,2.5',
    );
    expect(rings, findsOneWidget);
    final actionPillRect = tester.getRect(find.text('Chat with Alice'));
    expect(
      actionPillRect.bottom,
      lessThanOrEqualTo(tester.view.physicalSize.height / tester.view.devicePixelRatio - 48.0),
    );

    // Pick 2nd person -> "Create group · 2".
    await tester.tap(find.text('Bob Rao'));
    await tester.pumpAndSettle();
    expect(find.text('Create group · 2'), findsOneWidget);

    // Advance to step 2 ("Name your group"), type name, and create group.
    await tester.tap(find.text('Create group · 2'));
    await tester.pumpAndSettle();
    expect(find.text('Name your group'), findsOneWidget);

    final nameInput = find.byType(EditableText).last;
    await tester.enterText(nameInput, 'Campus Robotics');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    expect(env.callsContains('POST /api/group-chats'), isTrue);
  });

  testWidgets(
      'ChatInputBar renders transparent 3-piece floating composer, centered unavailable notices, and Pause/Continue/Send voice recording flow',
      (tester) async {
    final fakeRecorder = _FakeVoiceRecorderBackend();
    var fakeNow = DateTime(2026, 11, 23, 12, 0, 0);
    var sentVoiceCalls = 0;

    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final store = _MemorySessionStore();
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
        sessionStoreProvider.overrideWithValue(store),
        draftsStoreProvider.overrideWithValue(_MemoryDraftsStore()),
        voiceRecorderBackendProvider.overrideWithValue(fakeRecorder),
        voiceClockProvider.overrideWithValue(() => fakeNow),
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
              adapter: _MessagesMockAdapter(
                conversations: const [],
                histories: const {},
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    Widget wrapComposer(Widget child) => UncontrolledProviderScope(
          container: container,
          child: MediaQuery(
            data: MediaQueryData.fromView(tester.view),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: MeetifyyTheme(
                data: MeetifyyThemeData.light,
                child: TapRegionSurface(
                  child: Navigator(
                    key: ObjectKey(child),
                    onGenerateRoute: (_) => PageRouteBuilder<void>(
                      pageBuilder: (_, _, _) => Align(
                        alignment: Alignment.bottomCenter,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(
      wrapComposer(
        ChatInputBar(
          conversationKey: 'c-input-test',
          resolvedConversationId: 'c-input-test',
          isGroup: false,
          canSend: true,
          onDismissReply: () {},
          onSendText: (_, _) async => true,
          onSendMedia: ({
            required bytes,
            required filename,
            required contentType,
            required isVideo,
            localPath,
          }) async {},
          onSendVoice: () async {
            final take = await container
                .read(voiceNoteControllerProvider('c-input-test').notifier)
                .finishForSend();
            if (take != null) sentVoiceCalls++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Left 46x46 solid glass-rim media circle button, center 46px rounded text box,
    // and right 46x46 blue glass mic button.
    final attachFinder = find.descendant(
      of: find.byType(ChatInputBar),
      matching: find.bySemanticsLabel('Add attachment'),
    );
    final micRect = tester.getRect(find.bySemanticsLabel('Record voice message'));
    final textBoxFinder = find.descendant(
      of: find.byType(ChatInputBar),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).borderRadius ==
                BorderRadius.circular(23),
      ),
    );
    expect(textBoxFinder, findsOneWidget);
    expect(attachFinder, findsOneWidget);
    expect(
      find.descendant(
        of: textBoxFinder,
        matching: find.bySemanticsLabel('Add attachment'),
      ),
      findsNothing,
    );

    final boxRect = tester.getRect(textBoxFinder);
    final mediaRect = tester.getRect(attachFinder);

    expect(mediaRect.width, closeTo(46, 1.0));
    expect(mediaRect.height, closeTo(46, 1.0));
    expect(boxRect.left, greaterThan(mediaRect.right));
    expect(micRect.width, closeTo(46, 1.0));
    expect(micRect.height, closeTo(46, 1.0));
    expect(boxRect.height, closeTo(46.0, 0.5));
    expect(micRect.left, greaterThan(boxRect.right));

    // Fuzzy frosted backdrop effect renders behind the input area.
    expect(
      find.descendant(
        of: find.byType(ChatInputBar),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    // Left photo/media button uses neutral glass circle (no color).
    final mediaGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: attachFinder,
        matching: find.byType(GlassSurface),
      ),
    );
    expect(mediaGlass.tone, GlassTone.neutral);
    expect(mediaGlass.shape, GlassShape.circle);

    // Input box keeps the same non-highlighted border when focused, and tapping
    // outside automatically removes focus from the keyboard/input.
    final unfocusedDecoration =
        tester.widget<Container>(textBoxFinder).decoration! as BoxDecoration;
    await tester.tap(find.byType(EditableText).first);
    await tester.pumpAndSettle();
    final editableState =
        tester.state<EditableTextState>(find.byType(EditableText).first);
    expect(editableState.widget.focusNode.hasFocus, isTrue);
    final focusedDecoration =
        tester.widget<Container>(textBoxFinder).decoration! as BoxDecoration;
    expect(focusedDecoration.border, equals(unfocusedDecoration.border));
    expect(tester.getRect(textBoxFinder).height, closeTo(46.0, 0.5));

    // Tap outside ChatInputBar -> focus is removed automatically.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(editableState.widget.focusNode.hasFocus, isFalse);

    // Left photo/media button opens Photo/Video options.
    await tester.tap(attachFinder);
    await tester.pumpAndSettle();
    expect(find.text('Photo'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    final micGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.bySemanticsLabel('Record voice message'),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(micGlass.tone, GlassTone.primary);
    expect(micGlass.shape, GlassShape.circle);

    // Start recording -> pause -> continue -> send voice note.
    await tester.tap(find.bySemanticsLabel('Record voice message'));
    await tester.pump();
    fakeNow = fakeNow.add(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 80));

    expect(fakeRecorder.startCount, 1);
    expect(find.byType(LiveWaveform), findsOneWidget);
    expect(find.text('0:01'), findsOneWidget);
    expect(find.bySemanticsLabel('Cancel voice recording'), findsOneWidget);
    expect(find.bySemanticsLabel('Pause voice recording'), findsOneWidget);
    expect(find.bySemanticsLabel('Send voice message'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Pause voice recording'));
    await tester.pump();
    // Advancing clock while paused must NOT increment recorded elapsed time.
    fakeNow = fakeNow.add(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 80));
    expect(fakeRecorder.pauseCount, 1);
    expect(find.text('Recording paused'), findsOneWidget);
    expect(find.text('0:01'), findsOneWidget);
    expect(find.bySemanticsLabel('Continue voice recording'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Continue voice recording'));
    await tester.pump();
    fakeNow = fakeNow.add(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 80));
    expect(fakeRecorder.resumeCount, 1);
    expect(find.text('Recording paused'), findsNothing);
    expect(find.text('0:02'), findsOneWidget);
    expect(find.bySemanticsLabel('Pause voice recording'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Send voice message'));
    await tester.pumpAndSettle();
    expect(fakeRecorder.stopCount, 1);
    expect(sentVoiceCalls, 1);
    expect(find.byType(LiveWaveform), findsNothing);

    // Unavailable notice is centered inside the floating pill.
    await tester.pumpWidget(
      wrapComposer(
        ChatInputBar(
          conversationKey: 'c-disabled-test',
          resolvedConversationId: 'c-disabled-test',
          isGroup: false,
          canSend: false,
          disabledReason: 'This user is not available for messaging.',
          onDismissReply: () {},
          onSendText: (_, _) async => true,
          onSendMedia: ({
            required bytes,
            required filename,
            required contentType,
            required isVideo,
            localPath,
          }) async {},
          onSendVoice: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final unavailableText = tester.widget<Text>(
      find.text('This user is not available for messaging.'),
    );
    expect(unavailableText.textAlign, TextAlign.center);
  });

  testWidgets(
      'message bubble positions text and bottom-right timestamp cleanly across single, multiline, and reply bubbles',
      (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 390,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            MessageBubble(
                              key: const ValueKey('single'),
                              message: const ChatMessage(
                                id: 'b-1',
                                conversationId: 'c-1',
                                senderId: 'u-1',
                                from: 'me',
                                createdAt: '2026-11-22T10:15:00.000Z',
                                time: '10:15 AM',
                                text: 'Hey!',
                              ),
                              isMe: true,
                              isGroup: false,
                              showStatusLine: false,
                              isRunContinuation: false,
                              swipeEnabled: false,
                              onReply: () {},
                            ),
                            MessageBubble(
                              key: const ValueKey('short-tail-multiline'),
                              message: const ChatMessage(
                                id: 'b-2',
                                conversationId: 'c-1',
                                senderId: 'u-2',
                                from: 'them',
                                createdAt: '2026-11-22T10:16:00.000Z',
                                time: '10:16 AM',
                                text: 'First line fills up nicely\nok',
                              ),
                              isMe: false,
                              isGroup: false,
                              showStatusLine: false,
                              isRunContinuation: false,
                              swipeEnabled: false,
                              onReply: () {},
                            ),
                            MessageBubble(
                              key: const ValueKey('full-tail-multiline'),
                              message: const ChatMessage(
                                id: 'b-3',
                                conversationId: 'c-1',
                                senderId: 'u-2',
                                from: 'them',
                                createdAt: '2026-11-22T10:17:00.000Z',
                                time: '10:17 AM',
                                // Full width in the real Inter: no room for the time inline.
                                text: 'First line\nSee you at the library after the lecture',
                              ),
                              isMe: false,
                              isGroup: false,
                              showStatusLine: false,
                              isRunContinuation: false,
                              swipeEnabled: false,
                              onReply: () {},
                            ),
                            MessageBubble(
                              key: const ValueKey('reply-short-text'),
                              message: const ChatMessage(
                                id: 'b-4',
                                conversationId: 'c-1',
                                senderId: 'u-1',
                                from: 'me',
                                createdAt: '2026-11-22T10:18:00.000Z',
                                time: '10:18 AM',
                                text: 'Ok',
                                replyTo: MessageReplyTo(
                                  id: 'b-2',
                                  senderName: 'Sara',
                                  text: 'Are we still meeting near the north block?',
                                ),
                              ),
                              isMe: true,
                              isGroup: false,
                              showStatusLine: false,
                              isRunContinuation: false,
                              swipeEnabled: false,
                              onReply: () {},
                            ),
                            MessageBubble(
                              key: const ValueKey('run-continuation'),
                              message: const ChatMessage(
                                id: 'b-5',
                                conversationId: 'c-1',
                                senderId: 'u-1',
                                from: 'me',
                                createdAt: '2026-11-22T10:18:10.000Z',
                                time: '10:18 AM',
                                text: 'Second continuous message',
                              ),
                              isMe: true,
                              isGroup: false,
                              showStatusLine: false,
                              isRunContinuation: true,
                              swipeEnabled: false,
                              onReply: () {},
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Rect textRectFor(String key) => tester.getRect(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(RichTextView),
          ),
        );
    Rect timeRectFor(String key) => tester.getRect(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(BubbleTimeLabel),
          ),
        );

    // 1. Single-line: timestamp sits on the same row to the right of text.
    final singleText = textRectFor('single');
    final singleTime = timeRectFor('single');
    expect(singleTime.left, greaterThanOrEqualTo(singleText.right + 9.0));
    expect(singleTime.top, greaterThanOrEqualTo(singleText.top));
    expect(singleTime.bottom, lessThanOrEqualTo(singleText.bottom + 3.0));

    // 2. Short-tail multi-line: timestamp sits inline in the bottom-right corner
    // of the last line rather than dropping onto a blank row below text.
    final shortTailText = textRectFor('short-tail-multiline');
    final shortTailTime = timeRectFor('short-tail-multiline');
    expect(shortTailTime.top, greaterThan(shortTailText.top));
    expect(shortTailTime.top, lessThan(shortTailText.bottom));
    expect(shortTailTime.bottom, lessThanOrEqualTo(shortTailText.bottom + 3.0));

    // 3. Full-tail multi-line: last line is too wide, so timestamp wraps cleanly
    // below text without overlapping it.
    final fullTailText = textRectFor('full-tail-multiline');
    final fullTailTime = timeRectFor('full-tail-multiline');
    expect(fullTailTime.top, greaterThanOrEqualTo(fullTailText.bottom + 1.5));

    // 4. Short text in wide reply bubble: timestamp stays pinned to the bottom-right
    // corner of the reply bubble inline with 'Ok'.
    final replyText = textRectFor('reply-short-text');
    final replyTime = timeRectFor('reply-short-text');
    final replyQuote = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('reply-short-text')),
        matching: find.byType(ReplyPreviewContent),
      ),
    );
    expect(replyTime.left, greaterThan(replyText.right + 10.0));
    expect(replyTime.right, closeTo(replyQuote.right, 1.0));
    expect(replyTime.bottom, lessThanOrEqualTo(replyText.bottom + 3.0));

    // 5. Continuous message from same side uses tight 2.4px run gap (vs 8.0px different-author gap).
    final b4Rect = tester.getRect(find.byKey(const ValueKey('reply-short-text')));
    final b5Rect = tester.getRect(find.byKey(const ValueKey('run-continuation')));
    expect(b5Rect.top - b4Rect.bottom, closeTo(0.0, 0.1));
    final b5InnerBubble = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('run-continuation')),
        matching: find.byType(SwipeToReply),
      ),
    );
    expect(b5InnerBubble.top - b4Rect.bottom, closeTo(2.4, 0.2));
  });

  testWidgets(
      'Shared post preview in chat renders identical to PostCard (FloatingGlassCard, 40.74 avatar, RichTextView, peeking carousel, PollCard)',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final store = _MemorySessionStore();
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
                userAgent: 'Meetifyy/test (Android)',
              ),
              credentials: store,
              onSessionExpired: () {},
              adapter: _MessagesMockAdapter(
                conversations: const [],
                histories: const {},
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sharedPostMsg = ChatMessage(
      id: 'm-post-share',
      conversationId: 'c1',
      senderId: 'u-other',
      senderName: 'Priya',
      from: 'them',
      createdAt: '2026-11-23T08:05:00.000Z',
      timestamp: DateTime(2026, 11, 23, 13, 35).millisecondsSinceEpoch,
      inviteData: const {
        'type': 'postShare',
        'post': {
          'id': 'post-share-1',
          'authorDisplayName': 'Priya Nair',
          'authorUsername': 'priya',
          'communityName': 'Design Club',
          'createdAt': '2026-11-23T08:00:00.000Z',
          'text': 'Check out the new poster #design',
          'media': [
            {'url': 'posts/a.webp', 'width': 1200, 'height': 900},
            {'url': 'posts/b.webp', 'width': 900, 'height': 1200},
          ],
          'poll': {
            'question': 'Which poster?',
            'options': [
              {'id': 'o1', 'text': 'Option A', 'votes': 3},
              {'id': 'o2', 'text': 'Option B', 'votes': 1},
            ],
            'totalVotes': 4,
          },
        },
      },
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData.fromView(tester.view),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MessageBubble(
                      key: const ValueKey('shared-post-bubble'),
                      message: sharedPostMsg,
                      isMe: false,
                      isGroup: false,
                      showStatusLine: false,
                      isRunContinuation: false,
                      viewerId: 'u-me',
                      onReply: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bubbleFinder = find.byKey(const ValueKey('shared-post-bubble'));
    final glassCardFinder = find.descendant(
      of: bubbleFinder,
      matching: find.byType(FloatingGlassCard),
    );
    expect(glassCardFinder, findsOneWidget);
    expect(tester.widget<FloatingGlassCard>(glassCardFinder).showShadow, isFalse);

    final avatar = tester.widget<UserAvatar>(
      find.descendant(
        of: bubbleFinder,
        matching: find.byType(UserAvatar),
      ),
    );
    expect(avatar.size, closeTo(40.74, 0.01));

    expect(find.text('Priya Nair'), findsOneWidget);
    expect(
      find.textContaining('Design Club', findRichText: true),
      findsOneWidget,
    );

    final richText = tester.widget<RichTextView>(
      find.descendant(
        of: bubbleFinder,
        matching: find.byType(RichTextView),
      ),
    );
    expect(richText.text, 'Check out the new poster #design');

    expect(
      find.byKey(const ValueKey('shared-post-carousel-post-share-1-0')),
      findsOneWidget,
    );
    expect(
      find.byType(PollCard),
      findsOneWidget,
    );
    expect(find.text('Option A'), findsOneWidget);
    expect(find.text('Option B'), findsOneWidget);
    expect(find.text('4 votes · Choose one to see results'), findsOneWidget);
  });

  testWidgets(
      'ConversationContextMenu Clear chat invokes POST /clear instead of DELETE conversation',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages');
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Alice Verma'));
    await tester.pumpAndSettle();
    expect(find.text('Clear chat'), findsOneWidget);

    await tester.tap(find.text('Clear chat'));
    await tester.pumpAndSettle();
    expect(find.text('Clear Chat History?'), findsOneWidget);

    await tester.tap(find.widgetWithText(ActionButton, 'Clear Chat'));
    await tester.pumpAndSettle();

    expect(env.callsContains('POST /api/messages/pub-dm-1/clear'), isTrue);
    expect(
      env.callsContains('DELETE /api/messages/pub-dm-1/conversations'),
      isFalse,
    );
  });

  testWidgets(
      'MessageContextMenu Unsend prompts confirmation sheet before calling unsend API',
      (tester) async {
    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages/alice-verma/pub-dm-1');
    await tester.pumpAndSettle();

    await tester.longPress(find.text('On my way now!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unsend'));
    await tester.pumpAndSettle();

    expect(find.text('Unsend message?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(env.callsContains('DELETE /api/messages/msg/m-own-latest'), isFalse);

    await tester.longPress(find.text('On my way now!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unsend'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionButton, 'Unsend'));
    await tester.pumpAndSettle();

    expect(env.callsContains('DELETE /api/messages/msg/m-own-latest'), isTrue);
  });

  testWidgets(
      'ChatInputBar suggests @everyone in group chats and displays >=4500/5000 counter pill',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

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
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ChatInputBar(
                  conversationKey: 'c_grp1',
                  resolvedConversationId: 'c_grp1',
                  isGroup: true,
                  canSend: true,
                  viewerId: 'u-me',
                  onDismissReply: () {},
                  onSendText: (_, _) async => true,
                  onSendMedia: ({
                    required bytes,
                    required filename,
                    required contentType,
                    required isVideo,
                    localPath,
                  }) async {},
                  onSendVoice: () async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '@ev');
    await tester.pump();
    expect(find.text('@everyone'), findsOneWidget);
    await tester.tap(find.text('@everyone'));
    await tester.pump();
    final afterMention =
        tester.widget<EditableText>(find.byType(EditableText)).controller.text;
    expect(afterMention, '@everyone ');

    final longText = 'a' * 4505;
    await tester.enterText(find.byType(EditableText), longText);
    await tester.pump();
    expect(find.text('4505/5000'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'b' * 5050);
    await tester.pump();
    expect(find.text('5000/5000'), findsOneWidget);
  });

  testWidgets(
      'MessageList renders skeleton on loading, offline copy when uncached, and ChatScreen Find in chat',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: MessageList(
              messages: const <ChatMessage>[],
              viewerId: 'u-me',
              isGroup: false,
              hasMoreOlder: false,
              loading: true,
              loadingOlder: false,
              highlightedMessageId: null,
              bottomClearance: 60,
              topClearance: 60,
              onLoadOlder: () async => false,
              onNearBottomChanged: (_) {},
              onReply: (_) {},
              onUnsend: (_) {},
              onDeleteForMe: (_) {},
              onRetry: (_) {},
              onJumpToMessage: (_) {},
              onOpenMedia: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Skeleton), findsWidgets);

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: MessageList(
              messages: const <ChatMessage>[],
              viewerId: 'u-me',
              isGroup: false,
              hasMoreOlder: false,
              loading: false,
              loadingOlder: false,
              online: false,
              highlightedMessageId: null,
              bottomClearance: 60,
              topClearance: 60,
              onLoadOlder: () async => false,
              onNearBottomChanged: (_) {},
              onReply: (_) {},
              onUnsend: (_) {},
              onDeleteForMe: (_) {},
              onRetry: (_) {},
              onJumpToMessage: (_) {},
              onOpenMedia: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.text('You’re offline. Connect to the internet to load messages.'),
      findsOneWidget,
    );

    final env = await _pumpMessagesApp(tester);
    env.router.go('/messages/alice-verma/pub-dm-1');
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find in chat'));
    await tester.pumpAndSettle();

    expect(find.text('0 of 0'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'library');
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
  });

  testWidgets(
      'Shared post preview caps width to MessageBubble maxWidth, removes shadow, scales media dynamically, and decodes with ResizeImagePolicy.fit',
      (tester) async {
    usePhone(tester, width: 390, height: 844, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final store = _MemorySessionStore();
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
                userAgent: 'Meetifyy/test (Android)',
              ),
              credentials: store,
              onSessionExpired: () {},
              adapter: _MessagesMockAdapter(
                conversations: const [],
                histories: const {},
                posts: const {
                  'post-land-1': {
                    'id': 'post-land-1',
                    'content': 'Wide landscape shot',
                    'authorId': 'u-priya',
                    'author': {'id': 'u-priya', 'username': 'priya', 'displayName': 'Priya Nair', 'avatar': null},
                    'createdAt': '2026-11-23T07:30:00.000Z',
                    'media': <Object?>[],
                    'community': null,
                  },
                },
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final landscapePostMsg = ChatMessage(
      id: 'm-post-landscape',
      conversationId: 'c1',
      senderId: 'u-other',
      senderName: 'Priya',
      from: 'them',
      createdAt: '2026-11-23T08:05:00.000Z',
      timestamp: DateTime(2026, 11, 23, 13, 35).millisecondsSinceEpoch,
      inviteData: const {
        'type': 'postShare',
        'post': {
          'id': 'post-land-1',
          'authorDisplayName': 'Priya Nair',
          'authorUsername': 'priya',
          'text': 'Wide landscape shot',
          'media': [
            {'url': 'posts/wide.webp', 'width': 1600, 'height': 900},
          ],
        },
      },
    );

    final portraitPostMsg = ChatMessage(
      id: 'm-post-portrait',
      conversationId: 'c1',
      senderId: 'u-me',
      senderName: 'Aarav Sharma',
      from: 'me',
      createdAt: '2026-11-23T08:06:00.000Z',
      timestamp: DateTime(2026, 11, 23, 13, 36).millisecondsSinceEpoch,
      inviteData: const {
        'type': 'postShare',
        'post': {
          'id': 'post-port-1',
          'authorDisplayName': 'Aarav Sharma',
          'authorUsername': 'aarav',
          'text': 'Tall portrait shot',
          'media': [
            {'url': 'posts/tall.webp', 'width': 900, 'height': 1200},
          ],
        },
      },
    );

    final inlinePostMsg = ChatMessage(
      id: 'm-post-inline',
      conversationId: 'c1',
      senderId: 'u-other',
      senderName: 'Priya',
      from: 'them',
      text: 'Check this one out!',
      createdAt: '2026-11-23T08:07:00.000Z',
      timestamp: DateTime(2026, 11, 23, 13, 37).millisecondsSinceEpoch,
      inviteData: const {
        'type': 'postShare',
        'post': {
          'id': 'post-inline-1',
          'authorDisplayName': 'Priya Nair',
          'authorUsername': 'priya',
          'text': 'Inline post body',
        },
      },
    );

    final postReplyMsg = ChatMessage(
      id: 'm-post-reply',
      conversationId: 'c1',
      senderId: 'u-me',
      senderName: 'Aarav Sharma',
      from: 'me',
      text: 'Great shot!',
      createdAt: '2026-11-23T08:08:00.000Z',
      timestamp: DateTime(2026, 11, 23, 13, 38).millisecondsSinceEpoch,
      replyTo: const MessageReplyTo(
        id: 'm-post-landscape',
        shareType: 'post',
        shareId: 'post-land-1',
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData.fromView(tester.view),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.light,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MessageBubble(
                      key: const ValueKey('bubble-landscape'),
                      message: landscapePostMsg,
                      isMe: false,
                      isGroup: false,
                      showStatusLine: false,
                      isRunContinuation: false,
                      viewerId: 'u-me',
                      onReply: () {},
                    ),
                    MessageBubble(
                      key: const ValueKey('bubble-portrait'),
                      message: portraitPostMsg,
                      isMe: true,
                      isGroup: false,
                      showStatusLine: false,
                      isRunContinuation: false,
                      viewerId: 'u-me',
                      onReply: () {},
                    ),
                    MessageBubble(
                      key: const ValueKey('bubble-inline'),
                      message: inlinePostMsg,
                      isMe: false,
                      isGroup: false,
                      showStatusLine: false,
                      isRunContinuation: false,
                      viewerId: 'u-me',
                      onReply: () {},
                    ),
                    MessageBubble(
                      key: const ValueKey('bubble-reply'),
                      message: postReplyMsg,
                      isMe: true,
                      isGroup: false,
                      showStatusLine: false,
                      isRunContinuation: false,
                      viewerId: 'u-me',
                      onReply: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final maxBubbleWidth = math.min(390 * 0.78, 326.0);

    // Every SignedChatImage must preserve aspect ratio with ResizeImagePolicy.fit.
    final chatImages = tester.widgetList<Image>(
      find.descendant(
        of: find.byType(SignedChatImage),
        matching: find.byType(Image),
      ),
    );
    expect(chatImages, isNotEmpty);
    for (final img in chatImages) {
      expect(img.image, isA<ResizeImage>());
      final resized = img.image as ResizeImage;
      expect(resized.policy, ResizeImagePolicy.fit);
    }

    // All shared post preview FloatingGlassCards must disable outer drop shadow.
    for (final keyName in const [
      'bubble-landscape',
      'bubble-portrait',
      'bubble-inline',
      'bubble-reply',
    ]) {
      final cardFinder = find.descendant(
        of: find.byKey(ValueKey(keyName)),
        matching: find.byType(FloatingGlassCard),
      );
      expect(cardFinder, findsOneWidget);
      expect(tester.widget<FloatingGlassCard>(cardFinder).showShadow, isFalse);
    }

    // Width matches regular MessageBubble maximum width (inline deducts bubble chrome padding).
    final landscapeCardSize = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('bubble-landscape')),
        matching: find.byType(FloatingGlassCard),
      ),
    );
    final portraitCardSize = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('bubble-portrait')),
        matching: find.byType(FloatingGlassCard),
      ),
    );
    final inlineCardSize = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('bubble-inline')),
        matching: find.byType(FloatingGlassCard),
      ),
    );
    expect(landscapeCardSize.width, lessThanOrEqualTo(maxBubbleWidth + 0.01));
    expect(portraitCardSize.width, lessThanOrEqualTo(maxBubbleWidth + 0.01));
    expect(
      inlineCardSize.width,
      lessThanOrEqualTo(maxBubbleWidth - 28.0 + 0.01),
    );

    // 16:9 landscape and 3:4 portrait media preserve their natural aspect ratio.
    final landscapeMediaFrameSize = tester.getSize(
      find
          .ancestor(
            of: find.descendant(
              of: find.byKey(const ValueKey('bubble-landscape')),
              matching: find.byType(SignedChatImage),
            ),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(
      landscapeMediaFrameSize.width / landscapeMediaFrameSize.height,
      closeTo(16 / 9, 0.02),
    );
    expect(
      landscapeMediaFrameSize.width,
      closeTo(landscapeCardSize.width - 27.0, 0.5),
    );

    final portraitMediaFrameSize = tester.getSize(
      find
          .ancestor(
            of: find.descendant(
              of: find.byKey(const ValueKey('bubble-portrait')),
              matching: find.byType(SignedChatImage),
            ),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(
      portraitMediaFrameSize.width / portraitMediaFrameSize.height,
      closeTo(3 / 4, 0.02),
    );
    expect(
      portraitMediaFrameSize.height,
      lessThanOrEqualTo((portraitCardSize.width - 27.0) * 1.25 + 0.01),
    );

    await tester.pumpAndSettle();
  });
}

extension on ({ProviderContainer container, GoRouter router, _MessagesMockAdapter adapter}) {
  bool callsContains(String value) => adapter.calls.contains(value);
}
