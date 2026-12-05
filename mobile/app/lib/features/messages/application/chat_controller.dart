import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/media/voice_recorder.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/network/offline_guard.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/app_directories.dart';
import '../../../core/storage/messages_store.dart';
import '../domain/group_membership.dart';
import '../domain/send_failure.dart';
import '../domain/unsend_window.dart';
import 'conversations_controller.dart';
import 'outbox_controller.dart';
import 'typing_controller.dart';

const int chatHistoryPageSize = 50;
const int maxJumpToMessagePages = 15;

@immutable
class ChatTarget {
  const ChatTarget({
    required this.routeKey,
    this.draftUserId,
  });

  /// Canonical key for provider lookup: `publicId` or `draft_<userId>`.
  final String routeKey;
  final String? draftUserId;

  bool get isDraft =>
      (draftUserId != null && draftUserId!.isNotEmpty) ||
      routeKey.startsWith('draft_');

  String? get resolvedDraftUserId {
    if (draftUserId != null && draftUserId!.isNotEmpty) return draftUserId;
    if (routeKey.startsWith('draft_')) {
      final id = routeKey.substring('draft_'.length);
      return id.isEmpty ? null : id;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is ChatTarget &&
      other.routeKey == routeKey &&
      other.draftUserId == draftUserId;

  @override
  int get hashCode => Object.hash(routeKey, draftUserId);
}

class _PendingUploadPayload {
  _PendingUploadPayload({
    required this.bytes,
    required this.filename,
    required this.contentType,
    required this.isVideo,
    required this.isVoice,
    required this.caption,
    required this.mentions,
    this.width,
    this.height,
    this.durationSec,
    this.localMediaPath,
    this.localPosterPath,
    this.deleteLocalMediaOnDone = false,
    this.replyTo,
  });

  final CancelToken cancelToken = CancelToken();
  final Uint8List bytes;
  final String filename;
  final String contentType;
  final bool isVideo;
  final bool isVoice;
  final String caption;
  final List<PostMention> mentions;
  final int? width;
  final int? height;
  final double? durationSec;
  final String? localMediaPath;
  final String? localPosterPath;
  final bool deleteLocalMediaOnDone;
  final MessageReplyTo? replyTo;
}

@immutable
class ChatState {
  const ChatState({
    required this.conversationKey,
    this.resolvedConversationId,
    this.conversation,
    this.messages = const <ChatMessage>[],
    this.loading = false,
    this.loadingOlder = false,
    this.hasMoreOlder = false,
    this.nextCursor,
    this.error,
    this.errorIsConnection = false,
    this.replyingTo,
    this.highlightedMessageId,
    this.highlightPulseEpoch = 0,
    this.jumpingToMessage = false,
    this.dmEligibility,
    this.historyCanSend,
    this.historyIsMember,
    this.historyMembershipChangedAt,
    this.historyTargetUnavailable,
    this.participantsRead = const <ChatParticipantRead>[],
  });

  final String conversationKey;
  final String? resolvedConversationId;
  final ConversationSummary? conversation;
  final List<ChatMessage> messages;
  final bool loading;
  final bool loadingOlder;
  final bool hasMoreOlder;
  final String? nextCursor;
  final String? error;

  /// [error] is a lost connection (not a server answer): shown as offline.
  final bool errorIsConnection;
  final MessageReplyTo? replyingTo;
  final String? highlightedMessageId;
  final int highlightPulseEpoch;
  final bool jumpingToMessage;
  final DmEligibility? dmEligibility;
  final bool? historyCanSend;
  final bool? historyIsMember;
  final String? historyMembershipChangedAt;
  final bool? historyTargetUnavailable;
  final List<ChatParticipantRead> participantsRead;

  String get activeConversationId {
    if (resolvedConversationId != null && resolvedConversationId!.isNotEmpty) {
      return resolvedConversationId!;
    }
    final conv = conversation;
    if (conv != null && conv.canonicalId.isNotEmpty) return conv.canonicalId;
    return conversationKey;
  }

  ChatState copyWith({
    String? resolvedConversationId,
    ConversationSummary? conversation,
    List<ChatMessage>? messages,
    bool? loading,
    bool? loadingOlder,
    bool? hasMoreOlder,
    String? nextCursor,
    bool clearCursor = false,
    String? error,
    bool errorIsConnection = false,
    bool clearError = false,
    MessageReplyTo? replyingTo,
    bool clearReplyingTo = false,
    String? highlightedMessageId,
    int? highlightPulseEpoch,
    bool clearHighlight = false,
    bool? jumpingToMessage,
    DmEligibility? dmEligibility,
    bool? historyCanSend,
    bool? historyIsMember,
    String? historyMembershipChangedAt,
    bool? historyTargetUnavailable,
    List<ChatParticipantRead>? participantsRead,
  }) =>
      ChatState(
        conversationKey: conversationKey,
        resolvedConversationId:
            resolvedConversationId ?? this.resolvedConversationId,
        conversation: conversation ?? this.conversation,
        messages: messages ?? this.messages,
        loading: loading ?? this.loading,
        loadingOlder: loadingOlder ?? this.loadingOlder,
        hasMoreOlder: hasMoreOlder ?? this.hasMoreOlder,
        nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
        error: clearError ? null : (error ?? this.error),
        errorIsConnection: clearError ? false : (error != null ? errorIsConnection : this.errorIsConnection),
        replyingTo: clearReplyingTo ? null : (replyingTo ?? this.replyingTo),
        highlightedMessageId: clearHighlight
            ? null
            : (highlightedMessageId ?? this.highlightedMessageId),
        highlightPulseEpoch:
            highlightPulseEpoch ?? this.highlightPulseEpoch,
        jumpingToMessage: jumpingToMessage ?? this.jumpingToMessage,
        dmEligibility: dmEligibility ?? this.dmEligibility,
        historyCanSend: historyCanSend ?? this.historyCanSend,
        historyIsMember: historyIsMember ?? this.historyIsMember,
        historyMembershipChangedAt:
            historyMembershipChangedAt ?? this.historyMembershipChangedAt,
        historyTargetUnavailable:
            historyTargetUnavailable ?? this.historyTargetUnavailable,
        participantsRead: participantsRead ?? this.participantsRead,
      );
}

final chatControllerProvider =
    NotifierProvider.autoDispose.family<ChatController, ChatState, ChatTarget>(
  ChatController.new,
);

/// Manages one open DM or Group thread: pagination, draft DM creation,
/// optimistic text/media/voice sending via [OutboxController], realtime sync,
/// seen/delivered updates, unsend/delete/clear, and Spike S4 jump-to-message.
class ChatController extends Notifier<ChatState> {
  ChatController(this.target);

  final ChatTarget target;

  final _pendingUploads = <String, _PendingUploadPayload>{};
  final _cancelledClientIds = <String>{};
  final _openedChatIds = <String>{};
  final _realtimeRaceBuffer = <({ChatMessage msg, int atMs})>[];

  Timer? _markSeenDebounce;
  Timer? _highlightTimer;
  String? _lastSeenAt;
  bool _isNearBottom = true;
  bool _appForeground = true;
  bool _disposed = false;
  Future<void>? _creatingDmFuture;

  MeetifyyApi get _api => ref.read(apiProvider);
  MessagesLocalStore get _localStore => ref.read(messagesLocalStoreProvider);
  OutboxStore get _outboxStore => ref.read(outboxStoreProvider);
  String? get _viewerId => ref.read(sessionControllerProvider).user?.id;

  void _trackChatOpen(ConversationsController convNotifier, String id) {
    if (id.isEmpty) return;
    _openedChatIds.add(id);
    convNotifier.setChatOpen(id, true);
  }

  bool _readCurrentForeground() {
    try {
      final lc = WidgetsBinding.instance.lifecycleState;
      return lc == null || lc == AppLifecycleState.resumed;
    } on Object {
      return true;
    }
  }

  @override
  ChatState build() {
    _disposed = false;
    _openedChatIds.clear();
    _cancelledClientIds.clear();
    _appForeground = _readCurrentForeground();
    final convNotifier = ref.read(conversationsProvider.notifier);
    final initialConv = _resolveInitialConversation();

    if (initialConv != null && !initialConv.isDraft) {
      final canonical = initialConv.canonicalId;
      _openedChatIds.add(canonical);
      unawaited(
        Future.microtask(() {
          if (!_disposed && ref.mounted) {
            _trackChatOpen(convNotifier, canonical);
          }
        }),
      );
    } else if (!target.isDraft) {
      _openedChatIds.add(target.routeKey);
      unawaited(
        Future.microtask(() {
          if (!_disposed && ref.mounted) {
            _trackChatOpen(convNotifier, target.routeKey);
          }
        }),
      );
    }

    AppLifecycleListener? appLifecycle;
    try {
      appLifecycle = AppLifecycleListener(
        onResume: () {
          _appForeground = true;
          markSeenIfEligible(isNearBottom: _isNearBottom);
        },
        onShow: () {
          _appForeground = true;
          markSeenIfEligible(isNearBottom: _isNearBottom);
        },
        onPause: () => _appForeground = false,
        onHide: () => _appForeground = false,
      );
    } on Object {
      // Headless pure-Dart unit test environment.
    }

    ref.listen<ConversationsState>(conversationsProvider, (_, next) {
      final matched = _findMatchedConversation(
        next.items,
        resolvedConversationId: state.resolvedConversationId,
      );
      if (matched != null && matched != state.conversation) {
        final mergedMember = _mergeMembershipFromList(matched);
        if (mergedMember.canonicalId.isNotEmpty) {
          _trackChatOpen(convNotifier, mergedMember.canonicalId);
        }
        state = state.copyWith(conversation: mergedMember);
      }
    });

    final realtime = ref.watch(realtimeProvider);
    if (realtime != null) {
      final rtSub = realtime.events.listen(_onSocketEvent);
      final lcSub = realtime.lifecycle.listen((event) {
        if (event is SocketConnected) {
          _joinRooms(realtime);
          markSeenIfEligible(isNearBottom: _isNearBottom);
        }
      });
      ref.onDispose(() {
        unawaited(rtSub.cancel());
        unawaited(lcSub.cancel());
      });
    }

    final catchupSub = convNotifier.catchupMessages.listen(_onCatchupBatch);
    final catchupTruncatedSub =
        convNotifier.catchupTruncated.listen((_) => unawaited(refreshInitial()));
    final outboxSub =
        ref.read(outboxControllerProvider.notifier).outcomes.listen(_onOutboxOutcome);

    ref.listen<bool>(onlineProvider, (prev, online) {
      if (prev == false && online && !target.isDraft) {
        unawaited(refreshInitial());
      }
    });

    ref.onDispose(() {
      _disposed = true;
      appLifecycle?.dispose();
      _markSeenDebounce?.cancel();
      _highlightTimer?.cancel();
      for (final payload in _pendingUploads.values) {
        payload.cancelToken.cancel('Chat closed');
      }
      _pendingUploads.clear();
      final idsToClose = <String>{..._openedChatIds, target.routeKey};
      _openedChatIds.clear();
      unawaited(
        Future.microtask(() {
          for (final id in idsToClose) {
            convNotifier.setChatOpen(id, false);
          }
        }),
      );
      unawaited(catchupSub.cancel());
      unawaited(catchupTruncatedSub.cancel());
      unawaited(outboxSub.cancel());
    });

    final resolvedId = initialConv != null && !initialConv.isDraft
        ? initialConv.canonicalId
        : (target.isDraft ? null : target.routeKey);
    // Opened with no network: the stored messages are the first frame (no
    // skeleton, no empty note, no request that can only fail), when they can
    // be had from memory. Back online, the listener below fetches as usual.
    final stored = target.isDraft || ref.read(onlineProvider)
        ? null
        : _storedMessagesNow(resolvedId, initialConv);
    _paintedStored = stored != null;

    unawaited(Future.microtask(_initialize));

    return ChatState(
      conversationKey: target.routeKey,
      resolvedConversationId: resolvedId,
      conversation: initialConv,
      messages: stored ?? const <ChatMessage>[],
      loading: !target.isDraft && stored == null,
    );
  }

  /// Set when [build] painted the stored messages, so [_initialize] does not
  /// ask a network that is not there.
  bool _paintedStored = false;

  /// The stored messages and unsent outbox rows of this chat, from memory, or
  /// null when either store has not been read yet (then the disk path runs).
  List<ChatMessage>? _storedMessagesNow(
    String? convId,
    ConversationSummary? conv,
  ) {
    final userId = _viewerId;
    if (convId == null || convId.isEmpty || userId == null || userId.isEmpty) {
      return null;
    }
    final cached = _localStore.peekMessages(userId, convId);
    final entries = _outboxStore.peekAll(userId);
    if (cached == null || entries == null) return null;
    final aliases = <String>{
      convId,
      if (!target.isDraft && target.routeKey.isNotEmpty) target.routeKey,
      if (conv != null && !conv.isDraft) ...[
        if (conv.id.isNotEmpty) conv.id,
        if (conv.publicId.isNotEmpty) conv.publicId,
        if (conv.internalId.isNotEmpty) conv.internalId,
      ],
    };
    return _mergeAndSort([...cached, ..._restoreFromOutbox(entries, aliases)]);
  }

  ConversationSummary? _resolveInitialConversation() {
    final convState = ref.read(conversationsProvider);
    final matched = _findMatchedConversation(convState.items);
    if (matched != null) return matched;
    final draftUid = target.resolvedDraftUserId;
    if (draftUid != null) {
      final partner = convState.draftPartners[draftUid];
      if (partner != null) {
        return ConversationSummary.draftDm(targetUser: partner);
      }
    }
    return null;
  }

  ConversationSummary? _findMatchedConversation(
    List<ConversationSummary> items, {
    String? resolvedConversationId,
  }) {
    final draftUid = target.resolvedDraftUserId;
    final activeId = resolvedConversationId ?? target.routeKey;
    for (final c in items) {
      if (c.matchesId(activeId) || c.matchesId(target.routeKey)) return c;
      if (draftUid != null && !c.isGroup && c.targetUser?.id == draftUid) {
        return c;
      }
    }
    return null;
  }

  ConversationSummary _mergeMembershipFromList(ConversationSummary row) {
    if (!row.isGroup) return row;
    final resolved = newerMembership(
      (
        isMember: row.isMember,
        membershipChangedAt: row.membershipChangedAt,
      ),
      state.historyIsMember != null
          ? (
              isMember: state.historyIsMember!,
              membershipChangedAt: state.historyMembershipChangedAt,
            )
          : null,
    );
    if (resolved == null) return row;
    return row.copyWith(
      isMember: resolved.isMember,
      membershipChangedAt:
          resolved.membershipChangedAt ?? row.membershipChangedAt,
    );
  }

  List<String> _candidateIds() {
    final c = state.conversation;
    final ids = <String>{
      if (state.resolvedConversationId != null &&
          state.resolvedConversationId!.isNotEmpty)
        state.resolvedConversationId!,
      if (!target.isDraft && target.routeKey.isNotEmpty) target.routeKey,
      if (c != null && !c.isDraft && c.id.isNotEmpty) c.id,
      if (c != null && !c.isDraft && c.publicId.isNotEmpty) c.publicId,
      if (c != null && !c.isDraft && c.internalId.isNotEmpty) c.internalId,
    };
    return ids.toList();
  }

  void _joinRooms([RealtimeService? realtime]) {
    final rt = realtime ?? ref.read(realtimeProvider);
    final ids = _candidateIds();
    if (rt != null && rt.connected && ids.isNotEmpty) {
      rt.emit('conversation:join_rooms', [
        {'conversationIds': ids},
      ]);
    }
  }

  Future<void> _initialize() async {
    if (_disposed || !ref.mounted) return;
    final draftUid = target.resolvedDraftUserId;
    if (draftUid != null) {
      await _initDraftDm(draftUid);
      return;
    }
    _joinRooms();
    ref
        .read(conversationsProvider.notifier)
        .clearUnreadLocally(state.activeConversationId);
    if (_disposed || !ref.mounted) return;
    // Painted from the stored copy already: nothing to fetch with no network
    // (a failed fetch would change nothing visible anyway).
    if (_paintedStored && !ref.read(onlineProvider)) return;
    await refreshInitial();
  }

  Future<void> _initDraftDm(String draftUserId) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final existingRef = await _api.messages.lookupDm(draftUserId);
      if (_disposed || !ref.mounted) return;
      if (existingRef != null && existingRef.publicId.isNotEmpty) {
        final convNotifier = ref.read(conversationsProvider.notifier);
        _trackChatOpen(convNotifier, existingRef.publicId);
        state = state.copyWith(
          resolvedConversationId: existingRef.publicId,
          loading: true,
        );
        _joinRooms();
        convNotifier.clearUnreadLocally(existingRef.publicId);
        await refreshInitial();
        return;
      }

      final results = await (
        _api.messages.getDmEligibility(draftUserId),
        state.conversation?.targetUser == null
            ? _api.users.getById(draftUserId)
            : Future<UserProfile?>.value(null),
      ).wait;
      if (_disposed || !ref.mounted) return;

      final eligibility = results.$1;
      final profile = results.$2;
      var partner = state.conversation?.targetUser;
      if (partner == null && profile != null) {
        partner = ConversationPartner(
          id: profile.id.isNotEmpty ? profile.id : draftUserId,
          username: profile.username,
          displayName: profile.displayName,
          avatar: profile.avatar,
          verificationStatus:
              eligibility.targetEligible ? 'VERIFIED' : 'UNVERIFIED',
        );
      }
      final conv = partner != null
          ? ConversationSummary.draftDm(targetUser: partner)
          : state.conversation;
      state = state.copyWith(
        loading: false,
        dmEligibility: eligibility,
        conversation: conv,
      );
    } on ApiFailure catch (err) {
      if (_disposed || !ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: err.message.isNotEmpty ? err.message : 'Could not open conversation',
        errorIsConnection: isConnectionFailure(err),
      );
    } on Object {
      // apiProvider / ProviderException unconfigured in isolated widget tests.
      if (_disposed || !ref.mounted) return;
      state = state.copyWith(loading: false);
    }
  }

