import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../domain/conversation_starters.dart';

@immutable
class InstantMatchChatMsg {
  const InstantMatchChatMsg({
    required this.id,
    required this.text,
    required this.senderId,
    required this.createdAt,
    this.type = 'TEXT',
    this.pending = false,
    this.failed = false,
  });

  final String id;
  final String text;
  final String senderId;
  final DateTime createdAt;
  final String type;
  final bool pending;
  final bool failed;

  bool get isSystem => type.toLowerCase() == 'system';
}

@immutable
class InstantMatchChatViewState {
  const InstantMatchChatViewState({
    this.messages = const <InstantMatchChatMsg>[],
    this.loading = true,
    this.sending = false,
    this.partnerTyping = false,
    this.startersDismissed = false,
    this.sendError,
  });

  final List<InstantMatchChatMsg> messages;
  final bool loading;
  final bool sending;
  final bool partnerTyping;
  final bool startersDismissed;
  final String? sendError;

  int get realMessageCount => messages.where((m) => !m.isSystem).length;

  bool get showStarters =>
      !startersDismissed && realMessageCount < startersMessageThreshold;

  InstantMatchChatViewState copyWith({
    List<InstantMatchChatMsg>? messages,
    bool? loading,
    bool? sending,
    bool? partnerTyping,
    bool? startersDismissed,
    Object? sendError = _sentinel,
  }) =>
      InstantMatchChatViewState(
        messages: messages ?? this.messages,
        loading: loading ?? this.loading,
        sending: sending ?? this.sending,
        partnerTyping: partnerTyping ?? this.partnerTyping,
        startersDismissed: startersDismissed ?? this.startersDismissed,
        sendError: identical(sendError, _sentinel)
            ? this.sendError
            : sendError as String?,
      );
}

final instantMatchChatViewProvider = NotifierProvider.autoDispose.family<
    InstantMatchChatViewController, InstantMatchChatViewState, String>(
  InstantMatchChatViewController.new,
);

