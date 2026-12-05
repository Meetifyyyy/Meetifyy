import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/lifecycle/app_idle.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/network/offline_guard.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/messages_store.dart';
import '../domain/group_membership.dart';
import '../domain/message_preview.dart';
import 'outbox_controller.dart';

/// Page size matching `useMessages.js` (`CONVERSATION_LIST_PAGE`).
const int conversationListPageSize = 50;

/// Maximum pinned conversations allowed (`DMContextMenu.jsx`).
const int maxPinnedConversations = 3;

/// How many of [list] are in the inbox. Message requests come on top of a page.
int inboxCount(List<ConversationSummary> list) => list.where((c) => !c.isRequest).length;

/// Computes unread totals for loaded conversations (`useUnreadCounts.js` `sumUnread`),
/// ignoring muted chats, message requests not accepted yet, and groups the
/// viewer is no longer a member of.
({int dm, int group, int total}) sumLoadedUnread(
  List<ConversationSummary> conversations,
) {
  var dm = 0;
  var group = 0;
  for (final c in conversations) {
    if (c.muted || c.isRequest) continue;
    if (!c.isMember ||
        c.myMembershipStatus == 'KICKED' ||
        c.myMembershipStatus == 'LEFT') {
      continue;
    }
    final count = c.unreadCount > 0 ? c.unreadCount : 0;
    if (count == 0) continue;
    final isGroup = c.isGroup || c.id.startsWith('c_');
    if (isGroup) {
      group += count;
    } else {
      dm += count;
    }
  }
  return (dm: dm, group: group, total: dm + group);
}

/// Combines loaded unread counts with unloaded rows returned by
/// `GET /api/messages/unread-summary` (`withUnloadedUnread`).
({int dm, int group, int total}) combineUnreadTotals(
  List<ConversationSummary> conversations,
  UnreadSummaryResponse? summary,
) {
  final base = sumLoadedUnread(conversations);
  final entries = summary?.conversations;
  if (entries == null || entries.isEmpty) return base;
  final loadedIds = <String>{};
  for (final c in conversations) {
    if (c.id.isNotEmpty) loadedIds.add(c.id);
    if (c.publicId.isNotEmpty) loadedIds.add(c.publicId);
    if (c.internalId.isNotEmpty) loadedIds.add(c.internalId);
  }
  var dm = base.dm;
  var group = base.group;
  for (final e in entries) {
    if (loadedIds.contains(e.id) || loadedIds.contains(e.internalId)) continue;
    final count = e.unread > 0 ? e.unread : 0;
    if (e.isGroup) {
      group += count;
    } else {
      dm += count;
    }
  }
  return (dm: dm, group: group, total: dm + group);
}

@immutable
class ConversationsState {
  const ConversationsState({
    this.items = const <ConversationSummary>[],
    this.unreadSummary,
    this.loading = false,
    this.refreshing = false,
    this.hasMore = false,
    this.loadingMore = false,
    this.error,
    this.errorIsConnection = false,
    this.hydratedFromCache = false,
    this.draftPartners = const <String, ConversationPartner>{},
    this.openChatIds = const <String>{},
  });

  final List<ConversationSummary> items;
  final UnreadSummaryResponse? unreadSummary;
  final bool loading;
  final bool refreshing;
  final bool hasMore;
  final bool loadingMore;
  final String? error;

  /// [error] is a lost connection (not a server answer): shown as offline.
  final bool errorIsConnection;
  final bool hydratedFromCache;
  final Map<String, ConversationPartner> draftPartners;
  final Set<String> openChatIds;

  ConversationsState copyWith({
    List<ConversationSummary>? items,
    UnreadSummaryResponse? unreadSummary,
    bool clearUnreadSummary = false,
    bool? loading,
    bool? refreshing,
    bool? hasMore,
    bool? loadingMore,
    String? error,
    bool errorIsConnection = false,
    bool clearError = false,
    bool? hydratedFromCache,
    Map<String, ConversationPartner>? draftPartners,
    Set<String>? openChatIds,
  }) =>
      ConversationsState(
        items: items ?? this.items,
        unreadSummary:
            clearUnreadSummary ? null : (unreadSummary ?? this.unreadSummary),
        loading: loading ?? this.loading,
        refreshing: refreshing ?? this.refreshing,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        errorIsConnection: clearError ? false : (error != null ? errorIsConnection : this.errorIsConnection),
        hydratedFromCache: hydratedFromCache ?? this.hydratedFromCache,
        draftPartners: draftPartners ?? this.draftPartners,
        openChatIds: openChatIds ?? this.openChatIds,
      );
}

/// Signal emitted on the container-scoped catch-up bus.
sealed class CatchupSignal {
  const CatchupSignal();
}

final class CatchupMessagesBatch extends CatchupSignal {
  const CatchupMessagesBatch(this.messages);
  final List<ChatMessage> messages;
}

final class CatchupTruncated extends CatchupSignal {
  const CatchupTruncated();
}

/// Container-scoped broadcast bus so Riverpod 3 [Notifier] rebuilds never
/// permanently close the catch-up stream.
final catchupSignalBusProvider = Provider<StreamController<CatchupSignal>>((ref) {
  final controller = StreamController<CatchupSignal>.broadcast();
  ref.onDispose(() => unawaited(controller.close()));
  return controller;
});

final conversationsProvider =
    NotifierProvider<ConversationsController, ConversationsState>(
  ConversationsController.new,
);

/// Total unread messages badge shown on [BottomNav].
final unreadMessagesCountProvider = Provider<int>((ref) {
  final summarySlice = ref.watch(
    conversationsProvider.select(
      (s) => (items: s.items, unreadSummary: s.unreadSummary),
    ),
  );
  final partial = inboxCount(summarySlice.items) >= conversationListPageSize;
  return combineUnreadTotals(
    summarySlice.items,
    partial ? summarySlice.unreadSummary : null,
  ).total;
});