  /// Fetches initial latest page (`50` messages) and merges offline outbox +
  /// concurrent realtime arrivals (`useChatManager.js`).
  Future<void> refreshInitial() async {
    final convId = state.resolvedConversationId ??
        (target.isDraft ? null : target.routeKey);
    final userId = _viewerId;
    if (convId == null || convId.isEmpty || convId.startsWith('draft_')) return;

    final requestedAtMs = DateTime.now().millisecondsSinceEpoch;
    // A failure on screen stays up while it is retried: no skeleton between.
    if (state.messages.isEmpty && state.error == null) {
      state = state.copyWith(loading: true, clearError: true);
    }

    try {
      final page = await _api.messages.getHistory(
        convId,
        limit: chatHistoryPageSize,
      );
      if (_disposed || !ref.mounted) return;

      final normalized = [
        for (final m in page.messages)
          _applySeenStatus(
            m.status.isEmpty ? m.copyWith(status: 'sent') : m,
            page.participants,
          ),
      ];

      final outboxEntries = userId != null && userId.isNotEmpty
          ? await _outboxStore.all(userId)
          : const <OutboxEntry>[];
      if (_disposed || !ref.mounted) return;

      final aliases = <String>{convId, ..._candidateIds()};
      final restorable = _restoreFromOutbox(outboxEntries, aliases);
      final optimistic = state.messages
          .where((m) => m.isSending || m.isFailed)
          .toList(growable: false);
      final raced = _realtimeRaceBuffer
          .where((e) => e.atMs >= requestedAtMs)
          .map((e) => e.msg)
          .toList(growable: false);

      // Preserve older paginated history on reconnect when the refreshed tail
      // overlaps existing loaded messages without leaving a history gap.
      final fetchedIds = <String>{
        for (final m in normalized)
          if (m.id.isNotEmpty) m.id,
      };
      final existingLoaded =
          state.messages.where((m) => !m.isSending && !m.isFailed).toList();
      final overlapsExisting = existingLoaded.any(
        (m) => m.id.isNotEmpty && fetchedIds.contains(m.id),
      );
      var oldestFetchedMs = 0;
      for (final m in normalized) {
        final ts = _messageEpochMs(m);
        if (ts > 0 && (oldestFetchedMs == 0 || ts < oldestFetchedMs)) {
          oldestFetchedMs = ts;
        }
      }
      final preservedOlder = overlapsExisting
          ? [
              for (final m in existingLoaded)
                if ((m.id.isEmpty || !fetchedIds.contains(m.id)) &&
                    (oldestFetchedMs == 0 ||
                        _messageEpochMs(m) <= oldestFetchedMs))
                  m,
            ]
          : const <ChatMessage>[];

      final merged = _mergeAndSort([
        ...preservedOlder,
        ...normalized,
        ...raced,
        ...optimistic,
        ...restorable,
      ]);

      final hasOlderCursor = overlapsExisting && preservedOlder.isNotEmpty
          ? state.hasMoreOlder
          : (page.nextCursor != null && page.nextCursor!.isNotEmpty);
      final nextOlderCursor = overlapsExisting && preservedOlder.isNotEmpty
          ? state.nextCursor
          : page.nextCursor;

      state = state.copyWith(
        messages: merged,
        loading: false,
        hasMoreOlder: hasOlderCursor,
        nextCursor: nextOlderCursor,
        clearCursor: nextOlderCursor == null || nextOlderCursor.isEmpty,
        historyCanSend: page.canSendMessages,
        historyIsMember: page.isMember,
        historyMembershipChangedAt: page.membershipChangedAt,
        historyTargetUnavailable: page.targetUserUnavailable,
        participantsRead: page.participants,
        clearError: true,
      );

      if (userId != null && userId.isNotEmpty) {
        unawaited(_localStore.saveMessages(userId, convId, normalized));
      }

      if (page.participants.isNotEmpty) {
        final otherReads = page.participants
            .where((p) => p.userId != _viewerId && p.lastReadAt != null)
            .toList();
        for (final p in otherReads) {
          _applySeenTimestampToState(p.lastReadAt!);
        }
      }

      if (!(state.conversation?.isGroup ?? true) &&
          state.conversation?.targetUser?.id.isNotEmpty == true) {
        unawaited(_fetchDmEligibilitySilent(state.conversation!.targetUser!.id));
      }

      markSeenIfEligible(isNearBottom: _isNearBottom);
    } on ApiFailure catch (err) {
      if (_disposed || !ref.mounted) return;
      if (!ref.read(onlineProvider) &&
          state.messages.isEmpty &&
          userId != null &&
          userId.isNotEmpty) {
        final cached = await _localStore.restoreMessages(userId, convId);
        final outboxEntries = await _outboxStore.all(userId);
        if (_disposed || !ref.mounted) return;
        final restored = _restoreFromOutbox(
          outboxEntries,
          {convId, ..._candidateIds()},
        );
        state = state.copyWith(
          messages: _mergeAndSort([...cached, ...restored]),
          loading: false,
          clearError: true,
        );
        return;
      }
      state = state.copyWith(
        loading: false,
        error: err.message.isNotEmpty ? err.message : 'Could not load messages',
        errorIsConnection: isConnectionFailure(err),
      );
    } on Object {
      // apiProvider / ProviderException unconfigured in isolated widget tests.
      if (_disposed || !ref.mounted) return;
      state = state.copyWith(loading: false);
    }
  }

