import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/offline_guard.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../domain/group_membership.dart';
import '../domain/group_settings.dart';
import 'conversations_controller.dart';

@immutable
class GroupDetailsState {
  const GroupDetailsState({
    this.details,
    this.joinActivity = const <JoinRequestActivityItem>[],
    this.loading = false,
    this.busy = false,
    this.error,
  });

  final GroupDetails? details;
  final List<JoinRequestActivityItem> joinActivity;
  final bool loading;
  final bool busy;
  final String? error;

  GroupDetailsState copyWith({
    GroupDetails? details,
    List<JoinRequestActivityItem>? joinActivity,
    bool? loading,
    bool? busy,
    String? error,
    bool clearError = false,
  }) =>
      GroupDetailsState(
        details: details ?? this.details,
        joinActivity: joinActivity ?? this.joinActivity,
        loading: loading ?? this.loading,
        busy: busy ?? this.busy,
        error: clearError ? null : (error ?? this.error),
      );
}

final groupDetailsControllerProvider = NotifierProvider.autoDispose
    .family<GroupDetailsController, GroupDetailsState, String>(
  GroupDetailsController.new,
);

/// Manages Group Info, Members/Roles, Settings, Join Requests, and Invite Links
/// (`GET /api/group-chats/:id/details`).
class GroupDetailsController extends Notifier<GroupDetailsState> {
  GroupDetailsController(this.groupId);

  final String groupId;

  MeetifyyApi get _api => ref.read(apiProvider);
  String? get _viewerId => ref.read(sessionControllerProvider).user?.id;

  @override
  GroupDetailsState build() {
    final realtime = ref.watch(realtimeProvider);
    if (realtime != null && groupId.isNotEmpty) {
      final sub = realtime.events.listen(_onSocketEvent);
      ref.onDispose(() => unawaited(sub.cancel()));
    }
    if (groupId.isNotEmpty) {
      unawaited(Future.microtask(refresh));
    }
    return GroupDetailsState(loading: groupId.isNotEmpty);
  }