/// Ephemeral Instant Match chat thread controller (zero draft persistence,
/// zero regular Messages cache pollution, auto-purges on session end).
class InstantMatchChatViewController
    extends Notifier<InstantMatchChatViewState> {
  InstantMatchChatViewController(this.conversationId);

  final String conversationId;
  StreamSubscription<SocketEvent>? _sub;
  Timer? _typingTimer;
  int _tempSeq = 0;

  /// One client id per message, kept while the same text is resent after an
  /// error: the server drops a repeated client id, so a resend whose first
  /// response was lost is not a second message.
  final SubmissionKey _sendKey = SubmissionKey();

  @override
  InstantMatchChatViewState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final rt = ref.watch(realtimeProvider);
    unawaited(_sub?.cancel());
    if (rt != null) {
      _sub = rt.events.listen(_onEvent);
    }
    ref.onDispose(() {
      unawaited(_sub?.cancel());
      _typingTimer?.cancel();
    });
    unawaited(Future<void>.microtask(loadHistory));
    return const InstantMatchChatViewState(loading: true);
  }

  void _onEvent(SocketEvent ev) {
    if (!ref.mounted) return;
    final map = JsonReader.mapOrNull(ev.data);
    if (map == null) return;

    if (ev.name == 'typing:start' || ev.name == 'typing:stop') {
      final cid = map['conversationId']?.toString();
      if (cid != conversationId) return;
      final myId = ref.read(sessionControllerProvider).user?.id;
      if (map['userId']?.toString() == myId) return;
      _typingTimer?.cancel();
      if (ev.name == 'typing:start') {
        state = state.copyWith(partnerTyping: true);
        _typingTimer = Timer(const Duration(seconds: 4), () {
          if (ref.mounted) state = state.copyWith(partnerTyping: false);
        });
      } else {
        state = state.copyWith(partnerTyping: false);
      }
      return;
    }

    if (ev.name != 'message:new') return;
    final raw = JsonReader.mapOrNull(map['message']) ?? map;
    final candidates = [
      raw['conversationId']?.toString(),
      raw['publicId']?.toString(),
      raw['internalId']?.toString(),
      map['conversationId']?.toString(),
    ];
    if (!candidates.contains(conversationId)) return;
    final parsed = _parseMessage(raw);
    if (parsed == null) return;
    if (state.messages.any((m) => m.id == parsed.id)) return;
    state = state.copyWith(
      messages: List<InstantMatchChatMsg>.unmodifiable([
        ...state.messages,
        parsed,
      ]),
      partnerTyping: false,
    );
  }

  Future<void> loadHistory() async {
    if (conversationId.isEmpty) {
      state = state.copyWith(loading: false);
      return;
    }
    try {
      final history = await ref
          .read(apiProvider)
          .messages
          .getHistory(conversationId, limit: 50);
      if (!ref.mounted) return;
      final parsed = <InstantMatchChatMsg>[
        for (final m in history.messages)
          InstantMatchChatMsg(
            id: m.id,
            text: m.text,
            senderId: m.senderId,
            createdAt: DateTime.tryParse(m.createdAt) ?? DateTime.now(),
            type: m.type,
          ),
      ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      state = state.copyWith(
        messages: List<InstantMatchChatMsg>.unmodifiable(parsed),
        loading: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false);
    }
  }

  void dismissStarters() {
    if (!state.startersDismissed) {
      state = state.copyWith(startersDismissed: true);
    }
  }

  void emitTyping(bool typing) {
    final rt = ref.read(realtimeProvider);
    if (rt == null || !rt.connected || conversationId.isEmpty) return;
    rt.emit(typing ? 'typing:start' : 'typing:stop', [
      {'conversationId': conversationId},
    ]);
  }

  Future<bool> send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || conversationId.isEmpty) return false;
    if (!ref.read(onlineProvider)) {
      state = state.copyWith(sendError: offlineMessage);
      return false;
    }
    final meId = ref.read(sessionControllerProvider).user?.id ?? '';
    final tempId = 'im_tmp_${++_tempSeq}_${DateTime.now().millisecondsSinceEpoch}';
    final optimistic = InstantMatchChatMsg(
      id: tempId,
      text: text,
      senderId: meId,
      createdAt: DateTime.now(),
      pending: true,
    );
    state = state.copyWith(
      messages: List<InstantMatchChatMsg>.unmodifiable([
        ...state.messages,
        optimistic,
      ]),
      sending: true,
      sendError: null,
    );

    try {
      final sent = await ref.read(apiProvider).messages.sendDirectMessage(
            conversationId,
            SendMessageInput(
              text: text,
              clientId: _sendKey.keyFor({'conversationId': conversationId, 'text': text}),
            ),
          );
      _sendKey.done();
      if (!ref.mounted) return true;
      final confirmed = InstantMatchChatMsg(
        id: sent.id,
        text: sent.text,
        senderId: sent.senderId.isNotEmpty ? sent.senderId : meId,
        createdAt: DateTime.tryParse(sent.createdAt) ?? DateTime.now(),
        type: sent.type,
      );
      final next = <InstantMatchChatMsg>[
        for (final m in state.messages)
          if (m.id == tempId) confirmed else if (m.id != confirmed.id) m,
      ];
      state = state.copyWith(
        messages: List<InstantMatchChatMsg>.unmodifiable(next),
        sending: false,
        sendError: null,
      );
      return true;
    } on HttpFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        messages: List<InstantMatchChatMsg>.unmodifiable(
          state.messages.where((m) => m.id != tempId),
        ),
        sending: false,
        sendError: err.message.isNotEmpty ? err.message : "Couldn't send message.",
      );
      return false;
    } on Object {
      if (!ref.mounted) return false;
      state = state.copyWith(
        messages: List<InstantMatchChatMsg>.unmodifiable(
          state.messages.where((m) => m.id != tempId),
        ),
        sending: false,
        sendError: "Couldn't send message.",
      );
      return false;
    }
  }

  static InstantMatchChatMsg? _parseMessage(Map<String, Object?> map) {
    final id = map['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final senderMap = map['sender'] is Map
        ? (map['sender'] as Map).cast<String, Object?>()
        : null;
    return InstantMatchChatMsg(
      id: id,
      text: (map['text'] ?? map['content'] ?? '').toString(),
      senderId: (map['senderId'] ?? senderMap?['id'] ?? '').toString(),
      createdAt:
          DateTime.tryParse(map['createdAt']?.toString() ?? '') ?? DateTime.now(),
      type: (map['type'] ?? 'TEXT').toString(),
    );
  }
}

const Object _sentinel = Object();