  Future<void> _fetchDmEligibilitySilent(String targetUserId) async {
    try {
      final elig = await _api.messages.getDmEligibility(targetUserId);
      if (!_disposed && ref.mounted) {
        state = state.copyWith(dmEligibility: elig);
      }
    } on Object {
      // Best effort.
    }
  }

  /// Loads an older page using `nextCursor` (`before`).
  Future<bool> loadOlder() async {
    final cursor = state.nextCursor;
    final convId = state.resolvedConversationId;
    if (convId == null ||
        convId.isEmpty ||
        cursor == null ||
        cursor.isEmpty ||
        state.loadingOlder ||
        state.loading ||
        !ref.read(onlineProvider)) {
      return false;
    }

    state = state.copyWith(loadingOlder: true, clearError: true);
    try {
      final page = await _api.messages.getHistory(
        convId,
        before: cursor,
        limit: chatHistoryPageSize,
      );
      if (_disposed || !ref.mounted) return false;
      final normalized = [
        for (final m in page.messages)
          _applySeenStatus(
            m.status.isEmpty ? m.copyWith(status: 'sent') : m,
            state.participantsRead,
          ),
      ];
      final merged = _mergeAndSort([...normalized, ...state.messages]);
      state = state.copyWith(
        messages: merged,
        loadingOlder: false,
        hasMoreOlder: page.nextCursor != null && page.nextCursor!.isNotEmpty,
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null || page.nextCursor!.isEmpty,
      );
      return true;
    } on ApiFailure catch (err) {
      if (_disposed || !ref.mounted) return false;
      state = state.copyWith(
        loadingOlder: false,
        error: err.message.isNotEmpty ? err.message : 'Could not load older messages',
      );
      return false;
    }
  }

