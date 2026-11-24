import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';

/// Value-equal key identifying up to 4 aliases for a single conversation so
/// `.family` providers are never thrashed by fresh `List` allocations.
typedef TypingAliasKey = (String, String, String, String);

TypingAliasKey typingAliasKey([
  String a = '',
  String b = '',
  String c = '',
  String d = '',
]) =>
    (a, b, c, d);

/// Value-equal summary of active typers for one conversation.
@immutable
class TypingSummary {
  const TypingSummary({this.firstName, this.count = 0});

  static const empty = TypingSummary();

  final String? firstName;
  final int count;

  bool get isNotEmpty => count > 0;
  bool get isEmpty => count == 0;

  @override
  bool operator ==(Object other) =>
      other is TypingSummary &&
      other.firstName == firstName &&
      other.count == count;

  @override
  int get hashCode => Object.hash(firstName, count);
}

/// Global live typing state (`conversationId -> { userId -> displayName }`).
final globalTypingProvider =
    NotifierProvider<GlobalTypingController, Map<String, Map<String, String>>>(
  GlobalTypingController.new,
);

/// Watches active typing user summary for any matching conversation alias.
///
/// Uses `.select` with value equality on [TypingSummary] so typing events in
/// unrelated chats never rebuild mounted `ConversationTile` or `ChatHeader` rows.
final conversationTypingProvider = Provider.autoDispose
    .family<TypingSummary, TypingAliasKey>((ref, aliases) {
  return ref.watch(
    globalTypingProvider.select((map) {
      final (a, b, c, d) = aliases;
      if (map.isEmpty) return TypingSummary.empty;
      final merged = <String, String>{};
      for (final alias in [a, b, c, d]) {
        if (alias.isEmpty) continue;
        final entry = map[alias];
        if (entry != null && entry.isNotEmpty) {
          merged.addAll(entry);
        }
      }
      if (merged.isEmpty) return TypingSummary.empty;
      return TypingSummary(
        firstName: merged.values.first,
        count: merged.length,
      );
    }),
  );
});

class GlobalTypingController extends Notifier<Map<String, Map<String, String>>> {
  static const Duration remoteExpiry = Duration(seconds: 5);
  final _expiryTimers = <String, Timer>{};

  String? get _viewerId => ref.read(sessionControllerProvider).user?.id;

  @override
  Map<String, Map<String, String>> build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final realtime = ref.watch(realtimeProvider);
    if (userId != null && realtime != null) {
      final sub = realtime.events.listen(_onEvent);
      ref.onDispose(() {
        unawaited(sub.cancel());
        _clearAllTimers();
      });
    } else {
      ref.onDispose(_clearAllTimers);
    }
    return const <String, Map<String, String>>{};
  }

  void _onEvent(SocketEvent event) {
    final data = event.data;
    if (data is! Map) return;
    switch (event.name) {
      case 'typing:start':
        final convId = data['conversationId']?.toString() ?? '';
        final uId = data['userId']?.toString() ?? '';
        if (convId.isEmpty || uId.isEmpty || uId == _viewerId) return;
        final name = (data['userName'] ?? data['displayName'] ?? data['username'])
                ?.toString()
                .trim() ??
            '';
        _setTyping(convId, uId, name.isNotEmpty ? name : 'Someone');
      case 'typing:stop':
        final convId = data['conversationId']?.toString() ?? '';
        final uId = data['userId']?.toString() ?? '';
        if (convId.isNotEmpty && uId.isNotEmpty) {
          _clearTyping(convId, uId);
        }
      case 'message:new':
        final raw = data['message'] is Map ? (data['message']! as Map) : data;
        final convId =
            (data['conversationId'] ?? raw['conversationId'])?.toString() ?? '';
        final senderId = (raw['senderId'] ?? raw['from'])?.toString() ?? '';
        if (convId.isNotEmpty && senderId.isNotEmpty) {
          _clearTyping(convId, senderId);
        }
      case 'presence:update':
        if (data['status']?.toString() == 'offline') {
          final uId = data['userId']?.toString() ?? '';
          if (uId.isNotEmpty) _clearUserEverywhere(uId);
        }
    }
  }

  void _setTyping(String convId, String userId, String name) {
    final timerKey = '$convId|$userId';
    _expiryTimers[timerKey]?.cancel();
    _expiryTimers[timerKey] = Timer(remoteExpiry, () {
      _expiryTimers.remove(timerKey);
      _clearTyping(convId, userId);
    });

    final convMap = Map<String, String>.of(state[convId] ?? const {});
    convMap[userId] = name;
    state = {
      ...state,
      convId: Map<String, String>.unmodifiable(convMap),
    };
  }

  void _clearTyping(String convId, String userId) {
    final timerKey = '$convId|$userId';
    _expiryTimers.remove(timerKey)?.cancel();
    final existing = state[convId];
    if (existing == null || !existing.containsKey(userId)) return;
    final nextConv = Map<String, String>.of(existing)..remove(userId);
    final nextState = Map<String, Map<String, String>>.of(state);
    if (nextConv.isEmpty) {
      nextState.remove(convId);
    } else {
      nextState[convId] = Map<String, String>.unmodifiable(nextConv);
    }
    state = nextState;
  }

  void _clearUserEverywhere(String userId) {
    final matchingConvs = [
      for (final entry in state.entries)
        if (entry.value.containsKey(userId)) entry.key,
    ];
    for (final convId in matchingConvs) {
      _clearTyping(convId, userId);
    }
  }

  void _clearAllTimers() {
    for (final t in _expiryTimers.values) {
      t.cancel();
    }
    _expiryTimers.clear();
  }
}

final typingControllerProvider =
    NotifierProvider.autoDispose.family<TypingController, String?, String>(
  TypingController.new,
);

/// Outgoing `typing:start` / 2 s idle `typing:stop` emitter for an active chat.
class TypingController extends Notifier<String?> {
  TypingController(this.conversationId);

  static const Duration idleStop = Duration(seconds: 2);

  final String conversationId;
  bool _isTyping = false;
  Timer? _stopTimer;

  @override
  String? build() {
    ref.onDispose(() {
      _stopTimer?.cancel();
      _stopTimer = null;
      _emitStop();
    });
    return null;
  }

  void onKeystroke([String? resolvedConversationId]) {
    final targetId = resolvedConversationId ?? conversationId;
    if (targetId.isEmpty || targetId.startsWith('draft_')) return;
    final realtime = ref.read(realtimeProvider);
    if (realtime == null || !realtime.connected) return;

    if (!_isTyping) {
      _isTyping = true;
      realtime.emit('typing:start', [
        {'conversationId': targetId},
      ]);
    }
    _stopTimer?.cancel();
    _stopTimer = Timer(idleStop, () => stopNow(targetId));
  }

  void stopNow([String? resolvedConversationId]) {
    _stopTimer?.cancel();
    _stopTimer = null;
    _emitStop(resolvedConversationId);
  }

  void _emitStop([String? resolvedConversationId]) {
    if (!_isTyping) return;
    _isTyping = false;
    final targetId = resolvedConversationId ?? conversationId;
    if (targetId.isEmpty || targetId.startsWith('draft_')) return;
    final realtime = ref.read(realtimeProvider);
    if (realtime != null && realtime.connected) {
      realtime.emit('typing:stop', [
        {'conversationId': targetId},
      ]);
    }
  }
}
