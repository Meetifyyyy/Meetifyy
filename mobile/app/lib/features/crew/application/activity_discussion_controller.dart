import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/network/offline_guard.dart';

@immutable
class ActivityDiscussionState {
  const ActivityDiscussionState({
    this.messages = const <ActivityDiscussionMessage>[],
    this.nextCursor,
    this.hasMore = false,
    this.loading = false,
    this.loadingEarlier = false,
    this.loaded = false,
    this.sending = false,
    this.sendError,
    this.error,
  });

  final List<ActivityDiscussionMessage> messages;
  final String? nextCursor;
  final bool hasMore;
  final bool loading;
  final bool loadingEarlier;
  final bool loaded;
  final bool sending;
  final String? sendError;
  final Object? error;

  ActivityDiscussionState copyWith({
    List<ActivityDiscussionMessage>? messages,
    Object? nextCursor = _sentinel,
    bool? hasMore,
    bool? loading,
    bool? loadingEarlier,
    bool? loaded,
    bool? sending,
    Object? sendError = _sentinel,
    Object? error = _sentinel,
  }) =>
      ActivityDiscussionState(
        messages: messages ?? this.messages,
        nextCursor: identical(nextCursor, _sentinel)
            ? this.nextCursor
            : nextCursor as String?,
        hasMore: hasMore ?? this.hasMore,
        loading: loading ?? this.loading,
        loadingEarlier: loadingEarlier ?? this.loadingEarlier,
        loaded: loaded ?? this.loaded,
        sending: sending ?? this.sending,
        sendError: identical(sendError, _sentinel)
            ? this.sendError
            : sendError as String?,
        error: identical(error, _sentinel) ? this.error : error,
      );
}

final activityDiscussionProvider = NotifierProvider.autoDispose
    .family<ActivityDiscussionController, ActivityDiscussionState, String>(
  ActivityDiscussionController.new,
);

/// Inline activity discussion controller (`useActivityDiscussion.js`):
/// joins/leaves `activity_<id>` socket room, catches up on reconnect, appends
/// `activity_discussion:new` ignoring self-echo, paginates older messages via
/// `before`, and sends idempotent messages.
class ActivityDiscussionController extends Notifier<ActivityDiscussionState> {
  ActivityDiscussionController(this.rawActivityId);

  final String rawActivityId;
  late final String _id = cleanActivityId(rawActivityId);

  RealtimeService? _realtime;
  StreamSubscription<SocketEvent>? _eventSub;
  StreamSubscription<SocketLifecycle>? _lifecycleSub;
  bool _joinedOnce = false;
  int _tempSeq = 0;