  void _onSocketEvent(SocketEvent event) {
    final raw = event.data;
    if (raw is! Map) return;
    final nested = JsonReader.mapOrNull(raw['data']);
    final data = nested ?? raw;
    final convId =
        (data['conversationId'] ??
                data['publicId'] ??
                data['internalId'] ??
                raw['conversationId'] ??
                raw['publicId'] ??
                raw['internalId'])
            ?.toString();
    final d = state.details;
    final matches = convId == groupId ||
        (d != null &&
            (convId == d.id ||
                convId == d.publicId ||
                convId == d.internalId));
    if (!matches) return;

    switch (event.name) {
      case 'group:member_added':
      case 'group:member_removed':
        final removed = event.name == 'group:member_removed';
        final targetId = (data['targetUserId'] ?? data['userId'])?.toString();
        if (removed && targetId != null && targetId == _viewerId) {
          state = const GroupDetailsState();
          return;
        }
        unawaited(refresh());
      case 'group:role_changed':
      case 'group:join_requests':
      case 'conversation:updated':
        unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    if (groupId.isEmpty) return;
    if (state.details == null) {
      state = state.copyWith(loading: true, clearError: true);
    }
    try {
      final details = await _api.messages.getGroupDetails(groupId);
      if (!ref.mounted) return;
      state = state.copyWith(details: details, loading: false);
      if (details.isAdmin) {
        unawaited(refreshJoinActivity());
      }
    } on ApiFailure catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: err.message.isNotEmpty ? err.message : 'Could not load group info',
      );
    }
  }

  Future<void> refreshJoinActivity() async {
    if (groupId.isEmpty) return;
    try {
      final items = await _api.messages.getGroupJoinRequestActivity(groupId);
      if (!ref.mounted) return;
      state = state.copyWith(joinActivity: items);
    } on ApiFailure {
      // Optional timeline for reviewers only.
    }
  }

  Future<bool> updateInfo({
    String? name,
    String? description,
    Uint8List? avatarBytes,
    String? avatarFilename,
    bool removeAvatar = false,
  }) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    state = state.copyWith(busy: true, clearError: true);
    try {
      String? avatarKey;
      if (avatarBytes != null) {
        final uploaded = await uploadProcessedImage(
          mediaApi: _api.media,
          bytes: avatarBytes,
          filename: avatarFilename ?? 'group_avatar.png',
          folder: 'avatars',
          maxEdge: 512,
          thumbEdge: 160,
        );
        avatarKey = uploaded.media.key;
      }
      await _api.messages.updateGroupInfo(
        groupId,
        name: name?.trim(),
        description: description?.trim(),
        avatarKey: removeAvatar ? '' : avatarKey,
        avatar: removeAvatar ? '' : avatarKey,
      );
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      state = state.copyWith(busy: false);
      ref.read(toastsProvider).success('Group info updated');
      return true;
    } on ImageUploadException catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(busy: false, error: err.message);
      ref.read(toastsProvider).error(err.message);
      return false;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      final msg =
          err.message.isNotEmpty ? err.message : 'Could not update group info';
      state = state.copyWith(busy: false, error: msg);
      ref.read(toastsProvider).error(msg);
      return false;
    }
  }

  Future<bool> updateSettings({
    String? whoCanJoin,
    String? editGroupPermission,
  }) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    final current = state.details;
    if (current == null) return false;
    final nextJoin =
        whoCanJoin != null ? GroupWhoCanJoin.normalize(whoCanJoin) : null;
    final nextEdit = editGroupPermission != null
        ? GroupEditPermission.normalize(editGroupPermission)
        : null;
    state = state.copyWith(
      details: current.copyWith(
        whoCanJoin: nextJoin ?? current.whoCanJoin,
        editGroupPermission: nextEdit ?? current.editGroupPermission,
      ),
    );
    try {
      await _api.messages.updateGroupSettings(
        groupId,
        whoCanJoin: nextJoin,
        editGroupPermission: nextEdit,
      );
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      ref.read(toastsProvider).notice('Group settings updated');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(details: current);
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : 'Could not update settings',
          );
      return false;
    }
  }

  Future<bool> addMembers(List<String> userIds) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    final current = state.details;
    if (current != null &&
        current.memberCount + userIds.length > maxGroupMembers) {
      ref.read(toastsProvider).error(groupFullMessage);
      return false;
    }
    state = state.copyWith(busy: true);
    try {
      for (final uid in userIds) {
        await _api.messages.addGroupMember(groupId, uid);
      }
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      state = state.copyWith(busy: false);
      ref.read(toastsProvider).success(
            userIds.length == 1 ? 'Member added' : 'Members added',
          );
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(busy: false);
      ref.read(toastsProvider).error(
            err is HttpFailure && err.code?.toUpperCase() == groupFullCode
                ? groupFullMessage
                : (err.message.isNotEmpty ? err.message : 'Could not add member'),
          );
      return false;
    }
  }

  Future<bool> removeMember(String targetUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.removeGroupMember(groupId, targetUserId);
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      ref.read(toastsProvider).notice('Member removed');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : 'Could not remove member',
          );
      return false;
    }
  }

  Future<bool> promoteAdmin(String targetUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.promoteGroupAdmin(groupId, targetUserId);
      if (!ref.mounted) return true;
      await refresh();
      if (!ref.mounted) return true;
      ref.read(toastsProvider).notice('Promoted to admin');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : 'Could not update role',
          );
      return false;
    }
  }

  Future<bool> demoteAdmin(String targetUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.demoteGroupAdmin(groupId, targetUserId);
      if (!ref.mounted) return true;
      await refresh();
      if (!ref.mounted) return true;
      ref.read(toastsProvider).notice('Removed admin role');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : 'Could not update role',
          );
      return false;
    }
  }

  Future<bool> transferOwnership(String targetUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    state = state.copyWith(busy: true);
    try {
      await _api.messages.transferGroupOwnership(groupId, targetUserId);
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      state = state.copyWith(busy: false);
      ref.read(toastsProvider).success('Ownership transferred');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(busy: false);
      ref.read(toastsProvider).error(
            err.message.isNotEmpty
                ? err.message
                : 'Could not transfer ownership',
          );
      return false;
    }
  }

  Future<bool> acceptRequest(String targetUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.acceptGroupJoinRequest(groupId, targetUserId);
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      ref.read(toastsProvider).success('Request accepted');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            err is HttpFailure && err.code?.toUpperCase() == groupFullCode
                ? groupFullMessage
                : (err.message.isNotEmpty
                    ? err.message
                    : 'Could not accept request'),
          );
      return false;
    }
  }

  Future<bool> declineRequest(String targetUserId) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.declineGroupJoinRequest(groupId, targetUserId);
      if (!ref.mounted) return true;
      await refresh();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (!ref.mounted) return true;
      ref.read(toastsProvider).notice('Request declined');
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : 'Could not decline request',
          );
      return false;
    }
  }

  Future<GroupInviteLink?> createInviteLink() async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return null;
    try {
      final link = await _api.messages.createGroupInviteLink(groupId);
      return link;
    } on ApiFailure catch (err) {
      if (ref.mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty
                  ? err.message
                  : 'Could not create invite link',
            );
      }
      return null;
    }
  }

  Future<bool> resetInviteLinks() async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return false;
    try {
      await _api.messages.resetGroupInviteLinks(groupId);
      if (ref.mounted) {
        ref.read(toastsProvider).notice('Invite links reset');
      }
      return true;
    } on ApiFailure catch (err) {
      if (ref.mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty
                  ? err.message
                  : 'Could not reset invite links',
            );
      }
      return false;
    }
  }
}
