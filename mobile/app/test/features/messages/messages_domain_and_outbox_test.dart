import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/media/audio_playback.dart';
import 'package:meetifyy/core/media/video_pool.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/messages_store.dart';
import 'package:meetifyy/features/messages/application/chat_controller.dart';
import 'package:meetifyy/features/messages/application/conversations_controller.dart';
import 'package:meetifyy/features/messages/application/outbox_controller.dart';
import 'package:meetifyy/features/messages/application/typing_controller.dart';
import 'package:meetifyy/features/messages/domain/conversation_url.dart';
import 'package:meetifyy/features/messages/domain/group_membership.dart';
import 'package:meetifyy/features/messages/domain/group_settings.dart';
import 'package:meetifyy/features/messages/domain/message_preview.dart';
import 'package:meetifyy/features/messages/domain/message_runs.dart';
import 'package:meetifyy/features/messages/domain/messaging_eligibility.dart';
import 'package:meetifyy/features/messages/domain/send_failure.dart';
import 'package:meetifyy/features/messages/domain/unsend_window.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

class _MemoryOutboxStore implements OutboxStore {
  final Map<String, OutboxEntry> entries = <String, OutboxEntry>{};
  int _epoch = 0;

  @override
  int get epoch => _epoch;

  @override
  List<OutboxEntry>? peekAll(String userId) => [
        for (final e in entries.values)
          if (e.userId == userId) e,
      ];

  @override
  Future<List<OutboxEntry>> all(String userId) async {
    final out = [
      for (final e in entries.values)
        if (e.userId == userId) e,
    ]..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
    return out;
  }

  @override
  Future<bool> put(OutboxEntry entry, {int? expectedEpoch}) async {
    if (expectedEpoch != null && expectedEpoch != _epoch) return false;
    entries[entry.clientId] = entry;
    return true;
  }

  @override
  Future<void> delete(String clientId) async {
    entries.remove(clientId);
  }

  @override
  Future<void> clearAll() async {
    _epoch++;
    entries.clear();
  }
}

class _FixedOnline extends OnlineStatus {
  _FixedOnline(this.value);
  bool value;

  @override
  bool build() => value;

  void setOnline(bool next) => state = next;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('conversation_url domain', () {
    test('slugifies accents and strips punctuation with fallback', () {
      expect(slugifyConversationName('Café Club!'), 'cafe-club');
      expect(slugifyConversationName('   '), 'chat');
      expect(slugifyConversationName(null), 'chat');
    });

    test('parses canonical, legacy, and draft DM routes', () {
      final canonical = parseConversationRoute('alex-ray', 'conv_123');
      expect(canonical.publicId, 'conv_123');
      expect(canonical.slug, 'alex-ray');
      expect(canonical.isLegacyFormat, isFalse);

      final legacyUuid = parseConversationRoute(
        '550e8400-e29b-41d4-a716-446655440000',
        'alex',
      );
      expect(legacyUuid.publicId, '550e8400-e29b-41d4-a716-446655440000');
      expect(legacyUuid.isLegacyFormat, isTrue);

      final draft = parseConversationRoute('new', null, {'user': 'user_9'});
      expect(draft.isDraft, isTrue);
      expect(draft.draftUserId, 'user_9');
      expect(draft.publicId, 'draft_user_9');
    });

    test('generates canonical conversation and draft URLs', () {
      const conv = ConversationSummary(
        id: 'c1',
        publicId: 'pub_1',
        internalId: 'int_1',
        isGroup: true,
        name: 'CS Study Group',
      );
      expect(generateConversationUrl(conv), '/messages/cs-study-group/pub_1');
      expect(generateDraftConversationUrl('u 42'), '/messages/new?user=u+42');
    });
  });