/// Finds a cached [ConversationSummary] matching any of `id`, `publicId`, or
/// `internalId`, or checks if that conversation is currently open in UI.
({ConversationSummary? summary, bool isOpen}) lookupConversationAlertState(
  ConversationsState state,
  String conversationId,
) {
  ConversationSummary? match;
  for (final c in state.items) {
    if (c.id == conversationId ||
        c.publicId == conversationId ||
        c.internalId == conversationId) {
      match = c;
      break;
    }
  }
  final isOpen = state.openChatIds.contains(conversationId) ||
      (match != null &&
          (state.openChatIds.contains(match.id) ||
              (match.publicId.isNotEmpty &&
                  state.openChatIds.contains(match.publicId)) ||
              (match.internalId.isNotEmpty &&
                  state.openChatIds.contains(match.internalId))));
  return (summary: match, isOpen: isOpen);
}

/// Owns the conversation list, unread summary, realtime list synchronization,
/// 25 s presence heartbeat, reconnect `message:catchup` loop, and debounced
/// pin/mute mutations.
class ConversationsController extends Notifier<ConversationsState> {
  static const int _catchupMaxPages = 5;
  static const Duration _catchupAckTimeout = Duration(seconds: 15);
  static const Duration _heartbeatInterval = Duration(seconds: 25);
  static const Duration _resumeSyncMinGap = Duration(seconds: 15);
  static const Duration _catchupRetryBase = Duration(seconds: 5);
  static const Duration _catchupRetryMax = Duration(seconds: 120);
  static const Duration _prefsDebounce = Duration(milliseconds: 300);

  final _countedUnreadKeys = <String>{};
  final _appliedMemberCountKeys = <String>{};
  final _pinTimers = <String, Timer>{};
  final _muteTimers = <String, Timer>{};
  final _pendingPins = <String, ({bool pinned, String? pinnedAt})>{};
  final _pendingMutes = <String, bool>{};

  Timer? _heartbeatTimer;
  Timer? _catchupRetryTimer;
  bool _catchupRunning = false;
  bool _catchupRerun = false;
  int _catchupAttempt = 0;
  int _lastResumeSyncMs = 0;
  bool _connectedBefore = false;
  bool _prefetchedTop5 = false;
  bool _disposed = false;

  StreamController<CatchupSignal> get _catchupBus =>
      ref.read(catchupSignalBusProvider);

  Stream<List<ChatMessage>> get catchupMessages => _catchupBus.stream
      .where((e) => e is CatchupMessagesBatch)
      .cast<CatchupMessagesBatch>()
      .map((e) => e.messages);

  Stream<void> get catchupTruncated =>
      _catchupBus.stream.where((e) => e is CatchupTruncated).map((_) {});

  MeetifyyApi get _api => ref.read(apiProvider);
  MessagesLocalStore get _localStore => ref.read(messagesLocalStoreProvider);
  String? get _viewerId => ref.read(sessionControllerProvider).user?.id;

  @override
  ConversationsState build() {
    _disposed = false;
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final realtime = ref.watch(realtimeProvider);

    _countedUnreadKeys.clear();
    _appliedMemberCountKeys.clear();
    _prefetchedTop5 = false;
    _connectedBefore = realtime?.connected ?? false;

    if (realtime != null && userId != null && userId.isNotEmpty) {
      final eventSub = realtime.events.listen(_onSocketEvent);
      final lifecycleSub = realtime.lifecycle.listen((event) {
        if (event is SocketConnected) {
          _onSocketConnected(realtime);
        } else if (event is SocketDisconnected) {
          _heartbeatTimer?.cancel();
          _heartbeatTimer = null;
        }
      });
      if (realtime.connected) {
        unawaited(
          Future<void>.microtask(() {
            if (!_disposed && ref.mounted && realtime.connected) {
              _onSocketConnected(realtime);
            }
          }),
        );
      }
      ref.onDispose(() {
        unawaited(eventSub.cancel());
        unawaited(lifecycleSub.cancel());
      });
    }

    AppLifecycleListener? appLifecycle;
    try {
      appLifecycle = AppLifecycleListener(onResume: _onAppResumed);
    } on Object {
      // Non-Flutter headless unit tests may omit WidgetsBinding.
    }

    final outboxSub = ref.read(outboxControllerProvider.notifier).outcomes.listen((outcome) {
      if (outcome is OutboxSentOutcome && outcome.serverMessage != null) {
        applyMessageToList(outcome.serverMessage!, countUnread: false);
      }
    });

    ref.listen<bool>(onlineProvider, (prev, online) {
      if (prev == false && online) {
        final rt = ref.read(realtimeProvider);
        if (rt != null && rt.connected) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (nowMs - _lastResumeSyncMs >= _resumeSyncMinGap.inMilliseconds) {
            _lastResumeSyncMs = nowMs;
            unawaited(_runCatchup(rt));
          }
        }
        unawaited(refresh());
      }
    });

    ref.onDispose(() {
      _disposed = true;
      appLifecycle?.dispose();
      _heartbeatTimer?.cancel();
      _catchupRetryTimer?.cancel();
      for (final t in _pinTimers.values) {
        t.cancel();
      }
      for (final t in _muteTimers.values) {
        t.cancel();
      }
      _pinTimers.clear();
      _muteTimers.clear();
      _pendingPins.clear();
      _pendingMutes.clear();
      unawaited(outboxSub.cancel());
    });