  /// Fetches up to [maxJumpToMessagePages] pages until [targetMessageId] is
  /// in memory, then pulses [ChatState.highlightedMessageId] for `1800 ms`.
  Future<bool> jumpToMessage(String targetMessageId) async {
    if (targetMessageId.isEmpty) return false;
    bool containsTarget() => state.messages.any((m) => m.id == targetMessageId);
    if (!containsTarget() && state.hasMoreOlder) {
      state = state.copyWith(jumpingToMessage: true);
      try {
        for (var i = 0; i < maxJumpToMessagePages; i++) {
          if (containsTarget() || !state.hasMoreOlder || _disposed) break;
          final ok = await loadOlder();
          if (!ok) break;
        }
      } finally {
        if (!_disposed && ref.mounted) {
          state = state.copyWith(jumpingToMessage: false);
        }
      }
    }
    if (_disposed || !ref.mounted) return false;
    if (!containsTarget()) {
      ref.read(toastsProvider).notice('Original message could not be loaded');
      return false;
    }
    _highlightTimer?.cancel();
    state = state.copyWith(
      highlightedMessageId: targetMessageId,
      highlightPulseEpoch: state.highlightPulseEpoch + 1,
    );
    _highlightTimer = Timer(const Duration(milliseconds: 1600), () {
      if (!_disposed && ref.mounted) {
        state = state.copyWith(clearHighlight: true);
      }
    });
    return true;
  }

  void setReplyingTo(ChatMessage message) {
    state = state.copyWith(
      replyingTo: MessageReplyTo(
        id: message.id,
        senderId: message.senderId,
        senderName: message.senderName,
        from: message.isMe(_viewerId) ? 'me' : 'them',
        text: message.text,
        mediaUrl: message.mediaUrl,
        mediaType: message.mediaType,
        thumbnailUrl: message.thumbnailUrl,
        inviteData: message.inviteData,
        isUnsent: message.isUnsent,
      ),
    );
  }

  void clearReplyingTo() {
    state = state.copyWith(clearReplyingTo: true);
  }

  void markSeenIfEligible({required bool isNearBottom}) {
    _isNearBottom = isNearBottom;
    final convId = state.resolvedConversationId;
    if (convId == null ||
        convId.isEmpty ||
        !isNearBottom ||
        !_appForeground) {
      return;
    }
    _markSeenDebounce?.cancel();
    _markSeenDebounce = Timer(const Duration(milliseconds: 800), () {
      if (_disposed || !ref.mounted || !_appForeground || !_isNearBottom) {
        return;
      }
      final convNotifier = ref.read(conversationsProvider.notifier);
      final rt = ref.read(realtimeProvider);
      if (rt != null && rt.connected && state.messages.isNotEmpty) {
        final lastConfirmed = state.messages.lastWhere(
          (m) => !m.isSending && !m.isFailed && m.id.isNotEmpty,
          orElse: () => state.messages.last,
        );
        if (lastConfirmed.id.isNotEmpty && !lastConfirmed.isSending) {
          convNotifier.clearUnreadLocally(convId);
          rt.emit('messages:seen', [
            {
              'conversationId': convId,
              'lastMessageId': lastConfirmed.id,
            },
          ]);
          return;
        }
      }
      unawaited(convNotifier.markConversationRead(convId));
    });
  }