  @override
  ActivityDiscussionState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final rt = ref.read(realtimeProvider);
    _realtime = rt;
    unawaited(_eventSub?.cancel());
    unawaited(_lifecycleSub?.cancel());
    if (rt != null) {
      _eventSub = rt.events.listen(_onEvent);
      _lifecycleSub = rt.lifecycle.listen(_onLifecycle);
      if (rt.connected) {
        _joinRoom();
      }
    }
    ref.onDispose(() {
      unawaited(_eventSub?.cancel());
      unawaited(_lifecycleSub?.cancel());
      _eventSub = null;
      _lifecycleSub = null;
      final activeRt = _realtime;
      if (activeRt != null && activeRt.connected) {
        activeRt.emit('activity:leave', [
          {'activityId': _id},
        ]);
      }
    });
    unawaited(Future<void>.microtask(loadInitial));
    return const ActivityDiscussionState(loading: true);
  }

  void _joinRoom() {
    final rt = _realtime;
    if (rt == null || !rt.connected) return;
    rt.emit('activity:join', [
      {'activityId': _id},
    ]);
    if (_joinedOnce) {
      unawaited(loadInitial(silent: true));
    }
    _joinedOnce = true;
  }

  void _onLifecycle(SocketLifecycle lc) {
    if (!ref.mounted) return;
    if (lc is SocketConnected) {
      _joinRoom();
    }
  }

  void _onEvent(SocketEvent event) {
    if (!ref.mounted) return;
    if (event.name == 'activity:access_denied' ||
        event.name == 'activity:access_revoked') {
      final map = JsonReader.mapOrNull(event.data);
      if (cleanActivityId((map?['activityId'] ?? '').toString()) == _id) {
        state = const ActivityDiscussionState(loaded: true);
      }
      return;
    }
    if (event.name != 'activity_discussion:new') return;
    final map = JsonReader.mapOrNull(event.data);
    if (map == null) return;
    try {
      final msg = ActivityDiscussionMessage.fromJson(map);
      if (msg.activityId.isNotEmpty && msg.activityId != _id) return;
      final myId = ref.read(sessionControllerProvider).user?.id ?? '';
      if (myId.isNotEmpty && msg.userId == myId) return;
      if (state.messages.any((m) => m.id == msg.id)) return;
      state = state.copyWith(
        messages: List<ActivityDiscussionMessage>.unmodifiable([
          ...state.messages,
          msg,
        ]),
      );
    } on Object {
      // Ignore malformed live message.
    }
  }

  Future<void> loadInitial({bool silent = false}) async {
    if (!ref.read(onlineProvider)) {
      state = state.copyWith(loading: false);
      return;
    }
    if (!silent) state = state.copyWith(loading: true, error: null);
    try {
      final page = await ref
          .read(apiProvider)
          .activities
          .getDiscussion(_id, limit: 20);
      if (!ref.mounted) return;
      final existingById = <String, ActivityDiscussionMessage>{
        for (final m in page.messages) m.id: m,
      };
      // Preserve any optimistic/live messages newer than fetched page.
      for (final m in state.messages) {
        if (m.isPending || !existingById.containsKey(m.id)) {
          existingById[m.id] = m;
        }
      }
      final sorted = existingById.values.toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      state = state.copyWith(
        messages: List<ActivityDiscussionMessage>.unmodifiable(sorted),
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
        loading: false,
        loaded: true,
        error: null,
      );
    } on Object catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        loaded: true,
        error: state.messages.isEmpty ? err : null,
      );
    }
  }

  Future<void> loadEarlier() async {
    if (state.loadingEarlier || !state.hasMore || state.nextCursor == null) {
      return;
    }
    if (!ref.read(onlineProvider)) return;
    state = state.copyWith(loadingEarlier: true);
    try {
      final page = await ref.read(apiProvider).activities.getDiscussion(
            _id,
            before: state.nextCursor,
            limit: 20,
          );
      if (!ref.mounted) return;
      final existingIds = state.messages.map((m) => m.id).toSet();
      final merged = <ActivityDiscussionMessage>[
        for (final m in page.messages)
          if (!existingIds.contains(m.id)) m,
        ...state.messages,
      ];
      state = state.copyWith(
        messages: List<ActivityDiscussionMessage>.unmodifiable(merged),
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
        loadingEarlier: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingEarlier: false);
    }
  }

  void clearSendError() {
    if (state.sendError != null) state = state.copyWith(sendError: null);
  }

  /// One key per message, kept while the same text is resent after an error
  /// (useActivityDiscussion.js), so a resend whose first response was lost
  /// cannot post it twice.
  final SubmissionKey _sendKey = SubmissionKey();

  /// Sends a discussion message with optimistic pending bubble + idempotency key.
  /// Returns `true` on success; on failure restores draft via caller and sets `sendError`.
  Future<bool> send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || state.sending) return false;
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    final me = ref.read(sessionControllerProvider).user;
    if (me == null) return false;

    final tempId = 'pending_${++_tempSeq}_${DateTime.now().millisecondsSinceEpoch}';
    final optimistic = ActivityDiscussionMessage(
      id: tempId,
      activityId: _id,
      userId: me.id,
      text: text,
      createdAt: DateTime.now(),
      user: ActivityUserSummary(
        id: me.id,
        username: me.username,
        displayName: me.shownName,
        avatar: me.avatar,
        isCampusRep: me.isCampusRep,
      ),
      isPending: true,
    );
    state = state.copyWith(
      messages: List<ActivityDiscussionMessage>.unmodifiable([
        ...state.messages,
        optimistic,
      ]),
      sending: true,
      sendError: null,
    );

    try {
      final sent = await ref.read(apiProvider).activities.sendDiscussionMessage(
            _id,
            text,
            idempotencyKey: _sendKey.keyFor({'activityId': _id, 'text': text}),
          );
      _sendKey.done();
      if (!ref.mounted) return true;
      final replaced = [
        for (final m in state.messages)
          if (m.id == tempId) sent else if (m.id != sent.id) m,
      ];
      state = state.copyWith(
        messages: List<ActivityDiscussionMessage>.unmodifiable(replaced),
        sending: false,
        sendError: null,
      );
      return true;
    } on HttpFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        messages: List<ActivityDiscussionMessage>.unmodifiable(
          state.messages.where((m) => m.id != tempId),
        ),
        sending: false,
        sendError: err.status == 403 && err.message.isNotEmpty
            ? err.message
            : 'Failed to send. Tap to retry.',
      );
      return false;
    } on Object {
      if (!ref.mounted) return false;
      state = state.copyWith(
        messages: List<ActivityDiscussionMessage>.unmodifiable(
          state.messages.where((m) => m.id != tempId),
        ),
        sending: false,
        sendError: 'Failed to send. Tap to retry.',
      );
      return false;
    }
  }
}

const Object _sentinel = Object();