  group('message_runs domain', () {
    test('groups same-sender runs, emits date labels, and marks status line on latest own msg only', () {
      final t1 = DateTime(2026, 11, 22, 10, 0).millisecondsSinceEpoch;
      final t2 = DateTime(2026, 11, 22, 10, 1).millisecondsSinceEpoch;
      final t3 = DateTime(2026, 11, 23, 9, 0).millisecondsSinceEpoch;
      final now = DateTime(2026, 11, 23, 12, 0);

      final msgs = [
        ChatMessage(
          id: 'm1',
          conversationId: 'c1',
          senderId: 'me_1',
          createdAt: DateTime.fromMillisecondsSinceEpoch(t1).toIso8601String(),
          timestamp: t1,
          text: 'Hey',
        ),
        ChatMessage(
          id: 'm2',
          conversationId: 'c1',
          senderId: 'me_1',
          createdAt: DateTime.fromMillisecondsSinceEpoch(t2).toIso8601String(),
          timestamp: t2,
          text: 'You around?',
        ),
        ChatMessage(
          id: 'm3',
          conversationId: 'c1',
          senderId: 'other_1',
          createdAt: DateTime.fromMillisecondsSinceEpoch(t3).toIso8601String(),
          timestamp: t3,
          text: 'Yep!',
        ),
      ];

      final meta = computeMessageDisplayMeta(
        msgs,
        viewerId: 'me_1',
        isGroup: false,
        now: now,
      );
      expect(meta[0].dateLabel, 'Yesterday');
      expect(meta[0].isRunContinuation, isFalse);
      expect(meta[0].showStatusLine, isFalse);

      expect(meta[1].dateLabel, isNull);
      expect(meta[1].isRunContinuation, isTrue);
      expect(meta[1].showStatusLine, isTrue);

      expect(meta[2].dateLabel, 'Today');
      expect(meta[2].isRunContinuation, isFalse);
      expect(meta[2].showStatusLine, isFalse);
    });
  });

  group('unsend, failure classification, previews & group domain', () {
    test('unsend window enforces 15 minutes and error mapping', () {
      final now = DateTime(2026, 11, 23, 12, 0);
      final recent = ChatMessage(
        id: 'm1',
        conversationId: 'c1',
        senderId: 'u1',
        createdAt: now.subtract(const Duration(minutes: 10)).toIso8601String(),
        timestamp: now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
      );
      final expired = ChatMessage(
        id: 'm2',
        conversationId: 'c1',
        senderId: 'u1',
        createdAt: now.subtract(const Duration(minutes: 16)).toIso8601String(),
        timestamp: now.subtract(const Duration(minutes: 16)).millisecondsSinceEpoch,
      );

      expect(canOfferUnsend(recent, now: now), isTrue);
      expect(canOfferUnsend(expired, now: now), isFalse);
      expect(
        unsendErrorMessage(
          const HttpFailure(status: 400, message: '', code: 'UNSEND_WINDOW_EXPIRED'),
        ),
        'Messages can only be unsent within 15 minutes',
      );
    });

    test('classifySendFailure distinguishes permanent 4xx rejections from transient failures', () {
      final blocked = classifySendFailure(
        const HttpFailure(status: 403, message: 'Forbidden', code: 'NOT_A_MEMBER'),
      );
      expect(blocked.rejected, isTrue);
      expect(blocked.reason, SendFailureReason.notMember);

      final rateLimited = classifySendFailure(
        const HttpFailure(status: 429, message: 'Too many requests'),
      );
      expect(rateLimited.rejected, isFalse);
      expect(rateLimited.reason, SendFailureReason.rateLimited);

      final ackRejected = classifySendFailure({'code': 'REJECTED', 'errorCode': 'RECIPIENT_UNAVAILABLE'});
      expect(ackRejected.rejected, isTrue);
      expect(ackRejected.reason, SendFailureReason.unavailable);

      final closed = classifySendFailure({'code': 'REJECTED', 'errorCode': 'CONTACT_NOT_ACCEPTED'});
      expect(closed.reason, SendFailureReason.notAccepting);
      expect(closed.retryable, isFalse);
    });

    test('membership timestamp ordering prevents stale overwrites', () {
      expect(
        isCurrentMembership('2026-11-23T10:00:00Z', '2026-11-23T09:59:00Z'),
        isFalse,
      );
      expect(
        isCurrentMembership('2026-11-23T10:00:00Z', '2026-11-23T10:05:00Z'),
        isTrue,
      );
      final tied = newerMembership(
        (isMember: true, membershipChangedAt: '2026-11-23T10:00:00Z'),
        (isMember: false, membershipChangedAt: '2026-11-23T10:00:00Z'),
      );
      expect(tied?.isMember, isFalse);
      expect(GroupWhoCanJoin.normalize('approval required'), GroupWhoCanJoin.approval);
      expect(GroupEditPermission.normalize('all'), GroupEditPermission.everyone);
    });

    test('messaging eligibility banner precedence matches web', () {
      const blockedByMe = ConversationSummary(
        id: '1',
        publicId: '1',
        internalId: '1',
        isBlockedByMe: true,
        blocked: true,
      );
      expect(
        resolveComposerDisabledReason(conversation: blockedByMe, selfVerified: false),
        'You blocked this user. Unblock them to continue messaging.',
      );

      const groupLeft = ConversationSummary(
        id: '2',
        publicId: '2',
        internalId: '2',
        isGroup: true,
        isMember: false,
        myMembershipStatus: 'LEFT',
      );
      expect(
        resolveComposerDisabledReason(conversation: groupLeft, selfVerified: true),
        'You left this group',
      );
    });

    test('message preview formats viewer-relative group lines and share types', () {
      final postShare = conversationPreviewText(
        text: '',
        inviteData: const {'type': 'postShare'},
        isGroup: true,
        senderId: 'u1',
        viewerId: 'u1',
      );
      expect(postShare, 'You: Shared a post');
    });
  });

