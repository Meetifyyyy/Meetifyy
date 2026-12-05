import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/push/push_controller.dart';
import '../../../core/push/push_platform.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../data/gps_location.dart';
import '../domain/match_constants.dart';
import '../domain/unread_rules.dart';
import '../../../core/network/offline_guard.dart';

const Duration _socketAckTimeout = Duration(seconds: 10);
const Duration _timedOutResyncDelay = Duration(seconds: 12);
const Duration _matchedCelebrationDuration = Duration(milliseconds: 1600);
const Duration _readReceiptDebounce = Duration(seconds: 1);

/// How long the socket may be down before Instant Match says
/// "Reconnecting". Coming back to the app after 30 s away reconnects within
/// about a second (the socket is released in the background), and a blip
/// recovers on its own; neither should flash the notice. Unlike the web,
/// which shows it at once.
const Duration reconnectingGrace = Duration(seconds: 2);

enum InstantMatchStatus {
  idle,
  searching,
  matchFound,
  waiting,
  timedOut,
  matched,
}

enum InstantMatchStep {
  people, // 0
  activity, // 1
  time, // 2
  details, // 3
  location, // 4
  searching, // 5
}

enum InstantMatchButtonState {
  initializing,
  reconnecting,
  searching,
  responding,
  matched,
  ended,
  error,
  idle,
}

@immutable
class InstantMatchState {
  const InstantMatchState({
    this.restoring = true,
    this.status = InstantMatchStatus.idle,
    this.step = InstantMatchStep.people,
    this.stepDirection = 1,
    this.sheetOpen = false,
    this.chatOverlayOpen = false,
    this.busy = false,
    this.leaving = false,
    this.error,
    this.selectedActivity,
    this.selectedTime,
    this.optionalDetail = '',
    this.selectedArea = '',
    this.useGps = false,
    this.gpsCoords,
    this.gpsLoading = false,
    this.gpsError,
    this.queuedAtMs,
    this.activeMatch,
    this.recentMatch,
    this.chat,
    this.stats,
    this.unreadCount = 0,
    this.connectionLost = false,
  });

  final bool restoring;
  final InstantMatchStatus status;
  final InstantMatchStep step;
  final int stepDirection; // 1 forward, -1 back
  final bool sheetOpen;
  final bool chatOverlayOpen;
  final bool busy;
  final bool leaving;
  final String? error;

  final String? selectedActivity;
  final String? selectedTime;
  final String optionalDetail;
  final String selectedArea;
  final bool useGps;
  final GpsCoordinates? gpsCoords;
  final bool gpsLoading;
  final String? gpsError;
  final int? queuedAtMs;

  final MatchFoundPayload? activeMatch;
  final RecentMatchPayload? recentMatch;
  final InstantMatchChatState? chat;
  final MatchQueueStats? stats;
  final int unreadCount;
  /// The socket has been down for longer than [reconnectingGrace]: the
  /// sheet and the button say "Reconnecting". Comes only from
  /// [socketConnectedProvider], never from lifecycle events.
  final bool connectionLost;

  bool get isSearching => status == InstantMatchStatus.searching;

  bool get isResponding =>
      status == InstantMatchStatus.matchFound ||
      status == InstantMatchStatus.waiting ||
      status == InstantMatchStatus.timedOut;

  InstantMatchButtonState get buttonState {
    if (restoring) return InstantMatchButtonState.initializing;
    if (connectionLost && status == InstantMatchStatus.searching) {
      return InstantMatchButtonState.reconnecting;
    }
    if (status == InstantMatchStatus.searching) {
      return InstantMatchButtonState.searching;
    }
    if (isResponding) return InstantMatchButtonState.responding;
    if (chat?.isActive == true ||
        status == InstantMatchStatus.matched ||
        (recentMatch?.chatId != null && recentMatch!.chatId!.isNotEmpty)) {
      return InstantMatchButtonState.matched;
    }
    if (chat != null && !chat!.isActive) {
      return InstantMatchButtonState.ended;
    }
    if (error != null && error!.isNotEmpty) {
      return InstantMatchButtonState.error;
    }
    return InstantMatchButtonState.idle;
  }

  InstantMatchSheetPanel get sheetPanel => resolveInstantMatchSheetPanel(
        isIdleOrMatched: status == InstantMatchStatus.matched ||
            status == InstantMatchStatus.idle,
        searching: status == InstantMatchStatus.searching,
        chat: chat,
        recentMatch: recentMatch,
      );

  /// Partner display metadata resolved from `recentMatch` or `activeMatch`.
  MatchCandidate? get matchedPartner =>
      recentMatch?.candidate ?? activeMatch?.candidate;