    if (userId != null && userId.isNotEmpty) {
      unawaited(Future.microtask(() => _bootstrap(userId)));
      return const ConversationsState(loading: true);
    }
    return const ConversationsState();
  }

  void _onAppResumed() {
    if (_disposed || !ref.mounted) return;
    final userId = _viewerId;
    if (userId == null || userId.isEmpty || !ref.read(onlineProvider)) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastResumeSyncMs < _resumeSyncMinGap.inMilliseconds) return;
    _lastResumeSyncMs = nowMs;
    final rt = ref.read(realtimeProvider);
    if (rt != null && rt.connected) {
      unawaited(_runCatchup(rt));
    } else {
      unawaited(refresh());
    }
  }

  Future<void> _bootstrap(String userId) async {
    try {
      final cached = await _localStore.restoreConversations(userId);
      if (_disposed || !ref.mounted || _viewerId != userId) return;
      if (cached.isNotEmpty && state.items.isEmpty) {
        state = state.copyWith(
          items: _sortConversations(cached),
          hydratedFromCache: true,
        );
      }
    } on Object {
      // Cache restore failure does not block network fetch.
    }
    await refresh();
    await _loadUnreadSummaryOnIdle();
  }

  Future<void> _loadUnreadSummaryOnIdle() async {
    try {
      await ref.read(appIdleProvider.future);
      if (_disposed || !ref.mounted) return;
      if (inboxCount(state.items) >= conversationListPageSize ||
          state.items.isEmpty) {
        await refreshUnreadSummary();
      }
      if (!_prefetchedTop5 && !_disposed && ref.mounted) {
        _prefetchedTop5 = true;
        unawaited(_prefetchTopFive());
      }
    } on Object {
      // Non-fatal in tests or offline.
    }
  }

  Future<void> refreshUnreadSummary() async {
    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return;
    try {
      final summary = await _api.messages.getUnreadSummary();
      if (_disposed || !ref.mounted || _viewerId != userId) return;
      state = state.copyWith(unreadSummary: summary);
    } on Object {
      // Keeps existing summary count on failure.
    }
  }

  List<ConversationSummary> _applyPendingPrefs(
    List<ConversationSummary> input,
  ) {
    if (_pendingPins.isEmpty && _pendingMutes.isEmpty) return input;
    return [
      for (final c in input)
        () {
          var next = c;
          final pinOverride = _pendingPins[c.canonicalId];
          if (pinOverride != null) {
            next = next.copyWith(
              pinned: pinOverride.pinned,
              pinnedAt: pinOverride.pinnedAt,
              clearPinnedAt: !pinOverride.pinned,
            );
          }
          final muteOverride = _pendingMutes[c.canonicalId];
          if (muteOverride != null) {
            next = next.copyWith(muted: muteOverride);
          }
          return next;
        }(),
    ];
  }

  Future<void> refresh() async {
    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return;
    // A failure on screen stays up while it is retried: no skeleton between.
    final retrying = state.items.isEmpty && state.error != null;
    state = state.copyWith(
      loading: state.items.isEmpty && !retrying,
      refreshing: state.items.isNotEmpty,
      clearError: !retrying,
    );
    try {
      final fetched = await _api.messages.getConversations(
        limit: conversationListPageSize,
      );
      if (_disposed || !ref.mounted || _viewerId != userId) return;
      final sorted = _sortConversations(_applyPendingPrefs(fetched));
      state = state.copyWith(
        items: sorted,
        loading: false,
        refreshing: false,
        hasMore: inboxCount(fetched) >= conversationListPageSize,
        hydratedFromCache: false,
      );
      unawaited(_localStore.saveConversations(userId, sorted));
      _joinAllRooms(sorted);
      if (inboxCount(sorted) >= conversationListPageSize) {
        unawaited(refreshUnreadSummary());
      }
    } on ApiFailure catch (err) {
      if (_disposed || !ref.mounted || _viewerId != userId) return;
      state = state.copyWith(
        loading: false,
        refreshing: false,
        error: err.message.isNotEmpty ? err.message : 'Could not load conversations',
        errorIsConnection: isConnectionFailure(err),
      );
    } on Object {
      // apiProvider / ProviderException unconfigured in isolated widget tests.
      if (_disposed || !ref.mounted) return;
      state = state.copyWith(loading: false, refreshing: false);
    }
  }

  Future<void> loadMore() async {
    final userId = _viewerId;
    if (userId == null ||
        userId.isEmpty ||
        !state.hasMore ||
        state.loadingMore ||
        state.loading ||
        !ref.read(onlineProvider)) {
      return;
    }
    state = state.copyWith(loadingMore: true);
    try {
      final fetched = await _api.messages.getConversations(
        limit: conversationListPageSize,
        offset: inboxCount(state.items),
      );
      if (_disposed || !ref.mounted || _viewerId != userId) return;
      final merged = <ConversationSummary>[...state.items];
      for (final nextRow in fetched) {
        final existingIdx = merged.indexWhere(
          (c) =>
              c.matchesId(nextRow.canonicalId) ||
              c.matchesId(nextRow.id) ||
              c.matchesId(nextRow.internalId),
        );
        if (existingIdx >= 0) {
          merged[existingIdx] = nextRow;
        } else {
          merged.add(nextRow);
        }
      }
      final sorted = _sortConversations(_applyPendingPrefs(merged));
      state = state.copyWith(
        items: sorted,
        loadingMore: false,
        hasMore: fetched.length >= conversationListPageSize,
      );
      _joinAllRooms(fetched);
    } on Object {
      if (!_disposed && ref.mounted) {
        state = state.copyWith(loadingMore: false);
      }
    }
  }

  Future<List<ConversationSummary>> searchConversations(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <ConversationSummary>[];
    try {
      return await _api.messages.getConversations(
        limit: conversationListPageSize,
        offset: 0,
        search: trimmed,
      );
    } on Object {
      return const <ConversationSummary>[];
    }
  }

  Future<void> _prefetchTopFive() async {
    final userId = _viewerId;
    if (userId == null || userId.isEmpty || !ref.read(onlineProvider)) return;
    final top = state.items.where((c) => !c.isDraft && c.canonicalId.isNotEmpty).take(5).toList();
    for (final conv in top) {
      if (_disposed || !ref.mounted || _viewerId != userId) return;
      try {
        final existing = await _localStore.restoreMessages(userId, conv.canonicalId);
        if (existing.isNotEmpty) continue;
        final page = await _api.messages.getHistory(conv.canonicalId, limit: 20);
        if (_disposed || !ref.mounted || _viewerId != userId) return;
        await _localStore.saveMessages(userId, conv.canonicalId, page.messages);
      } on Object {
        // Prefetch is strictly opportunistic.
      }
    }
  }

  void _onSocketConnected(RealtimeService realtime) {
    _joinAllRooms(state.items, realtime: realtime);
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) {
      if (realtime.connected) {
        realtime.emit('presence:heartbeat');
      }
    });
    unawaited(_runCatchup(realtime));
    if (_connectedBefore && _catchupRunning) {
      unawaited(refreshUnreadSummary());
    }
    _connectedBefore = true;
  }

  void _joinAllRooms(
    List<ConversationSummary> convs, {
    RealtimeService? realtime,
  }) {
    final rt = realtime ?? ref.read(realtimeProvider);
    if (rt == null || !rt.connected || convs.isEmpty) return;
    final ids = <String>{};
    for (final c in convs) {
      if (c.isDraft) continue;
      if (c.id.isNotEmpty) ids.add(c.id);
      if (c.publicId.isNotEmpty) ids.add(c.publicId);
      if (c.internalId.isNotEmpty) ids.add(c.internalId);
    }
    if (ids.isEmpty) return;
    rt.emit('conversation:join_rooms', [
      {'conversationIds': ids.toList()},
    ]);
  }

  Future<void> _runCatchup(RealtimeService realtime) async {
    final userId = _viewerId;
    if (userId == null || userId.isEmpty) return;
    if (_catchupRunning) {
      _catchupRerun = true;
      return;
    }
    _catchupRunning = true;
    _catchupRetryTimer?.cancel();
    var succeeded = false;
    try {
      final since = await _localStore.readLastSyncIso(userId) ??
          DateTime.now().subtract(const Duration(minutes: 5)).toUtc().toIso8601String();
      String? after;
      String? syncedAt;
      var truncated = false;
      for (var page = 0; page < _catchupMaxPages; page++) {
        if (_disposed || _viewerId != userId) return;
        final payload = <String, Object?>{
          'since': since,
          if (after != null && after.isNotEmpty) 'after': after,
        };
        final ackArgs = await realtime.emitWithAck(
          'message:catchup',
          [payload],
          _catchupAckTimeout,
        );
        final res = ackArgs.isNotEmpty ? JsonReader.mapOrNull(ackArgs.first) : null;
        if (res == null || res['status']?.toString() != 'ok') return;
        final rawMsgs = res['messages'];
        if (rawMsgs is! List) return;
        _catchupAttempt = 0;

        final parsed = <ChatMessage>[
          for (final item in rawMsgs)
            if (JsonReader.mapOrNull(item) != null) ChatMessage.fromJson(item),
        ];
        if (parsed.isNotEmpty) {
          for (final msg in parsed) {
            applyMessageToList(msg, countUnread: false);
          }
          if (!_catchupBus.isClosed) {
            _catchupBus.add(
              CatchupMessagesBatch(List<ChatMessage>.unmodifiable(parsed)),
            );
          }
        }
        syncedAt ??= JsonReader.stringOrNull(res, 'syncedAt') ?? '';
        final hasMore = JsonReader.boolOr(res, 'hasMore', false);
        final cursor = JsonReader.stringOrNull(res, 'cursor');
        if (!hasMore || cursor == null || cursor.isEmpty) {
          break;
        }
        if (page == _catchupMaxPages - 1) {
          truncated = true;
        }
        after = cursor;
      }
      if (truncated && !_catchupBus.isClosed) {
        _catchupBus.add(const CatchupTruncated());
      }
      await refresh();
      final nextIso = (syncedAt != null && syncedAt.isNotEmpty)
          ? syncedAt
          : DateTime.now().toUtc().toIso8601String();
      await _localStore.writeLastSyncIso(userId, nextIso);
      succeeded = true;
    } on Object {
      // Retry with backoff below.
    } finally {
      _catchupRunning = false;
      if (_disposed || _viewerId != userId) {
        _catchupRerun = false;
      } else if (_catchupRerun) {
        _catchupRerun = false;
        unawaited(_runCatchup(realtime));
      } else if (!succeeded) {
        final attempt = _catchupAttempt++;
        final shift = math.min(6, attempt);
        final delayMs = math.min(
          _catchupRetryMax.inMilliseconds,
          _catchupRetryBase.inMilliseconds * (1 << shift),
        );
        _catchupRetryTimer = Timer(Duration(milliseconds: delayMs), () {
          if (!_disposed && realtime.connected) {
            unawaited(_runCatchup(realtime));
          }
        });
      }
    }
  }

  void _onSocketEvent(SocketEvent event) {
    final data = event.data;
    if (data is! Map) return;
    final map = <String, Object?>{
      for (final e in data.entries) e.key.toString(): e.value,
    };
    switch (event.name) {
      case 'message:new':
        _handleMessageNew(map);
      case 'message:updated':
        _handleMessageUpdated(map);
      case 'conversation:updated':
        _handleConversationUpdated(map);
      case 'conversation:read':
        _handleConversationRead(map);
      case 'conversation:seen':
        if (map['readerId']?.toString() == _viewerId) {
          _handleConversationRead(map);
        }
      case 'conversation:prefs':
        _handleConversationPrefs(map);
      case 'presence:update':
        _handlePresenceUpdate(map);
      case 'group:member_added':
        _handleGroupMembership(map, removed: false);
      case 'group:member_removed':
        _handleGroupMembership(map, removed: true);
      case 'group:role_changed':
        unawaited(refresh());
      case 'group:join_requests':
        unawaited(refresh());
      case 'user:blocked':
      case 'user:unblocked':
        _handleBlockState(map);
    }
  }

  void _handleMessageNew(Map<String, Object?> raw) {
    final msgRaw = raw['message'] is Map ? raw['message'] : raw;
    if (JsonReader.mapOrNull(msgRaw) == null) return;
    if (raw['isInstantMatch'] == true ||
        raw['conversationType'] == 'INSTANT_MATCH') {
      return;
    }
    final msg = ChatMessage.fromJson(msgRaw);
    final isMe = msg.isMe(_viewerId);
    final convIds = _idsFromMessage(msg);
    final isViewing = convIds.any(state.openChatIds.contains);
    final outcome = applyMessageToList(
      msg,
      countUnread: !isMe && !isViewing && !msg.isSystem,
    );
    if (outcome == 'missing') {
      unawaited(refresh());
    }
    if (!isMe && msg.id.isNotEmpty) {
      final rt = ref.read(realtimeProvider);
      if (rt != null && rt.connected) {
        rt.emit('message:delivered', [
          {
            'conversationId': msg.conversationId,
            'messageId': msg.id,
          },
        ]);
      }
    }
  }

  void _handleMessageUpdated(Map<String, Object?> raw) {
    final msgId = (raw['id'] ?? raw['messageId'])?.toString() ?? '';
    final isUnsent = raw['state']?.toString().toUpperCase() == 'UNSENT' ||
        raw['isUnsent'] == true;
    if (msgId.isEmpty || !isUnsent) return;
    final ids = _idsFromMap(raw);
    markUnsentInList(
      ids: ids,
      messageId: msgId,
      createdAt: raw['createdAt']?.toString(),
    );
  }

  void _handleConversationUpdated(Map<String, Object?> raw) {
    if (raw['isInstantMatch'] == true ||
        raw['conversationType'] == 'INSTANT_MATCH') {
      return;
    }
    final ids = _idsFromMap(raw);
    if (ids.isEmpty) return;

    if (raw['isNewGroup'] == true && findAny(ids) == null) {
      final created = ConversationSummary.fromJson(raw);
      state = state.copyWith(
        items: _sortConversations([created, ...state.items]),
      );
      _joinAllRooms(state.items);
      return;
    }

    final idx = _findIndexByAnyId(ids);
    if (idx < 0) {
      unawaited(refresh());
      return;
    }

    final current = state.items[idx];
    final nextAvatar = raw.containsKey('avatarKey')
        ? JsonReader.stringOrNull(raw, 'avatarKey')
        : (raw.containsKey('avatar')
            ? JsonReader.stringOrNull(raw, 'avatar')
            : current.avatar);
    final updated = current.copyWith(
      name: JsonReader.stringOrNull(raw, 'name') ?? current.name,
      avatar: nextAvatar,
      clearAvatar: raw.containsKey('avatar') && nextAvatar == null,
      avatarKey: nextAvatar,
      description:
          JsonReader.stringOrNull(raw, 'description') ?? current.description,
      whoCanJoin:
          JsonReader.stringOrNull(raw, 'whoCanJoin')?.toUpperCase() ??
              current.whoCanJoin,
      editGroupPermission:
          JsonReader.stringOrNull(raw, 'editGroupPermission')?.toUpperCase() ??
              current.editGroupPermission,
      ownerId: JsonReader.stringOrNull(raw, 'ownerId') ?? current.ownerId,
    );
    final list = List<ConversationSummary>.of(state.items);
    list[idx] = updated;
    state = state.copyWith(items: _sortConversations(list));

    final lastMsgRaw = JsonReader.mapOrNull(raw['lastMessage']);
    if (lastMsgRaw != null) {
      final msg = ChatMessage.fromJson({
        ...lastMsgRaw,
        'conversationId': updated.canonicalId,
        'publicId': ?updated.publicId.isEmpty ? null : updated.publicId,
        'internalId': ?updated.internalId.isEmpty ? null : updated.internalId,
      });
      applyMessageToList(msg, countUnread: false);
    }
  }

  void _handleConversationRead(Map<String, Object?> raw) {
    final ids = _idsFromMap(raw);
    if (ids.isEmpty) return;
    _dropFromSummary(ids);
    final readAtIso =
        (raw['readAt'] ?? raw['lastReadAt'])?.toString() ?? '';
    final readMs = DateTime.tryParse(readAtIso)?.millisecondsSinceEpoch ?? 0;
    final idx = _findIndexByAnyId(ids);
    if (idx < 0) return;
    final row = state.items[idx];
    if (row.unreadCount == 0) return;
    final lastMs = _rowTimestampMs(row.lastMessage?.createdAt);
    if (readMs > 0 && lastMs > readMs) {
      unawaited(refresh());
      return;
    }
    final list = List<ConversationSummary>.of(state.items);
    list[idx] = row.copyWith(unreadCount: 0);
    state = state.copyWith(items: list);
  }

  void _handleConversationPrefs(Map<String, Object?> raw) {
    final ids = _idsFromMap(raw);
    if (ids.isEmpty) return;
    final idx = _findIndexByAnyId(ids);
    final hasMuted = raw['muted'] is bool;
    final hasPinned = raw['pinned'] is bool;
    final hasRequest = raw['isRequest'] is bool;
    if (!hasMuted && !hasPinned && !hasRequest) return;
    if (idx >= 0) {
      final current = state.items[idx];
      final list = List<ConversationSummary>.of(state.items);
      list[idx] = current.copyWith(
        isRequest: hasRequest ? raw['isRequest']! as bool : current.isRequest,
        muted: hasMuted ? raw['muted']! as bool : current.muted,
        pinned: hasPinned ? raw['pinned']! as bool : current.pinned,
        pinnedAt: hasPinned ? JsonReader.stringOrNull(raw, 'pinnedAt') : current.pinnedAt,
        clearPinnedAt: hasPinned && raw['pinnedAt'] == null,
      );
      state = state.copyWith(items: _sortConversations(list));
    }
    if (raw['muted'] == true) {
      _dropFromSummary(ids);
    } else if (raw['muted'] == false) {
      unawaited(refreshUnreadSummary());
    }
  }

  void _handlePresenceUpdate(Map<String, Object?> raw) {
    final targetUserId = raw['userId']?.toString().trim() ?? '';
    if (targetUserId.isEmpty) return;
    final isOnline = raw['status']?.toString().toLowerCase() == 'online';
    final lastActive = JsonReader.stringOrNull(raw, 'lastActive');
    var changed = false;
    final list = <ConversationSummary>[
      for (final c in state.items)
        if (!c.isGroup && c.targetUser?.id == targetUserId)
          (() {
            changed = true;
            return c.copyWith(
              targetUser: c.targetUser!.copyWith(
                isOnline: isOnline,
                lastActive: lastActive ?? c.targetUser!.lastActive,
              ),
            );
          })()
        else
          c,
    ];
    if (changed) {
      state = state.copyWith(items: list);
    }
  }

  void _handleGroupMembership(Map<String, Object?> raw, {required bool removed}) {
    final nested = JsonReader.mapOrNull(raw['data']) ?? raw;
    final ids = _idsFromMap(nested);
    final targetUserId =
        (nested['targetUserId'] ?? nested['userId'])?.toString() ?? '';
    if (ids.isEmpty || targetUserId.isEmpty) return;
    final changedAt = JsonReader.stringOrNull(nested, 'membershipChangedAt');
    final isMe = targetUserId == _viewerId;

    if (isMe) {
      final left = removed && nested['removedBy']?.toString() == targetUserId;
      final idx = _findIndexByAnyId(ids);
      if (idx >= 0) {
        final c = state.items[idx];
        if (isCurrentMembership(c.membershipChangedAt, changedAt)) {
          final list = List<ConversationSummary>.of(state.items);
          list[idx] = c.copyWith(
            isMember: !removed,
            myMembershipStatus: !removed ? 'MEMBER' : (left ? 'LEFT' : 'KICKED'),
            clearLeftAt: !removed,
            leftAt: removed
                ? (changedAt ?? DateTime.now().toUtc().toIso8601String())
                : null,
            unreadCount: removed ? 0 : c.unreadCount,
            membershipChangedAt: changedAt ?? c.membershipChangedAt,
          );
          state = state.copyWith(items: list);
        }
      }
      if (removed) _dropFromSummary(ids);
    } else if (changedAt != null) {
      final key = '${ids.first}|$targetUserId|${removed ? 'out' : 'in'}|$changedAt';
      if (_appliedMemberCountKeys.add(key)) {
        if (_appliedMemberCountKeys.length > 500) {
          _appliedMemberCountKeys.remove(_appliedMemberCountKeys.first);
        }
        final idx = _findIndexByAnyId(ids);
        if (idx >= 0) {
          final c = state.items[idx];
          if (c.isMember) {
            final nextCount =
                removed ? math.max(0, c.memberCount - 1) : c.memberCount + 1;
            final list = List<ConversationSummary>.of(state.items);
            list[idx] = c.copyWith(memberCount: nextCount);
            state = state.copyWith(items: list);
          }
        }
      }
    }
    unawaited(refresh());
  }

  void _handleBlockState(Map<String, Object?> raw) {
    final otherId = (raw['otherUserId'] ?? raw['targetUserId'])?.toString() ?? '';
    if (otherId.isEmpty) return;
    final blocked = raw['blocked'] == true;
    final byMe = raw['isBlockedByMe'] == true;
    final byThem = raw['isBlockedByThem'] == true;
    var changed = false;
    final list = <ConversationSummary>[
      for (final c in state.items)
        if (!c.isGroup && c.targetUser?.id == otherId)
          (() {
            changed = true;
            return c.copyWith(
              blocked: blocked,
              isBlockedByMe: byMe,
              isBlockedByThem: byThem,
              canSendMessages: !blocked,
              targetUser: blocked && c.targetUser != null
                  ? c.targetUser!.copyWith(isOnline: false)
                  : c.targetUser,
            );
          })()
        else
          c,
    ];
    if (changed) {
      state = state.copyWith(items: list);
    }
  }

  ConversationSummary? findById(String id) => findAny([id]);

  ConversationSummary? findAny(List<String> ids) {
    final idx = _findIndexByAnyId(ids);
    return idx >= 0 ? state.items[idx] : null;
  }

  ConversationPartner? draftPartnerFor(String userId) =>
      state.draftPartners[userId];

  void rememberDraftPartner(ConversationPartner partner) {
    if (partner.id.isEmpty) return;
    state = state.copyWith(
      draftPartners: {
        ...state.draftPartners,
        partner.id: partner,
      },
    );
  }

  void setChatOpen(String conversationKey, bool isOpen) {
    if (_disposed || !ref.mounted || conversationKey.isEmpty) return;
    final next = Set<String>.of(state.openChatIds);
    final changed =
        isOpen ? next.add(conversationKey) : next.remove(conversationKey);
    if (changed) {
      state = state.copyWith(openChatIds: Set<String>.unmodifiable(next));
    }
  }

  void upsertConversation(ConversationSummary conv) {
    final idx = _findIndexByAnyId([conv.id, conv.publicId, conv.internalId]);
    final list = List<ConversationSummary>.of(state.items);
    if (idx >= 0) {
      list[idx] = conv;
    } else {
      list.insert(0, conv);
    }
    state = state.copyWith(items: _sortConversations(list));
    _joinAllRooms(state.items);
  }

  /// Applies a message optimistically or from realtime/catchup (`conversationList.js`).
  String applyMessageToList(ChatMessage message, {bool countUnread = false}) {
    final ids = _idsFromMessage(message);
    if (ids.isEmpty) return 'missing';
    final idx = _findIndexByAnyId(ids);
    if (idx < 0) return 'missing';
    final row = state.items[idx];
    final atMs = message.timestamp > 0
        ? message.timestamp
        : (DateTime.tryParse(message.createdAt)?.millisecondsSinceEpoch ??
            DateTime.now().millisecondsSinceEpoch);
    final shown = row.lastMessage;
    final currentMs = _rowTimestampMs(shown?.createdAt);
    final isShown = shown != null &&
        ((shown.id != null && shown.id == message.id) ||
            (shown.clientId != null &&
                message.clientId != null &&
                shown.clientId == message.clientId));
    final newer = isShown ||
        currentMs == 0 ||
        atMs > currentMs ||
        (atMs == currentMs && message.id.compareTo(shown?.id ?? '') >= 0);

    var shouldCount = false;
    if (countUnread && message.id.isNotEmpty) {
      final countKey = '${row.orderKey}|${message.id}';
      if (_countedUnreadKeys.add(countKey)) {
        shouldCount = true;
        if (_countedUnreadKeys.length > 2000) {
          _countedUnreadKeys.remove(_countedUnreadKeys.first);
        }
      }
    }
    if (!newer && !shouldCount) return 'stale';

    final nextUnread = math.max(0, row.unreadCount + (shouldCount ? 1 : 0));
    var updated = row.copyWith(unreadCount: nextUnread);
    if (newer) {
      final previewText = messagePreviewFromChat(
        message,
        isGroup: row.isGroup,
        viewerId: _viewerId,
      );
      final isoTime = message.createdAt.isNotEmpty
          ? message.createdAt
          : DateTime.fromMillisecondsSinceEpoch(atMs).toUtc().toIso8601String();
      final nextTimeMs =
          (isShown && message.isSending) ? math.max(atMs, currentMs) : atMs;
      updated = updated.copyWith(
        lastMessage: ConversationLastMessage(
          id: message.id,
          createdAt: isoTime,
          senderId: message.senderId,
          senderName: message.senderName,
          text: message.text,
          type: message.type,
          mediaUrl: message.mediaUrl,
          mediaType: message.mediaType,
          state: message.state,
          isUnsent: message.isUnsent,
          clientId: message.clientId,
          payload: message.payload,
          inviteData: message.inviteData,
        ),
        lastMsg: previewText,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(nextTimeMs)
            .toUtc()
            .toIso8601String(),
        timestamp: nextTimeMs,
      );
    }

    final list = List<ConversationSummary>.of(state.items);
    list[idx] = updated;
    state = state.copyWith(
      items: newer ? _sortConversations(list) : list,
    );
    return 'updated';
  }

  void markUnsentInList({
    required List<String> ids,
    required String messageId,
    String? createdAt,
  }) {
    if (ids.isEmpty) return;
    final idx = _findIndexByAnyId(ids);
    if (idx < 0) return;
    final row = state.items[idx];
    final shown = row.lastMessage;
    if (shown == null) return;
    final matchesShown = (shown.id != null && shown.id == messageId) ||
        (shown.id == null &&
            createdAt != null &&
            createdAt.isNotEmpty &&
            shown.createdAt == createdAt);
    if (!matchesShown) return;
    final list = List<ConversationSummary>.of(state.items);
    list[idx] = row.copyWith(
      lastMessage: shown.copyWith(
        text: unsentPreviewText,
        state: 'UNSENT',
        isUnsent: true,
        clearMedia: true,
        clearInviteData: true,
      ),
      lastMsg: unsentPreviewText,
    );
    state = state.copyWith(items: list);
  }

  void clearUnreadLocally(String conversationId) {
    final conv = findById(conversationId);
    final ids = conv != null
        ? [conv.id, conv.publicId, conv.internalId]
        : [conversationId];
    _dropFromSummary(ids);
    final idx = _findIndexByAnyId(ids);
    if (idx >= 0 && state.items[idx].unreadCount > 0) {
      final list = List<ConversationSummary>.of(state.items);
      list[idx] = list[idx].copyWith(unreadCount: 0);
      state = state.copyWith(items: list);
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    if (_disposed || !ref.mounted || conversationId.isEmpty) return;
    clearUnreadLocally(conversationId);
    final rt = ref.read(realtimeProvider);
    if (rt != null && rt.connected) {
      rt.emit('conversation:mark_seen', [
        {'conversationId': conversationId},
      ]);
    } else {
      try {
        await _api.messages.markAsRead(conversationId);
      } on Object {
        // Best-effort read acknowledgement.
      }
    }
  }

  Future<void> togglePin(String conversationId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    final idx = _findIndexByAnyId([conversationId]);
    if (idx < 0) return;
    final current = state.items[idx];
    final nextPinned = !current.pinned;
    if (nextPinned) {
      final pinnedCount = state.items.where((c) => c.pinned).length;
      if (pinnedCount >= maxPinnedConversations) {
        ref.read(toastsProvider).error('You can only pin up to 3 chats');
        return;
      }
    }

    final pinnedAt =
        nextPinned ? DateTime.now().toUtc().toIso8601String() : null;
    final key = current.canonicalId;
    _pendingPins[key] = (pinned: nextPinned, pinnedAt: pinnedAt);

    final list = List<ConversationSummary>.of(state.items);
    list[idx] = current.copyWith(
      pinned: nextPinned,
      pinnedAt: pinnedAt,
      clearPinnedAt: !nextPinned,
    );
    state = state.copyWith(items: _sortConversations(list));

    _pinTimers.remove(key)?.cancel();
    _pinTimers[key] = Timer(_prefsDebounce, () async {
      _pinTimers.remove(key);
      if (_disposed) {
        _pendingPins.remove(key);
        return;
      }
      try {
        await _api.messages.setPinned(key, pinned: nextPinned);
        _pendingPins.remove(key);
      } on ApiFailure catch (err) {
        _pendingPins.remove(key);
        if (_disposed || !ref.mounted) return;
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Could not update pin state',
            );
        await refresh();
      }
    });
  }

  Future<void> toggleMute(String conversationId, {bool? muted}) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    final idx = _findIndexByAnyId([conversationId]);
    if (idx < 0) return;
    final current = state.items[idx];
    final nextMuted = muted ?? !current.muted;
    final key = current.canonicalId;
    _pendingMutes[key] = nextMuted;

    final list = List<ConversationSummary>.of(state.items);
    list[idx] = current.copyWith(muted: nextMuted);
    state = state.copyWith(items: list);
    if (nextMuted) {
      _dropFromSummary([current.id, current.publicId, current.internalId]);
    }
    ref.read(toastsProvider).notice(
          nextMuted ? 'Conversation muted' : 'Conversation unmuted',
        );

    _muteTimers.remove(key)?.cancel();
    _muteTimers[key] = Timer(_prefsDebounce, () async {
      _muteTimers.remove(key);
      if (_disposed) {
        _pendingMutes.remove(key);
        return;
      }
      try {
        await _api.messages.setMuted(key, muted: nextMuted);
        _pendingMutes.remove(key);
        if (!nextMuted && !_disposed && ref.mounted) {
          unawaited(refreshUnreadSummary());
        }
      } on ApiFailure catch (err) {
        _pendingMutes.remove(key);
        if (_disposed || !ref.mounted) return;
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Could not update notifications',
            );
        await refresh();
      }
    });
  }

  /// Clears chat history (`POST /api/messages/:id/clear`) while keeping the
  /// conversation row visible in the list.
  Future<bool> clearChat(String conversationId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    final conv = findById(conversationId);
    final targetId = conv?.canonicalId ?? conversationId;
    if (targetId.isEmpty) return false;
    final ids = conv != null
        ? [conv.id, conv.publicId, conv.internalId]
        : [conversationId];
    try {
      await _api.messages.clearChat(targetId);
      if (_disposed || !ref.mounted) return true;
      _dropFromSummary(ids);
      final idx = _findIndexByAnyId(ids);
      final uid = _viewerId;
      if (idx >= 0) {
        final list = List<ConversationSummary>.of(state.items);
        list[idx] = list[idx].copyWith(
          clearLastMessage: true,
          unreadCount: 0,
        );
        state = state.copyWith(items: list);
        if (uid != null && uid.isNotEmpty) {
          unawaited(_localStore.saveConversations(uid, list));
        }
      }
      if (uid != null && uid.isNotEmpty) {
        for (final alias in ids.where((e) => e.isNotEmpty).toSet()) {
          unawaited(_localStore.saveMessages(uid, alias, const <ChatMessage>[]));
        }
      }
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

  /// Moves a message request to the inbox, at once on screen.
  Future<bool> acceptRequest(String conversationId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    void write({required bool isRequest}) {
      final idx = _findIndexByAnyId([conversationId]);
      if (idx < 0) return;
      final list = List<ConversationSummary>.of(state.items);
      list[idx] = list[idx].copyWith(isRequest: isRequest);
      state = state.copyWith(items: list);
    }

    write(isRequest: false);
    try {
      await _api.messages.acceptRequest(conversationId);
      return true;
    } on ApiFailure catch (err) {
      if (_disposed || !ref.mounted) return false;
      write(isRequest: true);
      // A 403 says why, in words meant to be shown.
      ref.read(toastsProvider).error(
            err is HttpFailure && err.status == 403 && err.message.isNotEmpty
                ? err.message
                : "Couldn't accept request",
          );
      return false;
    }
  }

  Future<bool> deleteConversation(String conversationId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    final conv = findById(conversationId);
    final ids = conv != null
        ? [conv.id, conv.publicId, conv.internalId]
        : [conversationId];
    final previous = state.items;
    _dropFromSummary(ids);
    state = state.copyWith(
      items: state.items
          .where((c) => !ids.any(c.matchesId))
          .toList(growable: false),
    );
    try {
      await _api.messages.deleteConversation(conv?.canonicalId ?? conversationId);
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).notice('Conversation deleted');
      }
      return true;
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        state = state.copyWith(items: previous);
        ref.read(toastsProvider).error(
              err.message.isNotEmpty
                  ? err.message
                  : 'Could not delete conversation',
            );
      }
      return false;
    }
  }

  Future<bool> leaveGroup(String groupId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.leaveGroup(groupId);
      if (_disposed || !ref.mounted) return true;
      final idx = _findIndexByAnyId([groupId]);
      if (idx >= 0) {
        final list = List<ConversationSummary>.of(state.items);
        list[idx] = list[idx].copyWith(
          isMember: false,
          myMembershipStatus: 'LEFT',
          leftAt: DateTime.now().toUtc().toIso8601String(),
          unreadCount: 0,
        );
        state = state.copyWith(items: list);
      }
      _dropFromSummary([groupId]);
      ref.read(toastsProvider).notice('You left the group');
      return true;
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Could not leave group',
            );
      }
      return false;
    }
  }

  Future<bool> endGroup(String groupId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.endGroup(groupId);
      if (_disposed || !ref.mounted) return true;
      await refresh();
      if (_disposed || !ref.mounted) return true;
      ref.read(toastsProvider).notice('Group ended');
      return true;
    } on ApiFailure catch (err) {
      if (!_disposed && ref.mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Could not end group',
            );
      }
      return false;
    }
  }

  void _dropFromSummary(List<String> ids) {
    final current = state.unreadSummary;
    if (current == null || current.conversations.isEmpty || ids.isEmpty) return;
    final keySet = ids.toSet();
    final filtered = current.conversations
        .where((e) => !keySet.contains(e.id) && !keySet.contains(e.internalId))
        .toList();
    if (filtered.length != current.conversations.length) {
      state = state.copyWith(
        unreadSummary: UnreadSummaryResponse(
          conversations: List<UnreadSummaryEntry>.unmodifiable(filtered),
        ),
      );
    }
  }

  int _findIndexByAnyId(List<String> ids) {
    for (var i = 0; i < state.items.length; i++) {
      final c = state.items[i];
      if (ids.any(c.matchesId)) return i;
    }
    return -1;
  }

  List<String> _idsFromMessage(ChatMessage msg) => [
        if (msg.conversationId.isNotEmpty) msg.conversationId,
        if (msg.publicId != null && msg.publicId!.isNotEmpty) msg.publicId!,
        if (msg.internalId != null && msg.internalId!.isNotEmpty)
          msg.internalId!,
      ];

  List<String> _idsFromMap(Map<String, Object?> map) => [
        for (final key in const [
          'conversationId',
          'publicId',
          'internalId',
          'realConvId',
          'id',
        ])
          if (map[key]?.toString().trim().isNotEmpty ?? false)
            map[key]!.toString().trim(),
      ];

  static int _rowTimestampMs(String? iso) {
    if (iso == null || iso.isEmpty) return 0;
    return DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? 0;
  }

  static int _summaryOrderTime(ConversationSummary c) {
    final msgMs = _rowTimestampMs(c.lastMessage?.createdAt);
    final updMs = _rowTimestampMs(c.updatedAt);
    final tsMs = c.timestamp ?? 0;
    return math.max(tsMs, math.max(msgMs, updMs));
  }

  static List<ConversationSummary> _sortConversations(
    List<ConversationSummary> input,
  ) {
    final out = List<ConversationSummary>.of(input);
    out.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      if (a.pinned && b.pinned) {
        final pa = _rowTimestampMs(a.pinnedAt);
        final pb = _rowTimestampMs(b.pinnedAt);
        if (pa != pb) return pb.compareTo(pa);
      }
      return _summaryOrderTime(b).compareTo(_summaryOrderTime(a));
    });
    return List<ConversationSummary>.unmodifiable(out);
  }
}