  /// Resolves a draft DM into a persisted conversation on first send.
  Future<String?> _ensureConversationId() async {
    final current = state.resolvedConversationId;
    if (current != null && current.isNotEmpty && !current.startsWith('draft_')) {
      return current;
    }
    final draftUserId = target.resolvedDraftUserId;
    if (draftUserId == null || draftUserId.isEmpty) return null;

    if (_creatingDmFuture != null) {
      await _creatingDmFuture;
      return state.resolvedConversationId;
    }

    final completer = Completer<void>();
    _creatingDmFuture = completer.future;
    try {
      final created = await _api.messages.createDm(draftUserId);
      if (_disposed || !ref.mounted) return created.publicId;
      final realId = created.publicId;
      final partner = state.conversation?.targetUser;
      final realConv = (state.conversation ??
              ConversationSummary.draftDm(
                targetUser: partner ??
                    ConversationPartner(id: draftUserId, username: 'user'),
              ))
          .copyWith(
        id: realId,
        publicId: realId,
        internalId: created.id.isNotEmpty ? created.id : realId,
        isDraft: false,
      );
      final convNotifier = ref.read(conversationsProvider.notifier);
      convNotifier.upsertConversation(realConv);
      _trackChatOpen(convNotifier, realId);
      state = state.copyWith(
        resolvedConversationId: realId,
        conversation: realConv,
      );
      _joinRooms();
      return realId;
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Could not start conversation',
            );
      }
      return null;
    } finally {
      _creatingDmFuture = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Sends a text message through the durable outbox.
  Future<bool> sendText(
    String rawText, {
    List<PostMention> mentions = const <PostMention>[],
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return false;
    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return false;

    final convId = await _ensureConversationId();
    if (convId == null || convId.isEmpty || _disposed || !ref.mounted) {
      return false;
    }

    ref.read(typingControllerProvider(convId).notifier).stopNow(convId);

    final replyTo = state.replyingTo;
    state = state.copyWith(clearReplyingTo: true);

    final clientId = OutboxController.generateClientId();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final createdAtIso = DateTime.now().toUtc().toIso8601String();
    final selfUser = ref.read(sessionControllerProvider).user;

    final optimistic = ChatMessage(
      id: clientId,
      conversationId: convId,
      senderId: userId,
      senderName: selfUser?.shownName ?? 'You',
      senderAvatar: selfUser?.avatar,
      from: 'me',
      createdAt: createdAtIso,
      timestamp: nowMs,
      text: trimmed,
      mentions: mentions,
      replyTo: replyTo,
      status: 'sending',
      clientId: clientId,
      tempId: clientId,
      queued: true,
    );

    _appendOptimistic(convId, optimistic);

    final input = SendMessageInput(
      conversationId: convId,
      text: trimmed,
      clientId: clientId,
      tempId: clientId,
      replyToId: replyTo?.id,
      mentions: mentions,
    );

    await _enqueue(
      convId,
      clientId,
      nowMs,
      input,
      replyToPreview: replyTo?.toJson(),
    );
    return true;
  }

  /// Sends an image or video attachment immediately with upload progress/retry.
  Future<void> sendMediaBytes({
    required Uint8List bytes,
    required String filename,
    required String contentType,
    required bool isVideo,
    String? localPath,
    String caption = '',
    List<PostMention> mentions = const <PostMention>[],
  }) async {
    if (bytes.isEmpty) {
      ref.read(toastsProvider).error(messageEmptyFileMessage);
      return;
    }
    if (isVideo && bytes.lengthInBytes > maxMessageVideoBytes) {
      ref.read(toastsProvider).error(messageVideoTooLargeMessage);
      return;
    }
    if (!isVideo && bytes.lengthInBytes > maxMessageImageBytes) {
      ref.read(toastsProvider).error(messageImageTooLargeMessage);
      return;
    }

    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return;
    final convId = await _ensureConversationId();
    if (convId == null || convId.isEmpty || _disposed || !ref.mounted) return;

    final replyTo = state.replyingTo;
    state = state.copyWith(clearReplyingTo: true);

    final clientId = OutboxController.generateClientId();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final selfUser = ref.read(sessionControllerProvider).user;

    int? width;
    int? height;
    double? durationSec;
    String? resolvedLocalPath = localPath;
    String? localPosterPath;
    var deleteTempFile = false;

    if (!isVideo) {
      try {
        final dims = await decodeImageDimensions(bytes);
        width = dims.width;
        height = dims.height;
      } on Object {
        // Non-fatal; fallback ratio used in bubble.
      }
      resolvedLocalPath ??= await _writeTempUploadFile(
        'chat_img_${clientId}_$filename',
        bytes,
      );
      if (localPath == null && resolvedLocalPath != null) {
        deleteTempFile = true;
      }
    } else {
      if (resolvedLocalPath == null || resolvedLocalPath.isEmpty) {
        resolvedLocalPath = await _writeTempUploadFile(
          'chat_vid_${clientId}_$filename',
          bytes,
        );
        if (resolvedLocalPath != null) {
          deleteTempFile = true;
        }
      }
      if (resolvedLocalPath != null && resolvedLocalPath.isNotEmpty) {
        final meta = await ref.read(videoMetadataProvider).extract(
              resolvedLocalPath,
              cacheKey: 'local:$clientId:$resolvedLocalPath',
            );
        if (meta != null) {
          if (meta.width > 0) width = meta.width;
          if (meta.height > 0) height = meta.height;
          if (meta.durationSeconds > 0) durationSec = meta.durationSeconds;
          localPosterPath = meta.thumbnailPath;
        }
      }
    }

    if (_disposed || !ref.mounted) return;

    _pendingUploads[clientId] = _PendingUploadPayload(
      bytes: bytes,
      filename: filename,
      contentType: contentType,
      isVideo: isVideo,
      isVoice: false,
      caption: caption.trim(),
      mentions: mentions,
      width: width,
      height: height,
      durationSec: durationSec,
      localMediaPath: resolvedLocalPath,
      localPosterPath: localPosterPath,
      deleteLocalMediaOnDone: deleteTempFile,
      replyTo: replyTo,
    );

    final optimistic = ChatMessage(
      id: clientId,
      conversationId: convId,
      senderId: userId,
      senderName: selfUser?.shownName ?? 'You',
      senderAvatar: selfUser?.avatar,
      from: 'me',
      createdAt: DateTime.now().toUtc().toIso8601String(),
      timestamp: nowMs,
      text: caption.trim(),
      mediaUrl: isVideo ? resolvedLocalPath : null,
      thumbnailUrl: isVideo ? localPosterPath : resolvedLocalPath,
      localMediaPath: resolvedLocalPath,
      localPosterPath: localPosterPath,
      mediaType: contentType,
      width: width,
      height: height,
      duration: durationSec,
      mentions: mentions,
      replyTo: replyTo,
      status: 'sending',
      uploadStatus: 'uploading',
      uploadProgress: 0.08,
      clientId: clientId,
      tempId: clientId,
    );

    _appendOptimistic(convId, optimistic);
    await _performMediaUploadAndEnqueue(convId, clientId);
  }

  Future<String?> _writeTempUploadFile(String name, Uint8List bytes) async {
    try {
      Directory dir;
      try {
        dir = await ref.read(appCacheDirectoryProvider)();
      } on Object {
        dir = Directory.systemTemp;
      }
      final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final file = File('${dir.path}${Platform.pathSeparator}$safeName');
      await file.writeAsBytes(bytes, flush: false);
      return file.path;
    } on Object {
      return null;
    }
  }

  /// Uploads and sends a recorded `.m4a` voice note.
  Future<void> sendVoiceTake(RecordedVoiceTake take) async {
    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return;
    final convId = await _ensureConversationId();
    if (convId == null || convId.isEmpty || _disposed || !ref.mounted) return;

    Uint8List bytes;
    try {
      bytes = await ref.read(voiceRecorderBackendProvider).readBytes(take.filePath);
    } on Object {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error('Could not read recorded audio');
      }
      return;
    }

    if (bytes.isEmpty || bytes.lengthInBytes > maxVoiceNoteBytes) {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error(
              bytes.isEmpty ? messageEmptyFileMessage : messageVoiceTooLargeMessage,
            );
      }
      return;
    }

    final replyTo = state.replyingTo;
    state = state.copyWith(clearReplyingTo: true);

    final clientId = OutboxController.generateClientId();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final selfUser = ref.read(sessionControllerProvider).user;

    _pendingUploads[clientId] = _PendingUploadPayload(
      bytes: bytes,
      filename: 'voice_$nowMs.m4a',
      contentType: take.mimeType,
      isVideo: false,
      isVoice: true,
      caption: '',
      mentions: const <PostMention>[],
      durationSec: take.durationSec,
      localMediaPath: take.filePath,
      deleteLocalMediaOnDone: true,
      replyTo: replyTo,
    );

    final optimistic = ChatMessage(
      id: clientId,
      conversationId: convId,
      senderId: userId,
      senderName: selfUser?.shownName ?? 'You',
      senderAvatar: selfUser?.avatar,
      from: 'me',
      createdAt: DateTime.now().toUtc().toIso8601String(),
      timestamp: nowMs,
      type: 'voice',
      mediaType: 'audio/mp4',
      mediaUrl: take.filePath,
      localMediaPath: take.filePath,
      duration: take.durationSec,
      replyTo: replyTo,
      status: 'sending',
      uploadStatus: 'uploading',
      uploadProgress: 0.2,
      clientId: clientId,
      tempId: clientId,
    );

    _appendOptimistic(convId, optimistic);
    await _performMediaUploadAndEnqueue(convId, clientId);
  }

  Future<void> _performMediaUploadAndEnqueue(
    String convId,
    String clientId,
  ) async {
    final pending = _pendingUploads[clientId];
    if (pending == null ||
        _cancelledClientIds.contains(clientId) ||
        pending.cancelToken.isCancelled) {
      return;
    }
    void reportProgress(int sent, int total) {
      if (_disposed ||
          !ref.mounted ||
          total <= 0 ||
          _cancelledClientIds.contains(clientId)) {
        return;
      }
      final pct = (0.08 + (sent / total).clamp(0.0, 1.0) * 0.84).clamp(0.08, 0.94);
      _patchMessage(
        clientId,
        (msg) => msg.copyWith(uploadProgress: pct),
      );
    }

    try {
      String mediaKey;
      String? thumbKey;
      int? width = pending.width;
      int? height = pending.height;
      String? mediaType = pending.contentType;

      if (pending.isVoice) {
        final uploaded = await _api.media.uploadWithFallback(
          pending.bytes,
          filename: pending.filename,
          contentType: pending.contentType,
          folder: 'voice',
          duration: pending.durationSec,
          cancel: pending.cancelToken,
          onSendProgress: reportProgress,
        );
        mediaKey = uploaded.key;
        mediaType = 'audio/mp4';
      } else if (pending.isVideo) {
        final uploaded = await _api.media.uploadWithFallback(
          pending.bytes,
          filename: pending.filename,
          contentType: pending.contentType,
          folder: 'chat',
          width: width,
          height: height,
          duration: pending.durationSec,
          cancel: pending.cancelToken,
          onSendProgress: reportProgress,
        );
        mediaKey = uploaded.key;
        if (pending.localPosterPath != null &&
            pending.localPosterPath!.isNotEmpty &&
            !_cancelledClientIds.contains(clientId) &&
            !pending.cancelToken.isCancelled) {
          try {
            final posterFile = File(pending.localPosterPath!);
            if (posterFile.existsSync()) {
              final posterBytes = await posterFile.readAsBytes();
              if (posterBytes.isNotEmpty &&
                  !_cancelledClientIds.contains(clientId) &&
                  !pending.cancelToken.isCancelled) {
                final thumbUploaded = await _api.media.uploadWithFallback(
                  posterBytes,
                  filename: 'thumb.jpg',
                  contentType: 'image/jpeg',
                  folder: 'chat',
                  width: width,
                  height: height,
                  cancel: pending.cancelToken,
                );
                thumbKey = thumbUploaded.key;
              }
            }
          } on Object {
            // Poster upload is best-effort once video upload succeeds.
          }
        }
      } else {
        final res = await uploadProcessedImage(
          mediaApi: _api.media,
          bytes: pending.bytes,
          filename: pending.filename,
          contentType: pending.contentType,
          folder: 'chat',
          maxEdge: 1440,
          thumbEdge: 400,
          maxBytes: maxMessageImageBytes,
          cancel: pending.cancelToken,
          onSendProgress: reportProgress,
        );
        mediaKey = res.media.key;
        thumbKey = res.thumbMedia?.key;
        mediaType = res.contentType;
      }

      if (_disposed ||
          !ref.mounted ||
          _cancelledClientIds.contains(clientId) ||
          pending.cancelToken.isCancelled) {
        unawaited(_api.media.discard(mediaKey));
        if (thumbKey != null) unawaited(_api.media.discard(thumbKey));
        return;
      }
      _pendingUploads.remove(clientId);

      _patchMessage(clientId, (msg) {
        width ??= msg.width;
        height ??= msg.height;
        return msg.copyWith(
          mediaUrl: mediaKey,
          thumbnailUrl: thumbKey ?? msg.thumbnailUrl,
          width: width,
          height: height,
          duration: pending.durationSec ?? msg.duration,
          mediaType: mediaType,
          clearUploadStatus: true,
          clearLocalMedia: true,
          uploadProgress: 1.0,
          queued: true,
        );
      });

      final input = SendMessageInput(
        conversationId: convId,
        text: pending.caption,
        clientId: clientId,
        tempId: clientId,
        replyToId: pending.replyTo?.id,
        mentions: pending.mentions,
        mediaUrl: mediaKey,
        mediaType: mediaType,
        thumbnailUrl: thumbKey,
        width: width,
        height: height,
        duration: pending.durationSec,
      );

      if (pending.deleteLocalMediaOnDone && pending.localMediaPath != null) {
        unawaited(
          ref
              .read(voiceRecorderBackendProvider)
              .deleteFile(pending.localMediaPath!),
        );
      }

      await _enqueue(
        convId,
        clientId,
        DateTime.now().millisecondsSinceEpoch,
        input,
        replyToPreview: pending.replyTo?.toJson(),
      );
    } on CancelledFailure {
      _pendingUploads.remove(clientId);
      return;
    } on ImageUploadException catch (err) {
      if (_disposed || !ref.mounted) return;
      _pendingUploads.remove(clientId);
      ref.read(toastsProvider).error(err.message);
      _patchMessage(
        clientId,
        (msg) => msg.copyWith(
          status: 'failed',
          uploadStatus: 'failed',
          failReason: 'rejected',
        ),
      );
    } on ApiFailure catch (err) {
      if (_disposed || !ref.mounted) return;
      if (err is CancelledFailure || _cancelledClientIds.contains(clientId)) {
        _pendingUploads.remove(clientId);
        return;
      }
      final classified = classifySendFailure(err);
      if (classified.rejected) {
        _pendingUploads.remove(clientId);
      }
      if (err.message.isNotEmpty) {
        ref.read(toastsProvider).error(err.message);
      }
      _patchMessage(
        clientId,
        (msg) => msg.copyWith(
          status: 'failed',
          uploadStatus: 'failed',
          failReason: sendFailureKey(classified.reason),
        ),
      );
    } on Object {
      if (_disposed || !ref.mounted || _cancelledClientIds.contains(clientId)) {
        return;
      }
      _patchMessage(
        clientId,
        (msg) => msg.copyWith(
          status: 'failed',
          uploadStatus: 'failed',
          failReason: 'unknown',
        ),
      );
    }
  }

  /// Cancels a failed or pending local upload, aborting in-flight HTTP bytes.
  void cancelUpload(ChatMessage message) {
    final key = message.clientId ?? message.tempId ?? message.id;
    _cancelledClientIds.add(key);
    final removed = _pendingUploads.remove(key);
    removed?.cancelToken.cancel('User cancelled upload');
    if (removed != null &&
        removed.deleteLocalMediaOnDone &&
        removed.localMediaPath != null) {
      unawaited(
        ref
            .read(voiceRecorderBackendProvider)
            .deleteFile(removed.localMediaPath!),
      );
    }
    state = state.copyWith(
      messages: state.messages
          .where((m) =>
              m.id != message.id &&
              (key.isEmpty || (m.clientId != key && m.tempId != key)))
          .toList(growable: false),
    );
  }

  /// Retries either a failed upload or a failed outbox send using the same `clientId`.
  Future<void> retryMessage(String clientId) async {
    final convId = state.activeConversationId;
    final existingMsg = _findMessage(clientId);
    if (existingMsg?.failReason == 'rejected') {
      ref.read(toastsProvider).error('This message cannot be resent');
      return;
    }
    if (_pendingUploads.containsKey(clientId)) {
      _cancelledClientIds.remove(clientId);
      _patchMessage(
        clientId,
        (msg) => msg.copyWith(
          status: 'sending',
          uploadStatus: 'uploading',
          uploadProgress: 0.1,
          clearFailReason: true,
        ),
      );
      await _performMediaUploadAndEnqueue(convId, clientId);
      return;
    }

    _patchMessage(
      clientId,
      (msg) => msg.copyWith(
        status: 'sending',
        queued: true,
        clearFailReason: true,
      ),
    );

    final revived = await ref.read(outboxControllerProvider.notifier).retry(clientId);
    if (!revived && _viewerId != null && !_disposed && ref.mounted) {
      final msg = _findMessage(clientId);
      if (msg != null &&
          (msg.mediaUrl == null || !msg.mediaUrl!.startsWith('/'))) {
        final input = SendMessageInput(
          conversationId: convId,
          text: msg.text,
          clientId: clientId,
          tempId: clientId,
          replyToId: msg.replyTo?.id,
          mentions: msg.mentions,
          mediaUrl: msg.mediaUrl,
          mediaType: msg.mediaType,
          thumbnailUrl: msg.thumbnailUrl,
          width: msg.width,
          height: msg.height,
          duration: msg.duration,
          inviteData: msg.inviteData,
        );
        await _enqueue(
          convId,
          clientId,
          DateTime.now().millisecondsSinceEpoch,
          input,
          replyToPreview: msg.replyTo?.toJson(),
        );
        return;
      }
      if (msg?.mediaUrl?.startsWith('/') == true) {
        ref
            .read(toastsProvider)
            .error('Original media file is no longer available');
      }
      _patchMessage(
        clientId,
        (m) => m.copyWith(
          status: 'failed',
          queued: false,
          failReason: m.failReason ?? 'unknown',
        ),
      );
    }
  }

  Future<void> unsendMessage(ChatMessage message) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    if (!canOfferUnsend(message)) {
      ref.read(toastsProvider).error('Messages can only be unsent within 15 minutes');
      return;
    }
    try {
      await _api.messages.unsendMessage(message.id);
      if (_disposed || !ref.mounted) return;
      _applyUnsendLocally(message.id, message.createdAt);
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error(unsendErrorMessage(err));
      }
    }
  }

  void _persistMessagesToLocalStore() {
    final uid = _viewerId;
    final convId = state.resolvedConversationId;
    if (uid == null || uid.isEmpty || convId == null || convId.isEmpty) return;
    unawaited(_localStore.saveMessages(uid, convId, state.messages));
  }

  Future<void> deleteMessageForMe(ChatMessage message) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    final previous = state.messages;
    final targetClientId = message.clientId;
    state = state.copyWith(
      messages: state.messages
          .where(
            (m) =>
                m.id != message.id &&
                (targetClientId == null ||
                    targetClientId.isEmpty ||
                    m.clientId != targetClientId),
          )
          .toList(growable: false),
    );
    try {
      await _api.messages.deleteMessageForMe(message.id);
      if (!_disposed && ref.mounted) {
        _persistMessagesToLocalStore();
        unawaited(ref.read(conversationsProvider.notifier).refresh());
      }
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        state = state.copyWith(messages: previous);
        ref.read(toastsProvider).error(
              err.message.isNotEmpty
                  ? err.message
                  : 'Could not delete message',
            );
      }
    }
  }

  Future<bool> clearChat() async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    final convId = state.resolvedConversationId;
    if (convId == null || convId.isEmpty) return false;
    try {
      await _api.messages.clearChat(convId);
      if (_disposed || !ref.mounted) return true;
      state = state.copyWith(
        messages: const <ChatMessage>[],
        hasMoreOlder: false,
        clearCursor: true,
      );
      final uid = _viewerId;
      if (uid != null && uid.isNotEmpty) {
        for (final alias in _candidateIds()) {
          unawaited(_localStore.saveMessages(uid, alias, const <ChatMessage>[]));
        }
      }
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      ref.read(toastsProvider).notice('Chat history cleared');
      return true;
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Could not clear chat',
            );
      }
      return false;
    }
  }

  void _appendOptimistic(String convId, ChatMessage optimistic) {
    state = state.copyWith(messages: _mergeAndSort([...state.messages, optimistic]));
    ref
        .read(conversationsProvider.notifier)
        .applyMessageToList(optimistic, countUnread: false);
  }

  Future<void> _enqueue(
    String convId,
    String clientId,
    int createdAtMs,
    SendMessageInput input, {
    Map<String, Object?>? replyToPreview,
  }) async {
    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return;
    final orderKey = state.conversation?.orderKey.isNotEmpty == true
        ? state.conversation!.orderKey
        : convId;
    await ref.read(outboxControllerProvider.notifier).enqueue(
          OutboxEntry(
            clientId: clientId,
            userId: userId,
            conversationId: convId,
            orderKey: orderKey,
            input: input,
            createdAtMs: createdAtMs,
            replyToPreview: replyToPreview,
          ),
        );
  }

  void _onOutboxOutcome(OutboxOutcome outcome) {
    if (_disposed || !ref.mounted) return;
    final convIds = _candidateIds().toSet();
    final e = outcome.entry;
    if (!convIds.contains(e.conversationId) && !convIds.contains(e.orderKey)) {
      return;
    }
    switch (outcome) {
      case OutboxSentOutcome(:final entry, :final serverMessage):
        _patchMessage(entry.clientId, (existing) {
          final resolved = serverMessage ?? existing;
          final wasRead = existing.status == 'read';
          final afterSeen = _lastSeenAt != null &&
              (DateTime.tryParse(resolved.createdAt)?.millisecondsSinceEpoch ?? 0) <=
                  (DateTime.tryParse(_lastSeenAt!)?.millisecondsSinceEpoch ?? 0);
          final targetStatus = _higherStatus(
            existing.status,
            (wasRead || afterSeen)
                ? 'read'
                : (resolved.status.isNotEmpty && resolved.status != 'sending'
                    ? resolved.status
                    : 'sent'),
          );
          return existing.copyWith(
            id: resolved.id.isNotEmpty ? resolved.id : existing.id,
            createdAt: resolved.createdAt.isNotEmpty
                ? resolved.createdAt
                : existing.createdAt,
            timestamp: resolved.timestamp > 0
                ? resolved.timestamp
                : existing.timestamp,
            mediaUrl: resolved.mediaUrl ?? existing.mediaUrl,
            thumbnailUrl: resolved.thumbnailUrl ?? existing.thumbnailUrl,
            width: resolved.width ?? existing.width,
            height: resolved.height ?? existing.height,
            duration: resolved.duration ?? existing.duration,
            status: targetStatus,
            queued: false,
            clearFailReason: true,
            clearUploadStatus: true,
            clearLocalMedia: true,
          );
        });
        _persistMessagesToLocalStore();
      case OutboxFailedOutcome(:final entry, :final classified):
        _patchMessage(
          entry.clientId,
          (existing) => existing.copyWith(
            status: 'failed',
            queued: false,
            failReason: sendFailureKey(classified.reason),
          ),
        );
    }
  }

  void _onCatchupBatch(List<ChatMessage> batch) {
    if (_disposed || !ref.mounted) return;
    final convIds = _candidateIds().toSet();
    final mine = [
      for (final m in batch)
        if (_messageMatchesIds(m, convIds))
          m.status.isEmpty ? m.copyWith(status: 'sent') : m,
    ];
    if (mine.isEmpty) return;
    state = state.copyWith(messages: _mergeAndSort([...state.messages, ...mine]));
  }

  void _onSocketEvent(SocketEvent event) {
    final data = event.data;
    if (data is! Map) return;
    final map = <String, Object?>{
      for (final e in data.entries) e.key.toString(): e.value,
    };
    final convIds = _candidateIds().toSet();
    if (convIds.isEmpty) return;

    switch (event.name) {
      case 'message:new':
        final msgRaw = map['message'] is Map ? map['message'] : map;
        if (JsonReader.mapOrNull(msgRaw) == null) return;
        final msg = ChatMessage.fromJson(msgRaw);
        if (!_messageMatchesIds(msg, convIds)) return;
        final normalized = msg.status.isEmpty ? msg.copyWith(status: 'sent') : msg;
        _realtimeRaceBuffer.add(
          (msg: normalized, atMs: DateTime.now().millisecondsSinceEpoch),
        );
        if (_realtimeRaceBuffer.length > 50) {
          _realtimeRaceBuffer.removeAt(0);
        }
        state = state.copyWith(
          messages: _mergeAndSort([...state.messages, normalized]),
        );
        _persistMessagesToLocalStore();
        if (!normalized.isMe(_viewerId)) {
          markSeenIfEligible(isNearBottom: _isNearBottom);
        }
      case 'message:delivered':
        final cId = map['conversationId']?.toString();
        final mId = map['messageId']?.toString();
        if (cId == null || !convIds.contains(cId) || mId == null) return;
        _patchMessage(mId, (m) {
          if (m.status == 'read' || m.isSending || m.isFailed) return m;
          return m.copyWith(status: 'delivered');
        });
      case 'messages:seen':
      case 'conversation:seen':
        final cId =
            (map['conversationId'] ?? map['realConvId'])?.toString() ?? '';
        final readerId = map['readerId']?.toString();
        final lastReadAt = map['lastReadAt']?.toString();
        if (!convIds.contains(cId) ||
            readerId == _viewerId ||
            lastReadAt == null ||
            lastReadAt.isEmpty) {
          return;
        }
        _lastSeenAt = lastReadAt;
        _applySeenTimestampToState(lastReadAt);
      case 'message:updated':
        final mId = (map['id'] ?? map['messageId'])?.toString() ?? '';
        final targetIds = [
          map['conversationId']?.toString(),
          map['publicId']?.toString(),
          map['internalId']?.toString(),
        ].whereType<String>().toSet();
        if (mId.isEmpty ||
            (targetIds.isNotEmpty && targetIds.intersection(convIds).isEmpty)) {
          return;
        }
        final isUnsent = map['state']?.toString().toUpperCase() == 'UNSENT' ||
            map['isUnsent'] == true;
        if (isUnsent) {
          _applyUnsendLocally(mId, map['createdAt']?.toString());
        }
    }
  }

  void _applyUnsendLocally(String messageId, String? createdAt) {
    final next = <ChatMessage>[
      for (final m in state.messages)
        if (m.id == messageId || m.clientId == messageId)
          m.copyWith(
            state: 'UNSENT',
            isUnsent: true,
            text: '',
            clearMedia: true,
            clearInviteData: true,
            clearReplyTo: true,
          )
        else if (m.replyTo?.id == messageId)
          m.copyWith(
            replyTo: MessageReplyTo(
              id: m.replyTo!.id,
              senderId: m.replyTo!.senderId,
              senderName: m.replyTo!.senderName,
              from: m.replyTo!.from,
              isUnsent: true,
            ),
          )
        else
          m,
    ];
    state = state.copyWith(messages: List<ChatMessage>.unmodifiable(next));
    _persistMessagesToLocalStore();
    ref.read(conversationsProvider.notifier).markUnsentInList(
          ids: _candidateIds(),
          messageId: messageId,
          createdAt: createdAt,
        );
  }

  void _applySeenTimestampToState(String lastReadAt) {
    final readMs = DateTime.tryParse(lastReadAt)?.millisecondsSinceEpoch;
    if (readMs == null) return;
    var changed = false;
    final next = <ChatMessage>[];
    for (final m in state.messages) {
      final isMe = m.isMe(_viewerId);
      final msgMs = m.timestamp > 0
          ? m.timestamp
          : (DateTime.tryParse(m.createdAt)?.millisecondsSinceEpoch ?? 0);
      if (isMe &&
          !m.isSending &&
          !m.isFailed &&
          m.status != 'read' &&
          msgMs > 0 &&
          msgMs <= readMs) {
        changed = true;
        next.add(m.copyWith(status: 'read'));
      } else {
        next.add(m);
      }
    }
    if (changed) {
      state = state.copyWith(messages: List<ChatMessage>.unmodifiable(next));
    }
  }

  ChatMessage _applySeenStatus(
    ChatMessage msg,
    List<ChatParticipantRead> participants,
  ) {
    if (!msg.isMe(_viewerId) || msg.status == 'read' || participants.isEmpty) {
      return msg;
    }
    final msgMs = msg.timestamp > 0
        ? msg.timestamp
        : (DateTime.tryParse(msg.createdAt)?.millisecondsSinceEpoch ?? 0);
    if (msgMs <= 0) return msg;
    for (final p in participants) {
      if (p.userId == _viewerId || p.lastReadAt == null) continue;
      final readMs = DateTime.tryParse(p.lastReadAt!)?.millisecondsSinceEpoch;
      if (readMs != null && msgMs <= readMs) {
        return msg.copyWith(status: 'read');
      }
    }
    return msg;
  }

  void _patchMessage(
    String idOrClientId,
    ChatMessage Function(ChatMessage) transform,
  ) {
    var changed = false;
    final next = <ChatMessage>[
      for (final m in state.messages)
        if (m.id == idOrClientId ||
            m.clientId == idOrClientId ||
            m.tempId == idOrClientId)
          (() {
            changed = true;
            return transform(m);
          })()
        else
          m,
    ];
    if (changed) {
      state = state.copyWith(messages: List<ChatMessage>.unmodifiable(next));
    }
  }

  ChatMessage? _findMessage(String idOrClientId) {
    for (final m in state.messages) {
      if (m.id == idOrClientId ||
          m.clientId == idOrClientId ||
          m.tempId == idOrClientId) {
        return m;
      }
    }
    return null;
  }

  bool _messageMatchesIds(ChatMessage msg, Set<String> convIds) =>
      convIds.contains(msg.conversationId) ||
      (msg.publicId != null && convIds.contains(msg.publicId)) ||
      (msg.internalId != null && convIds.contains(msg.internalId));

  List<ChatMessage> _restoreFromOutbox(
    List<OutboxEntry> entries,
    Set<String> aliases,
  ) {
    final out = <ChatMessage>[];
    final selfUser = ref.read(sessionControllerProvider).user;
    for (final e in entries) {
      if (!aliases.contains(e.conversationId) && !aliases.contains(e.orderKey)) {
        continue;
      }
      out.add(
        ChatMessage(
          id: e.clientId,
          conversationId: e.conversationId,
          senderId: e.userId,
          senderName: selfUser?.shownName ?? 'You',
          senderAvatar: selfUser?.avatar,
          from: 'me',
          createdAt: DateTime.fromMillisecondsSinceEpoch(e.createdAtMs)
              .toUtc()
              .toIso8601String(),
          timestamp: e.createdAtMs,
          type: (e.input.mediaType?.startsWith('audio/') ?? false)
              ? 'voice'
              : 'chat',
          text: e.input.text,
          mediaUrl: e.input.mediaUrl,
          mediaType: e.input.mediaType,
          thumbnailUrl: e.input.thumbnailUrl,
          width: e.input.width,
          height: e.input.height,
          duration: e.input.duration,
          mentions: e.input.mentions,
          inviteData: e.input.inviteData,
          replyTo: e.replyToPreview != null
              ? MessageReplyTo.fromJson(e.replyToPreview!)
              : null,
          status: e.failed ? 'failed' : 'sending',
          queued: !e.failed,
          failReason: e.failReason,
          clientId: e.clientId,
          tempId: e.clientId,
        ),
      );
    }
    return out;
  }

  static int _messageEpochMs(ChatMessage m) => m.timestamp > 0
      ? m.timestamp
      : (DateTime.tryParse(m.createdAt)?.millisecondsSinceEpoch ?? 0);

  static int _statusRank(String status) => switch (status.toLowerCase()) {
        'read' => 3,
        'delivered' => 2,
        'sent' => 1,
        'sending' => 0,
        _ => -1,
      };

  static String _higherStatus(String a, String b) =>
      _statusRank(a) >= _statusRank(b) ? a : b;

  static List<ChatMessage> _mergeAndSort(List<ChatMessage> raw) {
    final byIdentity = <String, ChatMessage>{};
    final clientIndex = <String, String>{};
    for (final m in raw) {
      final clientId = m.clientId ?? m.tempId;
      String? existingKey;
      if (byIdentity.containsKey(m.id)) {
        existingKey = m.id;
      } else if (clientId != null && clientIndex.containsKey(clientId)) {
        existingKey = clientIndex[clientId];
      }

      if (existingKey != null) {
        final prev = byIdentity[existingKey]!;
        // Server copy supersedes optimistic/sending copy while preserving
        // monotonic delivery/read progression and monotonic unsend state.
        final prevIsLocal = prev.isSending || prev.isFailed;
        final nextIsLocal = m.isSending || m.isFailed;
        final useNewer =
            (prevIsLocal && !nextIsLocal) ||
            (!prev.id.isNotEmpty && m.id.isNotEmpty) ||
            (!nextIsLocal && _statusRank(m.status) >= _statusRank(prev.status));
        var chosen = useNewer ? m : prev;
        final mergedStatus = (!prevIsLocal && !nextIsLocal)
            ? _higherStatus(prev.status, m.status)
            : chosen.status;
        final mergedUnsent = prev.isUnsent || m.isUnsent;
        if (mergedUnsent) {
          chosen = chosen.copyWith(
            state: 'UNSENT',
            isUnsent: true,
            text: '',
            clearMedia: true,
            clearInviteData: true,
            clearReplyTo: true,
            status: mergedStatus,
          );
        } else if (chosen.status != mergedStatus) {
          chosen = chosen.copyWith(status: mergedStatus);
        }
        byIdentity.remove(existingKey);
        final finalKey =
            chosen.id.isNotEmpty ? chosen.id : (clientId ?? existingKey);
        byIdentity[finalKey] = chosen;
        if (clientId != null && clientId.isNotEmpty) {
          clientIndex[clientId] = finalKey;
        }
      } else {
        final key = m.id.isNotEmpty ? m.id : (clientId ?? '');
        if (key.isEmpty) continue;
        byIdentity[key] = m;
        if (clientId != null && clientId.isNotEmpty) {
          clientIndex[clientId] = key;
        }
      }
    }

    final out = byIdentity.values.toList()
      ..sort((a, b) {
        final ta = a.timestamp > 0
            ? a.timestamp
            : (DateTime.tryParse(a.createdAt)?.millisecondsSinceEpoch ?? 0);
        final tb = b.timestamp > 0
            ? b.timestamp
            : (DateTime.tryParse(b.createdAt)?.millisecondsSinceEpoch ?? 0);
        if (ta != tb) return ta.compareTo(tb);
        return a.id.compareTo(b.id);
      });
    return List<ChatMessage>.unmodifiable(out);
  }
}