  InstantMatchState copyWith({
    bool? restoring,
    InstantMatchStatus? status,
    InstantMatchStep? step,
    int? stepDirection,
    bool? sheetOpen,
    bool? chatOverlayOpen,
    bool? busy,
    bool? leaving,
    Object? error = _sentinel,
    Object? selectedActivity = _sentinel,
    Object? selectedTime = _sentinel,
    String? optionalDetail,
    String? selectedArea,
    bool? useGps,
    Object? gpsCoords = _sentinel,
    bool? gpsLoading,
    Object? gpsError = _sentinel,
    Object? queuedAtMs = _sentinel,
    Object? activeMatch = _sentinel,
    Object? recentMatch = _sentinel,
    Object? chat = _sentinel,
    Object? stats = _sentinel,
    int? unreadCount,
    bool? connectionLost,
  }) =>
      InstantMatchState(
        restoring: restoring ?? this.restoring,
        status: status ?? this.status,
        step: step ?? this.step,
        stepDirection: stepDirection ?? this.stepDirection,
        sheetOpen: sheetOpen ?? this.sheetOpen,
        chatOverlayOpen: chatOverlayOpen ?? this.chatOverlayOpen,
        busy: busy ?? this.busy,
        leaving: leaving ?? this.leaving,
        error: identical(error, _sentinel) ? this.error : error as String?,
        selectedActivity: identical(selectedActivity, _sentinel)
            ? this.selectedActivity
            : selectedActivity as String?,
        selectedTime: identical(selectedTime, _sentinel)
            ? this.selectedTime
            : selectedTime as String?,
        optionalDetail: optionalDetail ?? this.optionalDetail,
        selectedArea: selectedArea ?? this.selectedArea,
        useGps: useGps ?? this.useGps,
        gpsCoords: identical(gpsCoords, _sentinel)
            ? this.gpsCoords
            : gpsCoords as GpsCoordinates?,
        gpsLoading: gpsLoading ?? this.gpsLoading,
        gpsError: identical(gpsError, _sentinel)
            ? this.gpsError
            : gpsError as String?,
        queuedAtMs: identical(queuedAtMs, _sentinel)
            ? this.queuedAtMs
            : queuedAtMs as int?,
        activeMatch: identical(activeMatch, _sentinel)
            ? this.activeMatch
            : activeMatch as MatchFoundPayload?,
        recentMatch: identical(recentMatch, _sentinel)
            ? this.recentMatch
            : recentMatch as RecentMatchPayload?,
        chat: identical(chat, _sentinel)
            ? this.chat
            : chat as InstantMatchChatState?,
        stats: identical(stats, _sentinel)
            ? this.stats
            : stats as MatchQueueStats?,
        unreadCount: unreadCount ?? this.unreadCount,
        connectionLost: connectionLost ?? this.connectionLost,
      );
}

final instantMatchProvider =
    NotifierProvider<InstantMatchController, InstantMatchState>(
  InstantMatchController.new,
);

/// Complete Instant Match state machine (`InstantMatchContext.jsx` +
/// `useInstantMatchChatState.js`).
class InstantMatchController extends Notifier<InstantMatchState> {
  StreamSubscription<SocketEvent>? _eventSub;
  StreamSubscription<SocketLifecycle>? _lifecycleSub;
  AppLifecycleListener? _appLifecycle;
  Timer? _celebrationTimer;
  Timer? _timedOutResyncTimer;
  Timer? _recentExpiryTimer;
  Timer? _readReceiptTimer;
  Timer? _reconnectingTimer;
  bool _appHidden = false;

  bool _resyncInFlight = false;
  bool _appVisible = true;
  String? _dismissedMatchId;
  String? _unreadSessionMatchId;
  final Set<String> _countedMessageIds = <String>{};
  int _gen = 0;

  @override
  InstantMatchState build() {
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final verified = user != null && user.isVerified;
    _gen++;
    _cleanupTimersAndSubs();
    _appHidden = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => true,
      _ => false,
    };
    _dismissedMatchId = null;
    _unreadSessionMatchId = null;
    _countedMessageIds.clear();

    ref.onDispose(_cleanupTimersAndSubs);

    if (!verified) {
      return const InstantMatchState(restoring: false);
    }

    _appLifecycle = AppLifecycleListener(
      onResume: () {
        _appVisible = true;
        unawaited(resync());
        if (state.chatOverlayOpen && state.chat?.isActive == true) {
          _scheduleReadReceipt();
        }
      },
      onPause: () => _appVisible = false,
      onInactive: () => _appVisible = false,
      onHide: _onAppHidden,
      onShow: _onAppShown,
    );

    final rt = ref.watch(realtimeProvider);
    if (rt != null) {
      _eventSub = rt.events.listen(_onSocketEvent);
      _lifecycleSub = rt.lifecycle.listen(_onSocketLifecycle);
    }
    ref.listen<bool>(socketConnectedProvider, (_, connected) => _onConnectedChanged(connected));
    // Down at start (a cold launch is still connecting): the same grace.
    if (!ref.read(socketConnectedProvider)) _startReconnectingGrace();

