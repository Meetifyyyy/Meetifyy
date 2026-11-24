import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

class _StubCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;

  @override
  Future<void> save(SessionTokens tokens) async {}

  @override
  Future<void> clear() async {}
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

MeetifyyApi _makeApi(_StubAdapter adapter) => MeetifyyApi(
      ApiClient(
        config: ApiConfig(
          baseUrl: Uri.parse('https://api.example.test'),
          userAgent: 'Meetifyy/test (Android)',
        ),
        credentials: _StubCredentials(),
        onSessionExpired: () {},
        adapter: adapter,
      ),
    );

void main() {
  test('MessagesApi.getConversations parses DM, departed GROUP, and query flags',
      () async {
    final adapter = _StubAdapter((options) {
      expect(options.method, 'GET');
      expect(options.path, '/api/messages');
      expect(options.queryParameters, {
        'limit': '50',
        'offset': '0',
        'eligibleOnly': 'true',
        'search': 'alice',
      });
      return _json(200, [
        {
          'id': 'pub-dm-1',
          'publicId': 'pub-dm-1',
          'internalId': '11111111-1111-1111-1111-111111111111',
          'type': 'DM',
          'isGroup': false,
          'pinned': true,
          'pinnedAt': '2026-11-22T10:00:00.000Z',
          'muted': false,
          'unreadCount': 3,
          'canSendMessages': true,
          'targetUser': {
            'id': 'u-2',
            'username': 'alice',
            'displayName': 'Alice Verma',
            'verificationStatus': 'VERIFIED',
            'isOnline': true,
            'lastActive': '2026-11-22T10:05:00.000Z',
          },
          'lastMessage': {
            'id': 'm-1',
            'createdAt': '2026-11-22T10:05:00.000Z',
            'senderId': 'u-2',
            'senderName': 'Alice Verma',
            'text': 'Hey there!',
            'type': 'chat',
          },
        },
        {
          'id': 'pub-grp-1',
          'publicId': 'pub-grp-1',
          'internalId': '22222222-2222-2222-2222-222222222222',
          'type': 'GROUP',
          'isGroup': true,
          'isMember': false,
          'leftAt': '2026-11-21T08:00:00.000Z',
          'membershipChangedAt': '2026-11-21T08:00:00.000Z',
          'name': 'Robotics Club',
          'whoCanJoin': 'APPROVAL',
          'editGroupPermission': 'EVERYONE',
          'memberCount': 0,
          'unreadCount': 0,
          'canSendMessages': false,
        },
      ]);
    });

    final api = _makeApi(adapter);
    final rows = await api.messages.getConversations(
      eligibleOnly: true,
      search: ' alice ',
    );

    expect(rows, hasLength(2));
    expect(rows[0].isGroup, isFalse);
    expect(rows[0].pinned, isTrue);
    expect(rows[0].unreadCount, 3);
    expect(rows[0].targetUser?.isOnline, isTrue);
    expect(rows[0].lastMessage?.text, 'Hey there!');
    expect(rows[1].isGroup, isTrue);
    expect(rows[1].isMember, isFalse);
    expect(rows[1].myMembershipStatus, 'LEFT');
    expect(rows[1].whoCanJoin, 'APPROVAL');
    expect(rows[1].editGroupPermission, 'EVERYONE');
    expect(rows[1].canSendMessages, isFalse);
  });

  test('MessagesApi.getUnreadSummary, getHistory, and getConversationMedia parse cleanly',
      () async {
    final adapter = _StubAdapter((options) {
      if (options.path == '/api/messages/unread-summary') {
        return _json(200, {
          'conversations': [
            {'id': 'pub-1', 'internalId': 'int-1', 'isGroup': false, 'unread': 4},
            {'id': 'pub-2', 'internalId': 'int-2', 'isGroup': true, 'unread': 2},
          ],
        });
      }
      if (options.path == '/api/messages/pub-1/media') {
        expect(options.queryParameters, {'limit': '30', 'before': 'm-50'});
        return _json(200, {
          'items': [
            {
              'messageId': 'm-9',
              'senderId': 'u-2',
              'kind': 'video',
              'mediaUrl': '/api/media/chat/v1.mp4',
              'thumbnailUrl': '/api/media/chat/v1_thumb.webp',
              'width': 720,
              'height': 1280,
              'duration': 12.4,
              'createdAt': '2026-11-22T09:00:00.000Z',
            },
          ],
          'nextCursor': '2026-11-22T09:00:00.000Z|m-9',
        });
      }
      expect(options.path, '/api/messages/pub-1');
      expect(options.queryParameters, {'limit': '50'});
      return _json(200, {
        'messages': [
          {
            'id': 'm-1',
            'conversationId': 'int-1',
            'senderId': 'u-2',
            'senderName': 'Alice',
            'from': 'them',
            'createdAt': '2026-11-22T09:00:00.000Z',
            'type': 'chat',
            'payload': {
              'text': 'Check this out @bob',
              'mentions': [
                {'userId': 'u-3', 'username': 'bob', 'start': 15, 'end': 19},
              ],
            },
            'replyTo': {
              'id': 'm-0',
              'senderId': 'u-1',
              'senderName': 'Me',
              'from': 'me',
              'text': 'Earlier msg',
              'isUnsent': false,
            },
            'status': 'read',
            'state': 'NORMAL',
          },
          {
            'id': 'm-2',
            'conversationId': 'int-1',
            'senderId': 'u-1',
            'from': 'me',
            'createdAt': '2026-11-22T09:01:00.000Z',
            'type': 'media',
            'payload': {
              'mediaUrl': '/api/media/voice/note1.m4a',
              'mediaType': 'audio',
              'duration': 42.5,
            },
            'status': 'sent',
          },
        ],
        'canSendMessages': true,
        'targetUserUnavailable': false,
        'isMember': true,
        'membershipChangedAt': '2026-11-20T00:00:00.000Z',
        'participants': [
          {'userId': 'u-2', 'lastReadAt': '2026-11-22T09:00:30.000Z'},
        ],
        'nextCursor': null,
      });
    });

    final api = _makeApi(adapter);
    final unread = await api.messages.getUnreadSummary();
    expect(unread.conversations, hasLength(2));
    expect(unread.conversations[1].isGroup, isTrue);

    final media = await api.messages.getConversationMedia('pub-1', before: 'm-50');
    expect(media.items.single.isVideo, isTrue);
    expect(media.items.single.duration, 12.4);
    expect(media.nextCursor, '2026-11-22T09:00:00.000Z|m-9');

    final history = await api.messages.getHistory('pub-1');
    expect(history.messages, hasLength(2));
    expect(history.messages[0].mentions.single.username, 'bob');
    expect(history.messages[0].replyTo?.id, 'm-0');
    expect(history.messages[1].isVoiceNote, isTrue);
    expect(history.messages[1].duration, 42.5);
    expect(history.participants.single.userId, 'u-2');
  });

  test('MessagesApi.sendDirectMessage routes c_ prefixes to /api/group-chats and maps unsend error codes',
      () async {
    final adapter = _StubAdapter((options) {
      if (options.method == 'DELETE' && options.path == '/api/messages/msg/m-old') {
        return _json(400, {
          'code': 'UNSEND_WINDOW_EXPIRED',
          'message': 'Messages can only be unsent within 15 minutes of sending',
        });
      }
      return _json(200, {
        'id': 'm-sent',
        'conversationId': options.path.contains('group-chats') ? 'camp1' : 'pub-1',
        'senderId': 'u-1',
        'createdAt': '2026-11-22T11:00:00.000Z',
        'text': 'Shared',
        'clientId': 'fwd_1',
      });
    });

    final api = _makeApi(adapter);
    await api.messages.sendDirectMessage(
      'c_camp1',
      const SendMessageInput(text: 'Shared', clientId: 'fwd_1'),
    );
    expect(adapter.requests.last.path, '/api/group-chats/camp1/messages');

    await api.messages.sendDirectMessage(
      'pub-1',
      const SendMessageInput(text: 'Shared', clientId: 'fwd_1'),
    );
    expect(adapter.requests.last.path, '/api/dm/pub-1/messages');

    await expectLater(
      () => api.messages.unsendMessage('m-old'),
      throwsA(
        isA<HttpFailure>()
            .having((e) => e.code, 'code', 'UNSEND_WINDOW_EXPIRED')
            .having((e) => e.status, 'status', 400),
      ),
    );
  });

  test('MessagesApi group management, invite preview states, DM lookup, and UsersApi.getConnections',
      () async {
    final adapter = _StubAdapter((options) {
      if (options.path == '/api/dm/lookup/u-9') {
        return _json(200, {});
      }
      if (options.path == '/api/dm/eligibility/u-9') {
        return _json(200, {
          'targetUserId': 'u-9',
          'selfEligible': true,
          'targetEligible': false,
          'messagingRestricted': false,
          'canMessage': false,
        });
      }
      if (options.path == '/api/group-chats/g-1/details') {
        return _json(200, {
          'id': 'g-1',
          'publicId': 'g-1',
          'internalId': 'int-g-1',
          'name': 'Study Squad',
          'ownerId': 'u-1',
          'myRole': 'OWNER',
          'memberDetails': [
            {'userId': 'u-1', 'role': 'OWNER', 'displayName': 'Sarthak', 'username': 'sarth'},
          ],
          'pendingRequests': [
            {
              'id': 'req-1',
              'userId': 'u-5',
              'username': 'rina',
              'displayName': 'Rina',
              'createdAt': '2026-11-22T09:30:00.000Z',
            },
          ],
        });
      }
      if (options.path == '/api/group-invites/AbCd1234EfGh') {
        return _json(200, {
          'id': 'g-1',
          'publicId': 'g-1',
          'internalId': 'int-g-1',
          'name': 'Study Squad',
          'memberCount': 12,
          'joinState': 'APPROVAL_REQUIRED',
          'invite': {'status': 'VALID', 'expiresAt': '2026-11-29T00:00:00.000Z'},
          'memberPreview': [
            {'userId': 'u-1', 'displayName': 'Sarthak', 'username': 'sarth'},
          ],
        });
      }
      if (options.path == '/api/group-chats/g-1/join') {
        return _json(200, {
          'status': 'PENDING',
          'alreadyMember': false,
          'newRequest': true,
          'conversationId': 'g-1',
          'publicId': 'g-1',
          'internalId': 'int-g-1',
        });
      }
      if (options.path == '/api/users/connections') {
        expect(options.queryParameters, {'for': 'message', 'limit': '50', 'q': 'an'});
        return _json(200, [
          {
            'id': 'u-8',
            'username': 'ananya',
            'displayName': 'Ananya',
            'contactable': false,
            'college': {'id': 'c1', 'name': 'NIT'},
          },
        ]);
      }
      return _json(200, {'success': true});
    });

    final api = _makeApi(adapter);
    expect(await api.messages.lookupDm('u-9'), isNull);

    final elig = await api.messages.getDmEligibility('u-9');
    expect(elig.canMessage, isFalse);
    expect(elig.targetEligible, isFalse);

    final details = await api.messages.getGroupDetails('g-1');
    expect(details.isOwner, isTrue);
    expect(details.pendingRequests.single.username, 'rina');

    final preview = await api.messages.getGroupInviteByCode('AbCd1234EfGh');
    expect(preview.joinState, 'APPROVAL_REQUIRED');
    expect(preview.inviteStatus, 'VALID');
    expect(preview.memberPreview.single.username, 'sarth');

    final join = await api.messages.joinOrRequestGroup('g-1', code: 'AbCd1234EfGh');
    expect(join.pending, isTrue);
    expect(join.newRequest, isTrue);

    final conn = await api.users.getConnections(query: 'an');
    expect(conn.single.contactable, isFalse);
    expect(conn.single.collegeName, 'NIT');
  });

  test('ConversationPartner copyWith, toJson, and equality preserve bio and academic fields',
      () {
    final original = ConversationPartner.fromJson({
      'id': 'u-42',
      'username': 'riya',
      'displayName': 'Riya Verma',
      'verificationStatus': 'VERIFIED',
      'isOnline': false,
      'bio': 'Distributed systems enthusiast',
      'course': 'B.Tech',
      'branch': 'CSE',
      'passingYear': 2027,
      'university': 'IIT Delhi',
    });

    final onlineCopy = original.copyWith(isOnline: true);
    expect(onlineCopy.isOnline, isTrue);
    expect(onlineCopy.bio, 'Distributed systems enthusiast');
    expect(onlineCopy.course, 'B.Tech');
    expect(onlineCopy.branch, 'CSE');
    expect(onlineCopy.passingYear, 2027);
    expect(onlineCopy.university, 'IIT Delhi');

    final roundTrip = ConversationPartner.fromJson(original.toJson());
    expect(roundTrip, equals(original));
    expect(roundTrip.hashCode, equals(original.hashCode));
    expect(original.copyWith(bio: 'Updated bio'), isNot(equals(original)));
  });
}
