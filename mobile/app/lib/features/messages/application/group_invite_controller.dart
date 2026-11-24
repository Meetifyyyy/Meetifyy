import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/offline_guard.dart';
import '../../../core/realtime/realtime_service.dart';
import 'conversations_controller.dart';

/// Query key for fetching a group invite preview either by share code or by
/// group ID + optional code / message ID.
@immutable
class GroupInviteQuery {
  const GroupInviteQuery({
    this.code,
    this.groupId,
    this.messageId,
  });

  final String? code;
  final String? groupId;
  final String? messageId;

  @override
  bool operator ==(Object other) =>
      other is GroupInviteQuery &&
      other.code == code &&
      other.groupId == groupId &&
      other.messageId == messageId;

  @override
  int get hashCode => Object.hash(code, groupId, messageId);
}

@immutable
class GroupInviteState {
  const GroupInviteState({
    this.preview,
    this.loading = true,
    this.submitting = false,
    this.error,
  });

  final GroupInvitePreview? preview;
  final bool loading;
  final bool submitting;
  final String? error;

  GroupInviteState copyWith({
    GroupInvitePreview? preview,
    bool? loading,
    bool? submitting,
    String? error,
    bool clearError = false,
  }) =>
      GroupInviteState(
        preview: preview ?? this.preview,
        loading: loading ?? this.loading,
        submitting: submitting ?? this.submitting,
        error: clearError ? null : (error ?? this.error),
      );
}

final groupInviteControllerProvider = NotifierProvider.autoDispose
    .family<GroupInviteController, GroupInviteState, GroupInviteQuery>(
  GroupInviteController.new,
);

/// Handles `/g/:code`, inline group-invite cards, and non-member join panels.
class GroupInviteController extends Notifier<GroupInviteState> {
  GroupInviteController(this.query);

  final GroupInviteQuery query;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  GroupInviteState build() {
    final realtime = ref.watch(realtimeProvider);
    if (realtime != null) {
      final sub = realtime.events
          .where((e) =>
              e.name == 'group:join_request_decided' ||
              e.name == 'group:member_added' ||
              e.name == 'group:member_removed')
          .listen((event) {
        final data = event.data;
        if (data is! Map) return;
        final convId = (data['conversationId'] ?? data['publicId'] ?? data['internalId'])
            ?.toString();
        final current = state.preview;
        if (convId != null &&
            current != null &&
            (convId == current.id ||
                convId == current.publicId ||
                convId == current.internalId)) {
          unawaited(refresh());
        }
      });
      ref.onDispose(() => unawaited(sub.cancel()));
    }
    unawaited(Future.microtask(refresh));
    return const GroupInviteState(loading: true);
  }

  Future<void> refresh() async {
    if (state.preview == null) {
      state = state.copyWith(loading: true, clearError: true);
    }
    try {
      final GroupInvitePreview preview;
      if (query.groupId != null && query.groupId!.isNotEmpty) {
        preview = await _api.messages.getGroupInviteByGroup(
          query.groupId!,
          code: query.code,
          messageId: query.messageId,
        );
      } else if (query.code != null && query.code!.isNotEmpty) {
        preview = await _api.messages.getGroupInviteByCode(query.code!);
      } else {
        state = state.copyWith(loading: false, error: 'Invite link is invalid');
        return;
      }
      if (!ref.mounted) return;
      state = GroupInviteState(preview: preview, loading: false);
    } on ApiFailure catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: err.message.isNotEmpty ? err.message : 'Invite unavailable',
      );
    }
  }

  Future<GroupJoinResult?> joinOrRequest() async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return null;
    final current = state.preview;
    final targetGroupId = current?.publicId.isNotEmpty == true
        ? current!.publicId
        : (current?.id ?? query.groupId);
    if (targetGroupId == null || targetGroupId.isEmpty || state.submitting) {
      return null;
    }

    state = state.copyWith(submitting: true, clearError: true);
    try {
      final res = await _api.messages.joinOrRequestGroup(
        targetGroupId,
        code: query.code,
        messageId: query.messageId,
      );
      if (!ref.mounted) return res;
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      await refresh();
      if (!ref.mounted) return res;
      state = state.copyWith(submitting: false);
      if (res.pending) {
        ref.read(toastsProvider).success('Join request sent');
      } else if (res.joined) {
        ref.read(toastsProvider).success(
          current != null ? 'Joined ${current.name}' : 'Joined group',
        );
      }
      return res;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return null;
      final msg = err.message.isNotEmpty ? err.message : 'Could not join group';
      state = state.copyWith(submitting: false, error: msg);
      ref.read(toastsProvider).error(msg);
      return null;
    }
  }
}