    unawaited(Future<void>.microtask(_bootstrap));
    return const InstantMatchState(restoring: true);
  }

  void _onConnectedChanged(bool connected) {
    if (!ref.mounted) return;
    if (connected) {
      _reconnectingTimer?.cancel();
      _reconnectingTimer = null;
      if (state.connectionLost) state = state.copyWith(connectionLost: false);
    } else if (!state.connectionLost) {
      _startReconnectingGrace();
    }
  }

  void _startReconnectingGrace() {
    if (_reconnectingTimer != null || _appHidden) return;
    _reconnectingTimer = Timer(reconnectingGrace, () {
      _reconnectingTimer = null;
      if (!ref.mounted || _appHidden || ref.read(socketConnectedProvider)) return;
      state = state.copyWith(connectionLost: true);
    });
  }

  /// 30 s after the app is hidden the socket is closed on purpose
  /// (RealtimeService.backgroundGrace). That is not a lost connection: the
  /// grace does not run while hidden, or the notice would be the last frame
  /// drawn, and Android shows that frame while the app comes back.
  void _onAppHidden() {
    _appHidden = true;
    _reconnectingTimer?.cancel();
    _reconnectingTimer = null;
  }

  /// Shown again: the socket redials now, and gets the full grace to do it.
  void _onAppShown() {
    _appHidden = false;
    if (!ref.mounted) return;
    if (state.connectionLost) state = state.copyWith(connectionLost: false);
    if (!ref.read(socketConnectedProvider)) _startReconnectingGrace();
  }

  void _cleanupTimersAndSubs() {
    unawaited(_eventSub?.cancel());
    _eventSub = null;
    unawaited(_lifecycleSub?.cancel());
    _lifecycleSub = null;
    _appLifecycle?.dispose();
    _appLifecycle = null;
    _celebrationTimer?.cancel();
    _celebrationTimer = null;
    _timedOutResyncTimer?.cancel();
    _timedOutResyncTimer = null;
    _recentExpiryTimer?.cancel();
    _recentExpiryTimer = null;
    _readReceiptTimer?.cancel();
    _readReceiptTimer = null;
    _reconnectingTimer?.cancel();
    _reconnectingTimer = null;
  }

  Future<void> _bootstrap() async {
    final gen = _gen;
    // The last ended match this user has already seen, so a restart (or a
    // rebuild of this provider) does not bring "Match ended" back.
    await _loadSeenEnded();
    if (!ref.mounted || gen != _gen) return;
    try {
      final res = await ref.read(apiProvider).instantMatch.getState();
      if (!ref.mounted || gen != _gen) return;
      _applyHydration(res.state, res.chat);
    } on Object {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(restoring: false);
    }
    if (ref.mounted && gen == _gen && ref.read(socketConnectedProvider)) {
      unawaited(resync());
    }
  }

  /// Catch-up after every (re)connect. Whether the socket is up is not
  /// decided here: [socketConnectedProvider] owns that.
  void _onSocketLifecycle(SocketLifecycle lc) {
    if (!ref.mounted) return;
    if (lc is SocketConnected) unawaited(resync());
  }

  void _applyHydration(
    MatchStateSnapshot snapshot,
    InstantMatchChatState? chat,
  ) {
    final effectiveChat = _filterDismissedChat(chat);
    _syncUnreadSession(effectiveChat);

    var nextStatus = InstantMatchStatus.idle;
    var nextStep = state.step;
    MatchFoundPayload? nextActive;
    RecentMatchPayload? nextRecent = snapshot.recentMatch;
    // The match behind an ended chat the user has already seen: gone too.
    if (nextRecent != null && nextRecent.matchId == _dismissedMatchId) {
      nextRecent = null;
    }

    if (snapshot.pendingMatch != null) {
      nextActive = snapshot.pendingMatch;
      nextStatus = snapshot.pendingMatch!.awaitingOther
          ? InstantMatchStatus.waiting
          : InstantMatchStatus.matchFound;
    } else if (snapshot.queued != null) {
      nextStatus = InstantMatchStatus.searching;
      nextStep = InstantMatchStep.searching;
    } else if (effectiveChat?.isActive == true ||
        (nextRecent?.chatId != null && nextRecent!.chatId!.isNotEmpty)) {
      nextStatus = InstantMatchStatus.matched;
    }

    if (effectiveChat != null && !effectiveChat.isActive) {
      nextRecent = null;
      if (nextStatus == InstantMatchStatus.matched) {
        nextStatus = InstantMatchStatus.idle;
      }
    }

    state = state.copyWith(
      restoring: false,
      status: nextStatus,
      step: nextStep,
      selectedActivity:
          snapshot.queued?.activity ?? state.selectedActivity,
      selectedTime:
          snapshot.queued?.timePreference ?? state.selectedTime,
      optionalDetail: snapshot.queued?.optionalDetail ?? state.optionalDetail,
      selectedArea: snapshot.queued?.area ?? state.selectedArea,
      queuedAtMs: snapshot.queued?.joinedAtMs,
      activeMatch: nextActive,
      recentMatch: nextRecent,
      chat: effectiveChat,
      stats: snapshot.stats ?? state.stats,
      error: null,
    );
    _armRecentMatchExpiry(nextRecent);
  }

  Future<void> _loadSeenEnded() async {
    final uid = ref.read(sessionControllerProvider).user?.id;
    if (uid == null || uid.isEmpty) return;
    try {
      final seen = await ref.read(localFlagsProvider).readString(instantMatchEndedSeenKey(uid));
      if (seen != null && seen.isNotEmpty) _dismissedMatchId ??= seen;
    } on Object {
      // Unreadable flags: the ended panel shows once more, nothing worse.
    }
  }

  /// Records [matchId] as an ended match the user has seen. Only the newest is
  /// kept: match ids are unique, so an older one can never come back.
  void _persistSeenEnded(String matchId) {
    if (matchId.isEmpty) return;
    final uid = ref.read(sessionControllerProvider).user?.id;
    if (uid == null || uid.isEmpty) return;
    // Fire-and-forget: a lost write only means the panel shows once more.
    unawaited(
      ref.read(localFlagsProvider).writeString(instantMatchEndedSeenKey(uid), matchId).catchError((Object _) {}),
    );
  }

  /// Persists the ended match currently on screen as seen, without hiding it
  /// now: it stays until the user closes it, and never comes back after.
  void _markEndedShown() {
    final c = state.chat;
    if (c != null && !c.isActive) _persistSeenEnded(c.matchId);
  }

  InstantMatchChatState? _filterDismissedChat(InstantMatchChatState? chat) {
    if (chat == null) return null;
    if (!chat.isActive &&
        _dismissedMatchId != null &&
        chat.matchId == _dismissedMatchId) {
      return null;
    }
    return chat;
  }

  void _syncUnreadSession(InstantMatchChatState? chat) {
    final key = chat?.isActive == true ? chat!.matchId : null;
    if (key == _unreadSessionMatchId) return;
    _unreadSessionMatchId = key;
    _countedMessageIds.clear();
    if (key == null) {
      if (state.unreadCount != 0) {
        state = state.copyWith(unreadCount: 0);
      }
    } else {
      state = state.copyWith(unreadCount: chat!.unreadCount);
    }
  }

  void _armRecentMatchExpiry(RecentMatchPayload? recent) {
    _recentExpiryTimer?.cancel();
    _recentExpiryTimer = null;
    final exp = recent?.expiresAtMs;
    if (exp == null) return;
    final ms = exp - DateTime.now().millisecondsSinceEpoch;
    if (ms <= 0) {
      if (state.recentMatch?.matchId == recent!.matchId) {
        state = state.copyWith(
          recentMatch: null,
          status: state.chat?.isActive == true
              ? InstantMatchStatus.matched
              : InstantMatchStatus.idle,
        );
      }
      return;
    }
    _recentExpiryTimer = Timer(Duration(milliseconds: ms), () {
      if (!ref.mounted) return;
      state = state.copyWith(
        recentMatch: null,
        status: state.chat?.isActive == true
            ? InstantMatchStatus.matched
            : InstantMatchStatus.idle,
      );
      unawaited(refreshChatState());
    });
  }

  /// Single-flight authoritative reconnect/resume resync (`queue:sync` +
  /// `instant_match:chat_state`).
  Future<void> resync() async {
    if (_resyncInFlight) return;
    final rt = ref.read(realtimeProvider);
    if (rt == null || !rt.connected) return;
    _resyncInFlight = true;
    final gen = _gen;
    try {
      final (qAck, cAck) = await (
        _emitAck('queue:sync', const <String, Object?>{}),
        _emitAck('instant_match:chat_state', const <String, Object?>{}),
      ).wait;
      if (!ref.mounted || gen != _gen) return;

      final chatMap = cAck.ok && cAck.data['state'] is Map
          ? InstantMatchChatState.fromJson(cAck.data['state'])
          : state.chat;

      if (qAck.ok && qAck.data['state'] is Map) {
        final snapshot = MatchStateSnapshot.fromJson(qAck.data['state']);
        // Never overwrite an in-flight waiting decision (IM-21).
        if (state.status == InstantMatchStatus.waiting && state.busy) {
          state = state.copyWith(
            chat: _filterDismissedChat(chatMap),
            stats: snapshot.stats ?? state.stats,
          );
        } else {
          _applyHydration(snapshot, chatMap);
        }
      } else if (cAck.ok) {
        final filtered = _filterDismissedChat(chatMap);
        _syncUnreadSession(filtered);
        state = state.copyWith(chat: filtered, restoring: false);
      }
    } finally {
      _resyncInFlight = false;
    }
  }

  Future<void> refreshChatState() async {
    final ack = await _emitAck('instant_match:chat_state', const <String, Object?>{});
    if (!ref.mounted || !ack.ok) return;
    final nextChat = ack.data['state'] is Map
        ? InstantMatchChatState.fromJson(ack.data['state'])
        : null;
    final filtered = _filterDismissedChat(nextChat);
    _syncUnreadSession(filtered);
    state = state.copyWith(
      chat: filtered,
      recentMatch: (filtered != null && !filtered.isActive) ? null : state.recentMatch,
      status: filtered?.isActive == true
          ? InstantMatchStatus.matched
          : (state.status == InstantMatchStatus.matched && filtered == null
              ? InstantMatchStatus.idle
              : state.status),
    );
  }

  void _onSocketEvent(SocketEvent event) {
    if (!ref.mounted) return;
    final map = JsonReader.mapOrNull(event.data);

    switch (event.name) {
      case 'queue:stats':
        if (map != null) {
          state = state.copyWith(stats: MatchQueueStats.fromJson(map));
        }
        break;

      case 'match:found':
        if (map == null) break;
        final found = MatchFoundPayload.fromJson(map);
        _timedOutResyncTimer?.cancel();
        unawaited(HapticFeedback.mediumImpact());
        state = state.copyWith(
          activeMatch: found,
          status: found.awaitingOther
              ? InstantMatchStatus.waiting
              : InstantMatchStatus.matchFound,
          busy: false,
          error: null,
        );
        break;

      case 'match:waiting':
        final matchId = map?['matchId']?.toString() ?? '';
        if (state.activeMatch?.matchId == matchId && matchId.isNotEmpty) {
          state = state.copyWith(
            activeMatch: state.activeMatch!.copyWith(
              awaitingOther: true,
              requestSent: false,
            ),
            status: InstantMatchStatus.waiting,
            busy: false,
          );
        }
        break;

      case 'match:partner_accepted':
        final matchId = map?['matchId']?.toString() ?? '';
        if (state.activeMatch?.matchId == matchId && matchId.isNotEmpty) {
          state = state.copyWith(
            activeMatch: state.activeMatch!.copyWith(partnerAccepted: true),
          );
        }
        break;

      case 'match:accepted':
        if (map == null) break;
        final accepted = MatchAcceptedPayload.fromJson(map);
        _timedOutResyncTimer?.cancel();
        _celebrationTimer?.cancel();
        unawaited(HapticFeedback.heavyImpact());
        final recent = RecentMatchPayload(
          matchId: accepted.matchId,
          candidate: accepted.candidate,
          activity: accepted.activity,
          chatId: accepted.chatId,
          expiresAtMs: accepted.expiresAtMs,
          matchedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        final immediateChat = InstantMatchChatState(
          matchId: accepted.matchId,
          otherUserId: accepted.candidate.id ?? '',
          activity: accepted.activity,
          matchReason: getMatchActivity(accepted.activity).verb,
          status: InstantMatchChatStatus.active,
          isActive: true,
          expiresAtMs: accepted.expiresAtMs,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
          conversationId: accepted.internalId,
          unreadCount: 0,
        );
        _syncUnreadSession(immediateChat);
        state = state.copyWith(
          status: InstantMatchStatus.matched,
          sheetOpen: false,
          recentMatch: recent,
          chat: immediateChat,
          busy: false,
          error: null,
        );
        _armRecentMatchExpiry(recent);
        _celebrationTimer = Timer(_matchedCelebrationDuration, () {
          if (!ref.mounted) return;
          state = state.copyWith(
            activeMatch: null,
            step: InstantMatchStep.people,
            selectedActivity: null,
            selectedTime: null,
            optionalDetail: '',
            selectedArea: '',
            useGps: false,
            gpsCoords: null,
            queuedAtMs: null,
            chatOverlayOpen: true,
          );
          unawaited(refreshChatState());
        });
        break;

      case 'match:declined':
        _timedOutResyncTimer?.cancel();
        final reason = map?['reason']?.toString() ?? '';
        final requeued = map?['requeued'] == true;
        if (reason.isNotEmpty) {
          ref.read(toastsProvider).notice(reason);
        }
        if (requeued) {
          state = state.copyWith(
            activeMatch: null,
            status: InstantMatchStatus.searching,
            step: InstantMatchStep.searching,
            busy: false,
            error: null,
          );
        } else {
          state = state.copyWith(
            activeMatch: null,
            status: InstantMatchStatus.idle,
            step: InstantMatchStep.people,
            sheetOpen: false,
            selectedActivity: null,
            selectedTime: null,
            optionalDetail: '',
            selectedArea: '',
            useGps: false,
            gpsCoords: null,
            queuedAtMs: null,
            busy: false,
            error: null,
          );
        }
        break;

      case 'search:resumed':
        _timedOutResyncTimer?.cancel();
        state = state.copyWith(
          activeMatch: null,
          status: InstantMatchStatus.searching,
          step: InstantMatchStep.searching,
          busy: false,
          error: null,
        );
        break;

      case 'instant_match:chat_ended':
        if (map == null) break;
        final ended = InstantMatchChatState.fromJson(map);
        if (_dismissedMatchId == ended.matchId) break;
        if (state.chat != null &&
            state.chat!.matchId.isNotEmpty &&
            state.chat!.matchId != ended.matchId) {
          break;
        }
        _countedMessageIds.clear();
        _unreadSessionMatchId = null;
        state = state.copyWith(
          chat: ended,
          recentMatch: null,
          unreadCount: 0,
          status: InstantMatchStatus.idle,
        );
        // Ended while on screen: the user has seen it now.
        if (state.sheetOpen || state.chatOverlayOpen) _markEndedShown();
        break;

      case 'message:new':
        if (map == null) break;
        final rawMsg = JsonReader.mapOrNull(map['message']) ?? map;
        final envConvId = map['conversationId']?.toString();
        final myId = ref.read(sessionControllerProvider).user?.id;
        final verdict = evaluateInstantMatchUnread(
          message: rawMsg,
          envelopeConversationId: envConvId,
          session: state.chat,
          currentUserId: myId,
          countedMessageIds: _countedMessageIds,
          isViewing: state.chatOverlayOpen && _appVisible,
        );
        if (verdict.messageId != null && verdict.messageId!.isNotEmpty) {
          _countedMessageIds.add(verdict.messageId!);
        }
        if (verdict.count) {
          state = state.copyWith(unreadCount: state.unreadCount + 1);
        } else if (verdict.markRead) {
          _scheduleReadReceipt();
        }
        break;
    }
  }

  void _scheduleReadReceipt() {
    final convId = state.chat?.conversationId;
    if (convId == null || convId.isEmpty || !_appVisible) return;
    if (state.unreadCount != 0) {
      state = state.copyWith(unreadCount: 0);
    }
    _readReceiptTimer?.cancel();
    _readReceiptTimer = Timer(_readReceiptDebounce, () {
      if (!ref.mounted || !_appVisible) return;
      final activeConvId = state.chat?.conversationId;
      if (activeConvId == null || activeConvId.isEmpty) return;
      unawaited(
        ref
            .read(apiProvider)
            .messages
            .markAsRead(activeConvId)
            .catchError((_) {}),
      );
    });
  }

  // ── Sheet navigation & form setters ────────────────────────────────────────

  void openSheet() {
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return;
    }
    final user = ref.read(sessionControllerProvider).user;
    if (user == null || !user.isVerified) return;
    state = state.copyWith(
      sheetOpen: true,
      error: null,
      step: state.status == InstantMatchStatus.searching
          ? InstantMatchStep.searching
          : InstantMatchStep.people,
    );
    if (state.sheetPanel == InstantMatchSheetPanel.ended) _markEndedShown();
  }

  void closeSheet() {
    final wasEnded = state.sheetPanel == InstantMatchSheetPanel.ended;
    if (wasEnded) {
      dismissEnded();
    }
    state = state.copyWith(sheetOpen: false, error: null);
  }

  void startPlanningFromPeople() {
    state = state.copyWith(
      step: InstantMatchStep.activity,
      stepDirection: 1,
      error: null,
    );
  }

  void selectActivity(String activityId) {
    unawaited(HapticFeedback.selectionClick());
    state = state.copyWith(
      selectedActivity: activityId,
      optionalDetail: '',
      step: InstantMatchStep.time,
      stepDirection: 1,
      error: null,
    );
  }

  void selectTime(String timeId) {
    unawaited(HapticFeedback.selectionClick());
    final spec = getMatchActivity(state.selectedActivity);
    state = state.copyWith(
      selectedTime: timeId,
      step: spec.hasDetailStep
          ? InstantMatchStep.details
          : InstantMatchStep.location,
      stepDirection: 1,
      error: null,
    );
  }

  void setOptionalDetail(String value) {
    state = state.copyWith(optionalDetail: sanitizeOptionalDetail(value));
  }

  void nextFromDetails() {
    state = state.copyWith(
      step: InstantMatchStep.location,
      stepDirection: 1,
      error: null,
    );
  }

  void selectArea(String areaId) {
    unawaited(HapticFeedback.selectionClick());
    state = state.copyWith(selectedArea: areaId, error: null);
  }

  Future<void> toggleGps(bool enable) async {
    if (!enable) {
      state = state.copyWith(
        useGps: false,
        gpsCoords: null,
        gpsLoading: false,
        gpsError: null,
      );
      return;
    }
    state = state.copyWith(useGps: true, gpsLoading: true, gpsError: null);
    try {
      final fetcher = ref.read(gpsLocationFetcherProvider);
      final coords = await fetcher(timeout: const Duration(seconds: 8));
      if (!ref.mounted) return;
      state = state.copyWith(
        useGps: true,
        gpsCoords: coords,
        gpsLoading: false,
        gpsError: null,
      );
    } on Object catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        useGps: false,
        gpsCoords: null,
        gpsLoading: false,
        // Shown under the toggle: only the fixed sentences GpsLocationException
        // carries, never an exception's own text.
        gpsError: err is GpsLocationException ? err.message : "Couldn't determine your current location.",
      );
    }
  }

  /// Step-by-step Back unwinding (`handleSheetBack` in `InstantMatchSheet.jsx`).
  /// Returns `true` if handled internally (moved back a step); `false` if sheet closed.
  bool handleSheetBack() {
    if (state.sheetPanel != InstantMatchSheetPanel.form) {
      closeSheet();
      return false;
    }
    switch (state.step) {
      case InstantMatchStep.location:
        final spec = getMatchActivity(state.selectedActivity);
        state = state.copyWith(
          step: spec.hasDetailStep
              ? InstantMatchStep.details
              : InstantMatchStep.time,
          stepDirection: -1,
        );
        return true;
      case InstantMatchStep.details:
        state = state.copyWith(
          step: InstantMatchStep.time,
          stepDirection: -1,
        );
        return true;
      case InstantMatchStep.time:
        state = state.copyWith(
          step: InstantMatchStep.activity,
          stepDirection: -1,
        );
        return true;
      case InstantMatchStep.activity:
        state = state.copyWith(
          step: InstantMatchStep.people,
          stepDirection: -1,
        );
        return true;
      case InstantMatchStep.people:
      case InstantMatchStep.searching:
        closeSheet();
        return false;
    }
  }

  // ── Queue & Match Socket Mutations ─────────────────────────────────────────

  Future<void> startSearch() async {
    if (state.busy) return;
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return;
    }
    final user = ref.read(sessionControllerProvider).user;
    final campus = (user?.collegeName?.trim().isNotEmpty == true)
        ? user!.collegeName!.trim()
        : 'Campus';
    final activity = state.selectedActivity ?? 'chat';
    final timePref = state.selectedTime ?? 'now';
    final detail = state.optionalDetail.trim();
    final area = state.selectedArea.trim();

    final location = <String, Object?>{
      if (area.isNotEmpty) 'area': area,
      if (state.useGps && state.gpsCoords != null)
        'gps': state.gpsCoords!.toJson(),
    };

    state = state.copyWith(
      status: InstantMatchStatus.searching,
      step: InstantMatchStep.searching,
      queuedAtMs: DateTime.now().millisecondsSinceEpoch,
      busy: true,
      error: null,
    );

    final ack = await _emitAck('queue:join', <String, Object?>{
      'campus': campus,
      'activity': activity,
      'timePreference': timePref,
      if (detail.isNotEmpty) 'optionalDetail': detail,
      'location': location,
    });
    if (!ref.mounted) return;
    if (!ack.ok) {
      state = state.copyWith(
        status: InstantMatchStatus.idle,
        step: InstantMatchStep.location,
        queuedAtMs: null,
        busy: false,
        error: ack.error ?? "Couldn't start search. Try again.",
      );
      return;
    }
    state = state.copyWith(busy: false, error: null);
    // After the join, never before: the OS dialog must not hold up the search.
    unawaited(_askForNotifications());
  }

  /// Shown once per app run when notifications are blocked for good.
  bool _notificationsHintShown = false;

  /// A search is only useful if the match can reach the user while the app is
  /// in the background, and the search itself shows as a notification, so a
  /// search start asks for notification permission when it is still askable,
  /// and says how to turn it on when Android will no longer ask. A user who
  /// granted the permission but switched notifications off in the app's own
  /// settings is left alone: that was their choice.
  Future<void> _askForNotifications() async {
    final push = ref.read(pushControllerProvider.notifier);
    final status = await push.refreshStatus(loadPreferences: false);
    if (!ref.mounted || !status.available) return;
    switch (status.permission) {
      case PushPermissionStatus.prompt:
        await push.enablePush(silent: true);
      case PushPermissionStatus.denied:
        if (_notificationsHintShown) return;
        _notificationsHintShown = true;
        ref.read(toastsProvider).warning(
              "Notifications are off - turn them on in Settings so we can tell you when you're matched",
              duration: const Duration(seconds: 5),
            );
      case PushPermissionStatus.granted:
      case PushPermissionStatus.unsupported:
        return;
    }
  }

  Future<void> cancelSearch() async {
    if (state.busy) return;
    state = state.copyWith(busy: true, error: null);
    final ack = await _emitAck('queue:cancel', const <String, Object?>{});
    if (!ref.mounted) return;
    if (!ack.ok) {
      state = state.copyWith(
        busy: false,
        error: ack.error ?? "Couldn't cancel search.",
      );
      return;
    }
    state = state.copyWith(
      status: InstantMatchStatus.idle,
      step: InstantMatchStep.people,
      queuedAtMs: null,
      busy: false,
      error: null,
    );
  }

  Future<bool> requestDirectMatch(SearchingNowEntry person) async {
    final targetId = person.user.id;
    if (targetId == null || targetId.isEmpty || state.busy) return false;
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return false;
    }
    final user = ref.read(sessionControllerProvider).user;
    final campus = (user?.collegeName?.trim().isNotEmpty == true)
        ? user!.collegeName!.trim()
        : 'Campus';

    final payload = <String, Object?>{'targetUserId': targetId};
    if (state.status == InstantMatchStatus.idle) {
      payload['search'] = <String, Object?>{
        'campus': campus,
        'activity': person.activity,
        'timePreference':
            person.timePreference.isNotEmpty ? person.timePreference : 'now',
        'location': const <String, Object?>{},
      };
    }

    state = state.copyWith(busy: true, error: null);
    final ack = await _emitAck('match:request', payload);
    if (!ref.mounted) return false;
    state = state.copyWith(busy: false);
    if (!ack.ok) {
      final message = ack.error ?? "Couldn't send match request.";
      // 409: a pass or an unanswered match between the two moments ago
      // ("They passed just now. You can ask again in 4 min."). Not a fault,
      // so a plain notice rather than an error.
      if (ack.data['code'] == 409) {
        ref.read(toastsProvider).notice(message);
      } else {
        ref.read(toastsProvider).error(message);
      }
      return false;
    }
    return true;
  }

  Future<void> acceptMatch() async {
    final match = state.activeMatch;
    if (match == null || state.busy) return;
    unawaited(HapticFeedback.lightImpact());
    state = state.copyWith(
      status: InstantMatchStatus.waiting,
      busy: true,
      error: null,
    );
    final ack = await _emitAck('match:respond', <String, Object?>{
      'matchId': match.matchId,
      'action': 'accept',
    });
    if (!ref.mounted) return;
    if (!ack.ok) {
      state = state.copyWith(
        status: InstantMatchStatus.matchFound,
        busy: false,
        error: ack.error ?? "Couldn't accept match.",
      );
      ref.read(toastsProvider).error(ack.error ?? "Couldn't accept match.");
      return;
    }
    state = state.copyWith(busy: false);
  }

  Future<void> declineOrWithdrawMatch() async {
    final match = state.activeMatch;
    if (match == null || state.busy) return;
    state = state.copyWith(busy: true, error: null);
    final ack = await _emitAck('match:respond', <String, Object?>{
      'matchId': match.matchId,
      'action': 'decline',
    });
    if (!ref.mounted) return;
    state = state.copyWith(busy: false);
    if (!ack.ok) {
      ref.read(toastsProvider).error(ack.error ?? "Couldn't update match.");
    }
  }

  /// Called when `MatchPopup` accept countdown reaches 0 (IM-24: never auto-declines).
  void handleMatchTimeout() {
    if (state.status != InstantMatchStatus.matchFound &&
        state.status != InstantMatchStatus.waiting) {
      return;
    }
    state = state.copyWith(status: InstantMatchStatus.timedOut);
    _timedOutResyncTimer?.cancel();
    _timedOutResyncTimer = Timer(_timedOutResyncDelay, () {
      if (ref.mounted && state.status == InstantMatchStatus.timedOut) {
        unawaited(resync());
      }
    });
  }

  // ── Chat Overlay & Leaving ─────────────────────────────────────────────────

  void openMatchChat() {
    final user = ref.read(sessionControllerProvider).user;
    if (user == null || !user.isVerified) return;
    if (state.chat == null && state.recentMatch?.chatId == null) return;
    state = state.copyWith(
      sheetOpen: false,
      chatOverlayOpen: true,
      unreadCount: 0,
    );
    _markEndedShown();
    if (state.chat?.isActive == true) {
      _scheduleReadReceipt();
    }
  }

  void closeMatchChat() {
    final isEnded = state.chat != null && !state.chat!.isActive;
    if (isEnded) dismissEnded();
    state = state.copyWith(chatOverlayOpen: false);
  }

  void dismissEnded() {
    final c = state.chat;
    if (c != null && !c.isActive) {
      _dismissedMatchId = c.matchId;
      _persistSeenEnded(c.matchId);
      state = state.copyWith(chat: null, recentMatch: null);
    }
  }

  /// Leaves the current live match (or dismisses an already-ended match) and
  /// deliberately skips `STEP_PEOPLE` straight to `STEP_ACTIVITY`.
  Future<void> leaveMatch({bool alreadyEnded = false}) async {
    if (state.leaving) return;
    final currentChat = state.chat;
    if (!alreadyEnded && currentChat?.isActive == true) {
      state = state.copyWith(leaving: true);
      final ack = await _emitAck('instant_match:leave', <String, Object?>{
        if (currentChat!.matchId.isNotEmpty) 'matchId': currentChat.matchId,
      });
      if (!ref.mounted) return;
      if (!ack.ok) {
        state = state.copyWith(leaving: false);
        ref.read(toastsProvider).error(ack.error ?? "Couldn't leave match.");
        return;
      }
    }
    if (currentChat != null && currentChat.matchId.isNotEmpty) {
      _dismissedMatchId = currentChat.matchId;
      _persistSeenEnded(currentChat.matchId);
    }
    _countedMessageIds.clear();
    _unreadSessionMatchId = null;
    state = state.copyWith(
      leaving: false,
      status: InstantMatchStatus.idle,
      step: InstantMatchStep.activity,
      stepDirection: 1,
      sheetOpen: true,
      chatOverlayOpen: false,
      activeMatch: null,
      recentMatch: null,
      chat: null,
      unreadCount: 0,
      selectedActivity: null,
      selectedTime: null,
      optionalDetail: '',
      selectedArea: '',
      error: null,
    );
  }

  Future<({bool ok, Map<String, Object?> data, String? error})> _emitAck(
    String event,
    Map<String, Object?> payload,
  ) async {
    final rt = ref.read(realtimeProvider);
    if (rt == null || !rt.connected) {
      return (
        ok: false,
        data: const <String, Object?>{},
        error: 'You are offline - try again when connected',
      );
    }
    try {
      final raw = await rt.emitWithAck(event, [payload], _socketAckTimeout);
      final first = raw.isNotEmpty && raw.first is Map
          ? (raw.first as Map).cast<String, Object?>()
          : const <String, Object?>{};
      if (first['status'] == 'ok') {
        return (ok: true, data: first, error: null);
      }
      return (
        ok: false,
        data: first,
        error: first['error']?.toString() ?? 'Request failed.',
      );
    } on Object catch (err) {
      return (
        ok: false,
        data: const <String, Object?>{},
        error: err.toString().contains('timed out')
            ? 'You are offline - try again when connected'
            : 'Connection lost. Try again.',
      );
    }
  }
}

const Object _sentinel = Object();