  group('OutboxController & unread summary integration', () {
    test('flushes FIFO per conversation and stops retrying on permanent rejection', () async {
      final store = _MemoryOutboxStore();
      final sentOrder = <String>[];
      const nowMs = 1700000000000;
      final online = _FixedOnline(true);

      final container = ProviderContainer.test(
        overrides: [
          initialSessionProvider.overrideWithValue(
            SessionState.signedIn(
              CurrentUser.fromJson({'id': 'u1', 'username': 'alex'}),
            ),
          ),
          outboxStoreProvider.overrideWithValue(store),
          onlineProvider.overrideWith(() => online),
          realtimeProvider.overrideWithValue(null),
          outboxClockProvider.overrideWithValue(() => nowMs),
          outboxSendOverrideProvider.overrideWithValue((entry) async {
            if (entry.clientId == 'c_reject') {
              return const OutboxSendFailed(
                failure: HttpFailure(status: 403, message: 'Forbidden', code: 'NOT_A_MEMBER'),
              );
            }
            sentOrder.add(entry.clientId);
            return OutboxSendOk(
              ChatMessage(
                id: 'srv_${entry.clientId}',
                conversationId: entry.conversationId,
                senderId: entry.userId,
                createdAt: DateTime.fromMillisecondsSinceEpoch(nowMs).toIso8601String(),
                timestamp: nowMs,
                text: entry.input.text,
                clientId: entry.clientId,
              ),
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final outbox = container.read(outboxControllerProvider.notifier);
      final outcomes = <OutboxOutcome>[];
      final sub = outbox.outcomes.listen(outcomes.add);
      addTearDown(sub.cancel);

      await outbox.enqueue(
        const OutboxEntry(
          clientId: 'c1',
          userId: 'u1',
          conversationId: 'conv_a',
          orderKey: 'conv_a',
          input: SendMessageInput(text: 'First', clientId: 'c1'),
          createdAtMs: nowMs,
        ),
      );
      await outbox.enqueue(
        const OutboxEntry(
          clientId: 'c2',
          userId: 'u1',
          conversationId: 'conv_a',
          orderKey: 'conv_a',
          input: SendMessageInput(text: 'Second', clientId: 'c2'),
          createdAtMs: nowMs + 1,
        ),
      );
      await outbox.enqueue(
        const OutboxEntry(
          clientId: 'c_reject',
          userId: 'u1',
          conversationId: 'conv_b',
          orderKey: 'conv_b',
          input: SendMessageInput(text: 'Blocked', clientId: 'c_reject'),
          createdAtMs: nowMs + 2,
        ),
      );

      await outbox.flush(now: true);

      expect(sentOrder, ['c1', 'c2']);
      expect(await outbox.has('c1'), isFalse);
      expect(await outbox.has('c2'), isFalse);
      final rejectedEntry = store.entries['c_reject'];
      expect(rejectedEntry?.failed, isTrue);
      expect(rejectedEntry?.failReason, 'not-member');
      expect(outcomes.whereType<OutboxFailedOutcome>().length, 1);
    });

    test('exponential retry delay matches outbox backoff schedule', () {
      expect(outboxRetryDelay(1), const Duration(seconds: 2));
      expect(outboxRetryDelay(2), const Duration(seconds: 4));
      expect(outboxRetryDelay(3), const Duration(seconds: 8));
      expect(outboxRetryDelay(12), const Duration(minutes: 5));
    });

    test('unread summary skips muted and left chats and folds unloaded unread rows', () {
      final loaded = [
        const ConversationSummary(
          id: 'c1',
          publicId: 'c1',
          internalId: 'i1',
          unreadCount: 3,
          muted: false,
        ),
        const ConversationSummary(
          id: 'c2',
          publicId: 'c2',
          internalId: 'i2',
          unreadCount: 5,
          muted: true,
        ),
        const ConversationSummary(
          id: 'c3',
          publicId: 'c3',
          internalId: 'i3',
          isGroup: true,
          isMember: false,
          myMembershipStatus: 'LEFT',
          unreadCount: 2,
        ),
      ];
      const summary = UnreadSummaryResponse(
        conversations: [
          UnreadSummaryEntry(id: 'c1', internalId: 'i1', isGroup: false, unread: 3),
          UnreadSummaryEntry(id: 'c99', internalId: 'i99', isGroup: true, unread: 4),
        ],
      );
      final totals = combineUnreadTotals(loaded, summary);
      expect(totals.dm, 3);
      expect(totals.group, 4);
      expect(totals.total, 7);
    });
  });

  group('P6 hardening & controller regression coverage', () {
    test('AudioPlaybackController.seek pauses active track when seeking an inactive voice note', () async {
      final backend = _UnitAudioBackend();
      final registry = FeedVideoRegistry();
      final ctrl = AudioPlaybackController(
        backend: backend,
        videoRegistry: registry,
      );
      addTearDown(() async {
        ctrl.dispose();
        registry.dispose();
        await backend.close();
      });

      await ctrl.togglePlay(
        id: 'voice-1',
        url: 'https://cdn.example.test/v1.m4a',
        fallbackDurationMs: 10000,
      );
      expect(ctrl.activeId, 'voice-1');

      await ctrl.seek('voice-2', 4200, durationMs: 9000);
      expect(backend.stopCount, greaterThanOrEqualTo(1));
      expect(ctrl.isPlaying, isFalse);
      expect(backend.seekPositions, isEmpty);
      expect(ctrl.positionMsFor('voice-2'), 4200);

      await ctrl.togglePlay(
        id: 'voice-2',
        url: 'https://cdn.example.test/v2.m4a',
        fallbackDurationMs: 9000,
      );
      expect(backend.plays.last.id, 'voice-2');
      expect(backend.plays.last.positionMs, 4200);
    });

    test('outboxOutcomeBusProvider and catchupSignalBusProvider survive Notifier rebuilds', () async {
      final store = _MemoryOutboxStore();
      final localStore = _UnitMessagesLocalStore();
      final adapter = _UnitHttpAdapter((opts) => _unitJson(200, <Object>[]));
      final container = _makeUnitContainer(
        outboxStore: store,
        localStore: localStore,
        adapter: adapter,
      );
      addTearDown(container.dispose);

      final outcomes = <OutboxOutcome>[];
      final outSub =
          container.read(outboxControllerProvider.notifier).outcomes.listen(outcomes.add);
      addTearDown(outSub.cancel);

      final catchups = <List<ChatMessage>>[];
      final catchSub = container
          .read(conversationsProvider.notifier)
          .catchupMessages
          .listen(catchups.add);
      addTearDown(catchSub.cancel);

      // Force Riverpod 3 Notifier rebuilds across both controllers.
      container.invalidate(outboxControllerProvider);
      container.invalidate(conversationsProvider);
      container.read(outboxControllerProvider.notifier);
      container.read(conversationsProvider.notifier);

      expect(container.read(outboxOutcomeBusProvider).isClosed, isFalse);
      expect(container.read(catchupSignalBusProvider).isClosed, isFalse);

      container.read(catchupSignalBusProvider).add(
        const CatchupMessagesBatch([
          ChatMessage(
            id: 'c-msg-1',
            conversationId: 'conv-1',
            senderId: 'u2',
            createdAt: '2026-11-23T10:00:00.000Z',
            text: 'Catchup hello',
          ),
        ]),
      );
      await Future<void>.delayed(Duration.zero);
      expect(catchups, hasLength(1));
      expect(catchups.single.single.id, 'c-msg-1');
    });

    test('ConversationsController.applyMessageToList stores raw text without double-prefixing You:', () async {
      final localStore = _UnitMessagesLocalStore();
      final adapter = _UnitHttpAdapter((opts) {
        if (opts.path == '/api/messages') {
          return _unitJson(200, [
            {
              'id': 'c_grp_1',
              'publicId': 'c_grp_1',
              'internalId': 'int-grp-1',
              'type': 'GROUP',
              'isGroup': true,
              'isMember': true,
              'name': 'Robotics',
              'canSendMessages': true,
            },
          ]);
        }
        return _unitJson(200, {'conversations': <Object>[]});
      });
      final container = _makeUnitContainer(
        localStore: localStore,
        adapter: adapter,
      );
      addTearDown(container.dispose);

      final notifier = container.read(conversationsProvider.notifier);
      await notifier.refresh();

      notifier.applyMessageToList(
        ChatMessage(
          id: 'm-grp-1',
          conversationId: 'c_grp_1',
          senderId: 'u1',
          senderName: 'Alex',
          createdAt: '2026-11-23T10:05:00.000Z',
          timestamp: DateTime(2026, 11, 23, 10, 5).millisecondsSinceEpoch,
          text: 'Hello team',
        ),
        countUnread: false,
      );

      final conv = container.read(conversationsProvider).items.single;
      expect(conv.lastMessage?.text, 'Hello team');
      expect(
        conversationPreviewText(
          text: conv.lastMessage?.text ?? '',
          isGroup: conv.isGroup,
          senderId: conv.lastMessage?.senderId ?? '',
          senderName: conv.lastMessage?.senderName ?? '',
          viewerId: 'u1',
        ),
        'You: Hello team',
      );
    });

    test('a chat opened offline paints its stored messages once and never flickers', () async {
      final localStore = _UnitMessagesLocalStore();
      ChatMessage stored(String id, int ts) => ChatMessage.fromJson({
            'id': id,
            'conversationId': 'pub-dm-1',
            'senderId': 'u2',
            'createdAt': '2026-11-23T10:0$ts:00.000Z',
            'timestamp': 1700000000000 + ts * 60000,
            'text': 'stored $id',
            'status': 'read',
          });
      await localStore.saveMessages('u1', 'pub-dm-1', [stored('s-1', 0), stored('s-2', 1)]);
      final adapter = _UnitHttpAdapter((opts) => _unitJson(200, <Object>[]));
      final container = _makeUnitContainer(localStore: localStore, adapter: adapter, online: false);
      addTearDown(container.dispose);

      const target = ChatTarget(routeKey: 'pub-dm-1');
      final seen = <ChatState>[];
      final sub = container.listen(chatControllerProvider(target), (_, next) => seen.add(next), fireImmediately: true);
      addTearDown(sub.close);

      // The very first state already holds the stored messages: no skeleton.
      expect(seen.first.loading, isFalse);
      expect(seen.first.messages.map((m) => m.id), ['s-1', 's-2']);

      await Future<void>.delayed(const Duration(milliseconds: 300));
      for (final state in seen) {
        expect(state.loading, isFalse, reason: 'never a skeleton');
        expect(state.error, isNull, reason: 'never an error');
        expect(state.messages.map((m) => m.id), ['s-1', 's-2'], reason: 'the list never changes');
      }
      expect(adapter.calls.where((c) => c == 'GET /api/messages/pub-dm-1'), isEmpty, reason: 'no request that can only fail');
    });

    test('ChatController.deleteMessageForMe removes only the targeted server message when clientId is null', () async {
      final localStore = _UnitMessagesLocalStore();
      final adapter = _UnitHttpAdapter((opts) {
        if (opts.method == 'GET' && opts.path == '/api/messages/pub-dm-1') {
          return _unitJson(200, {
            'messages': [
              {
                'id': 'srv-1',
                'conversationId': 'pub-dm-1',
                'senderId': 'u2',
                'createdAt': '2026-11-23T10:00:00.000Z',
                'timestamp': 1700000000000,
                'text': 'First server message',
                'status': 'read',
              },
              {
                'id': 'srv-2',
                'conversationId': 'pub-dm-1',
                'senderId': 'u2',
                'createdAt': '2026-11-23T10:01:00.000Z',
                'timestamp': 1700000060000,
                'text': 'Second server message',
                'status': 'read',
              },
            ],
            'canSendMessages': true,
          });
        }
        if (opts.method == 'GET') {
          return _unitJson(200, <Object>[]);
        }
        return _unitJson(200, {'deleted': true});
      });
      final container = _makeUnitContainer(
        localStore: localStore,
        adapter: adapter,
      );
      addTearDown(container.dispose);

      const target = ChatTarget(routeKey: 'pub-dm-1');
      final sub = container.listen(chatControllerProvider(target), (_, _) {});
      addTearDown(sub.close);

      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final st = container.read(chatControllerProvider(target));
        if (!st.loading && st.messages.isNotEmpty) break;
      }
      final loaded = container.read(chatControllerProvider(target)).messages;
      expect(loaded.map((m) => m.id).toList(), ['srv-1', 'srv-2']);
      expect(loaded[0].clientId, isNull);
      expect(loaded[1].clientId, isNull);

      await container
          .read(chatControllerProvider(target).notifier)
          .deleteMessageForMe(loaded.first);

      final remaining = container.read(chatControllerProvider(target)).messages;
      expect(remaining.map((m) => m.id).toList(), ['srv-2']);
      expect(adapter.calls, contains('DELETE /api/messages/msg/srv-1/for-me'));
    });

    test('ChatController monotonic merge preserves read status and isUnsent against stale events', () async {
      final socket = _UnitSocket(() async => const {'token': 't', 'sessionId': 's'});
      addTearDown(socket.dispose);
      final localStore = _UnitMessagesLocalStore();
      final adapter = _UnitHttpAdapter((opts) {
        if (opts.method == 'GET' && opts.path == '/api/messages/pub-dm-1') {
          return _unitJson(200, {
            'messages': [
              {
                'id': 'srv-read',
                'conversationId': 'pub-dm-1',
                'senderId': 'u1',
                'createdAt': '2026-11-23T10:00:00.000Z',
                'timestamp': 1700000000000,
                'text': 'Already read',
                'status': 'read',
              },
              {
                'id': 'srv-unsent',
                'conversationId': 'pub-dm-1',
                'senderId': 'u1',
                'createdAt': '2026-11-23T10:01:00.000Z',
                'timestamp': 1700000060000,
                'text': 'This message was unsent',
                'state': 'UNSENT',
                'isUnsent': true,
              },
            ],
            'canSendMessages': true,
          });
        }
        return _unitJson(200, <Object>[]);
      });

      final container = _makeUnitContainer(
        localStore: localStore,
        adapter: adapter,
        socket: socket,
      );
      addTearDown(container.dispose);
      container.read(realtimeProvider);

      const target = ChatTarget(routeKey: 'pub-dm-1');
      final sub = container.listen(chatControllerProvider(target), (_, _) {});
      addTearDown(sub.close);
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final st = container.read(chatControllerProvider(target));
        if (!st.loading && st.messages.isNotEmpty) break;
      }

      // Push stale status downgrade & stale non-unsent duplicate via socket.
      socket.push('message:delivered', {
        'conversationId': 'pub-dm-1',
        'messageId': 'srv-read',
      });
      socket.push('message:new', {
        'id': 'srv-unsent',
        'conversationId': 'pub-dm-1',
        'senderId': 'u1',
        'createdAt': '2026-11-23T10:01:00.000Z',
        'timestamp': 1700000060000,
        'text': 'Stale resurrected body',
        'state': 'NORMAL',
        'isUnsent': false,
        'status': 'sent',
      });
      socket.push('message:new', {
        'id': 'srv-read',
        'conversationId': 'pub-dm-1',
        'senderId': 'u1',
        'createdAt': '2026-11-23T10:00:00.000Z',
        'timestamp': 1700000000000,
        'text': 'Already read',
        'status': 'sent',
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final msgs = container.read(chatControllerProvider(target)).messages;
      final readMsg = msgs.firstWhere((m) => m.id == 'srv-read');
      final unsentMsg = msgs.firstWhere((m) => m.id == 'srv-unsent');
      expect(readMsg.status, 'read');
      expect(unsentMsg.isUnsent, isTrue);
    });

    test('conversationTypingProvider isolates conversations and deduplicates via TypingAliasKey', () async {
      final socket = _UnitSocket(() async => const {'token': 't', 'sessionId': 's'});
      addTearDown(socket.dispose);
      final container = _makeUnitContainer(
        localStore: _UnitMessagesLocalStore(),
        adapter: _UnitHttpAdapter((_) => _unitJson(200, <Object>[])),
        socket: socket,
      );
      addTearDown(container.dispose);
      container.read(realtimeProvider);

      final keyA1 = typingAliasKey('c-1', 'pub-1');
      final keyA2 = typingAliasKey('c-1', 'pub-1');
      final keyB = typingAliasKey('c-2', 'pub-2');
      expect(keyA1, equals(keyA2));
      expect(keyA1.hashCode, equals(keyA2.hashCode));

      var updatesA = 0;
      var updatesB = 0;
      final subA = container.listen<TypingSummary>(
        conversationTypingProvider(keyA1),
        (_, _) => updatesA++,
        fireImmediately: true,
      );
      final subB = container.listen<TypingSummary>(
        conversationTypingProvider(keyB),
        (_, _) => updatesB++,
        fireImmediately: true,
      );
      addTearDown(subA.close);
      addTearDown(subB.close);

      expect(updatesA, 1);
      expect(updatesB, 1);

      socket.push('typing:start', {
        'conversationId': 'c-1',
        'userId': 'u-other',
        'displayName': 'Samaira',
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(container.read(conversationTypingProvider(keyA2)).firstName, 'Samaira');
      expect(container.read(conversationTypingProvider(keyA2)).count, 1);
      expect(updatesA, 2);
      expect(updatesB, 1);
    });
  });
}

ResponseBody _unitJson(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ProviderContainer _makeUnitContainer({
  OutboxStore? outboxStore,
  required MessagesLocalStore localStore,
  required _UnitHttpAdapter adapter,
  _UnitSocket? socket,
  bool online = true,
}) {
  final sessionStore = _UnitSessionStore();
  return ProviderContainer(
    overrides: [
      initialSessionProvider.overrideWithValue(
        SessionState.signedIn(
          CurrentUser.fromJson({
            'id': 'u1',
            'username': 'alex',
            'verificationStatus': 'VERIFIED',
          }),
        ),
      ),
      sessionStoreProvider.overrideWithValue(sessionStore),
      outboxStoreProvider.overrideWithValue(outboxStore ?? _MemoryOutboxStore()),
      messagesLocalStoreProvider.overrideWithValue(localStore),
      onlineProvider.overrideWith(() => _FixedOnline(online)),
      if (socket != null)
        socketFactoryProvider.overrideWithValue((_) => socket)
      else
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
            credentials: sessionStore,
            onSessionExpired: () {},
            adapter: adapter,
          ),
        ),
      ),
    ],
  );
}

class _UnitSessionStore implements SessionStore {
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

class _UnitMessagesLocalStore implements MessagesLocalStore {
  final Map<String, List<ConversationSummary>> _convs = {};
  final Map<String, List<ChatMessage>> _msgs = {};
  final Map<String, String> _syncIso = {};

  @override
  Future<List<ConversationSummary>> restoreConversations(String userId) async =>
      _convs[userId] ?? const <ConversationSummary>[];

  @override
  Future<void> saveConversations(
    String userId,
    List<ConversationSummary> items,
  ) async {
    _convs[userId] = items;
  }

  @override
  List<ChatMessage>? peekMessages(String userId, String conversationKey) =>
      _msgs['$userId::$conversationKey'] ?? const <ChatMessage>[];

  @override
  Future<List<ChatMessage>> restoreMessages(
    String userId,
    String conversationKey,
  ) async =>
      _msgs['$userId::$conversationKey'] ?? const <ChatMessage>[];

  @override
  Future<void> saveMessages(
    String userId,
    String conversationKey,
    List<ChatMessage> messages,
  ) async {
    _msgs['$userId::$conversationKey'] = messages;
  }

  @override
  Future<String?> readLastSyncIso(String userId) async => _syncIso[userId];

  @override
  Future<void> writeLastSyncIso(String userId, String iso) async {
    _syncIso[userId] = iso;
  }

  @override
  Future<void> clear() async {
    _convs.clear();
    _msgs.clear();
    _syncIso.clear();
  }
}

class _UnitHttpAdapter implements HttpClientAdapter {
  _UnitHttpAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<String> calls = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add('${options.method.toUpperCase()} ${options.path}');
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _UnitSocket implements SocketClient {
  _UnitSocket(this.auth);

  @override
  final SocketAuth auth;

  final _events = StreamController<SocketEvent>.broadcast();
  final _lifecycle = StreamController<SocketLifecycle>.broadcast();

  @override
  SocketStatus status = SocketStatus.connected;
  @override
  bool active = true;
  @override
  bool gaveUp = false;

  @override
  Stream<SocketEvent> get events => _events.stream;
  @override
  Stream<SocketLifecycle> get lifecycle => _lifecycle.stream;
  @override
  bool get connected => status == SocketStatus.connected;

  @override
  void connect() {}
  @override
  void disconnect() {}

  void push(String name, Object? data) => _events.add(SocketEvent(name, [data]));

  @override
  Future<void> dispose() async {
    await _events.close();
    await _lifecycle.close();
  }

  @override
  void emit(String event, [List<Object?> args = const []]) {}

  @override
  Future<List<Object?>> emitWithAck(
    String event, [
    List<Object?> args = const [],
    Duration? timeout,
  ]) async =>
      const [];

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _UnitAudioBackend implements AudioPlaybackBackend {
  final _events = StreamController<AudioPlaybackEvent>.broadcast();
  int stopCount = 0;
  final List<int> seekPositions = <int>[];
  final List<({String id, String url, int positionMs})> plays = [];

  @override
  Stream<AudioPlaybackEvent> get events => _events.stream;

  @override
  Future<void> play({
    required String id,
    required String url,
    required double speed,
    required int positionMs,
  }) async {
    plays.add((id: id, url: url, positionMs: positionMs));
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> seekTo(int positionMs) async {
    seekPositions.add(positionMs);
  }

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> stop() async {
    stopCount++;
  }

  Future<void> close() => _events.close();
}
