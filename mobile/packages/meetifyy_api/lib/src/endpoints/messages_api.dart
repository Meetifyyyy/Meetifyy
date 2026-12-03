import '../api_client.dart';
import '../models/message_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/messages/*`, `/api/dm/*`, `/api/group-chats/*`, and `/api/group-invites/*`
/// (`core/api/endpoints.js`).
class MessagesApi {
  MessagesApi(this._client);

  final ApiClient _client;

  static String _seg(String id) => Uri.encodeComponent(id);

  // ── Unified /api/messages ──────────────────────────────────────────────────

  /// `GET /api/messages`.
  Future<List<ConversationSummary>> getConversations({
    int limit = 50,
    int offset = 0,
    bool eligibleOnly = false,
    String search = '',
  }) =>
      _client.get(
        '/api/messages',
        (data) {
          final list = data is List
              ? data
              : (JsonReader.mapOrNull(data)?['conversations'] as List<Object?>? ??
                  const <Object?>[]);
          return List.unmodifiable([
            for (final item in list)
              if (JsonReader.mapOrNull(item) != null)
                ConversationSummary.fromJson(item),
          ]);
        },
        query: {
          'limit': '$limit',
          'offset': '$offset',
          // Message requests come with the first page, flagged `isRequest`, and
          // take no room from the inbox's own page.
          if (eligibleOnly) 'eligibleOnly': 'true' else 'requests': 'separate',
          if (search.trim().isNotEmpty) 'search': search.trim(),
        },
      );

  /// `POST /api/messages/:conversationId/accept`: moves a message request to
  /// the inbox.
  Future<void> acceptRequest(String conversationId) => _client.post(
        '/api/messages/${_seg(conversationId)}/accept',
        ApiClient.ignoreBody,
      );

  /// `GET /api/messages/unread-summary`.
  Future<UnreadSummaryResponse> getUnreadSummary() => _client.get(
        '/api/messages/unread-summary',
        UnreadSummaryResponse.fromJson,
      );

  /// `GET /api/messages/:conversationId`.
  Future<MessagesHistoryPage> getHistory(
    String conversationId, {
    String? before,
    int limit = 50,
  }) =>
      _client.get(
        '/api/messages/${_seg(conversationId)}',
        MessagesHistoryPage.fromJson,
        query: {
          'limit': '$limit',
          if (before != null && before.isNotEmpty) 'before': before,
        },
      );

  /// `GET /api/messages/:conversationId/media`.
  Future<ConversationMediaPage> getConversationMedia(
    String conversationId, {
    String? before,
    int limit = 30,
  }) =>
      _client.get(
        '/api/messages/${_seg(conversationId)}/media',
        ConversationMediaPage.fromJson,
        query: {
          'limit': '$limit',
          if (before != null && before.isNotEmpty) 'before': before,
        },
      );

  /// `POST /api/messages/:conversationId/messages`.
  Future<ChatMessage> sendMessage(
    String conversationId,
    SendMessageInput input,
  ) =>
      _client.post(
        '/api/messages/${_seg(conversationId)}/messages',
        ChatMessage.fromJson,
        body: input.toJson(includeConversationId: false),
      );

  /// `POST /api/messages/:conversationId/read`.
  Future<void> markAsRead(String conversationId) => _client.post(
        '/api/messages/${_seg(conversationId)}/read',
        ApiClient.ignoreBody,
      );

  /// `PATCH /api/messages/:conversationId/mute`.
  Future<void> setMuted(String conversationId, {required bool muted}) =>
      _client.patch(
        '/api/messages/${_seg(conversationId)}/mute',
        ApiClient.ignoreBody,
        body: {'muted': muted},
      );

  /// `PATCH /api/messages/:conversationId/pin`.
  Future<void> setPinned(String conversationId, {required bool pinned}) =>
      _client.patch(
        '/api/messages/${_seg(conversationId)}/pin',
        ApiClient.ignoreBody,
        body: {'pinned': pinned},
      );

  /// `POST /api/messages/:conversationId/clear`.
  Future<void> clearChat(String conversationId) => _client.post(
        '/api/messages/${_seg(conversationId)}/clear',
        ApiClient.ignoreBody,
      );

  /// `DELETE /api/messages/:conversationId/conversations`.
  Future<void> deleteConversation(String conversationId) => _client.delete(
        '/api/messages/${_seg(conversationId)}/conversations',
        ApiClient.ignoreBody,
      );

  /// `DELETE /api/messages/msg/:messageId`.
  Future<void> unsendMessage(String messageId) => _client.delete(
        '/api/messages/msg/${_seg(messageId)}',
        ApiClient.ignoreBody,
      );

  /// `DELETE /api/messages/msg/:messageId/for-me`.
  Future<void> deleteMessageForMe(String messageId) => _client.delete(
        '/api/messages/msg/${_seg(messageId)}/for-me',
        ApiClient.ignoreBody,
      );

  /// `POST /api/messages/:messageId/react`.
  Future<void> reactToMessage(String messageId, String reaction) =>
      _client.post(
        '/api/messages/${_seg(messageId)}/react',
        ApiClient.ignoreBody,
        body: {'reaction': reaction},
      );

  // ── Direct Messages /api/dm ────────────────────────────────────────────────

  /// `GET /api/dm/lookup/:targetUserId`. Returns null if no DM exists.
  Future<DmConversationRef?> lookupDm(String targetUserId) => _client.get(
        '/api/dm/lookup/${_seg(targetUserId)}',
        (data) {
          final map = JsonReader.mapOrNull(data);
          if (map == null || map.isEmpty) return null;
          final ref = DmConversationRef.fromJson(map);
          return ref.publicId.isEmpty ? null : ref;
        },
      );

  /// `GET /api/dm/eligibility/:targetUserId`.
  Future<DmEligibility> getDmEligibility(String targetUserId) => _client.get(
        '/api/dm/eligibility/${_seg(targetUserId)}',
        DmEligibility.fromJson,
      );

  /// `POST /api/dm`.
  Future<DmConversationRef> createDm(String targetUserId) => _client.post(
        '/api/dm',
        DmConversationRef.fromJson,
        body: {'targetUserId': targetUserId},
      );

  /// Share / Forward / Activity-invite direct send (`useMessageActions.js`).
  ///
  /// Routes `c_<id>` legacy campus groups to `POST /api/group-chats/:id/messages`
  /// and all other IDs to `POST /api/dm/:id/messages`, matching web behavior.
  Future<ChatMessage> sendDirectMessage(
    String conversationId,
    SendMessageInput input,
  ) {
    final isLegacyCampus = conversationId.startsWith('c_');
    final targetId =
        isLegacyCampus ? conversationId.substring(2) : conversationId;
    final path = isLegacyCampus
        ? '/api/group-chats/${_seg(targetId)}/messages'
        : '/api/dm/${_seg(targetId)}/messages';
    return _client.post(
      path,
      ChatMessage.fromJson,
      body: input.toJson(includeConversationId: false),
    );
  }

  /// `POST /api/dm/invite`.
  Future<ChatMessage> sendGroupInviteCard({
    required String targetUserId,
    required String groupId,
    String? clientId,
  }) =>
      _client.post(
        '/api/dm/invite',
        ChatMessage.fromJson,
        body: {
          'targetUserId': targetUserId,
          'groupId': groupId,
          if (clientId != null && clientId.isNotEmpty) 'clientId': clientId,
        },
      );

  // ── Group Chats & Invites (/api/group-chats & /api/group-invites) ──────────

  /// `POST /api/group-chats`.
  Future<ConversationSummary> createGroup({
    required String name,
    List<String> userIds = const <String>[],
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/group-chats',
        ConversationSummary.fromJson,
        body: {
          'name': name,
          if (userIds.isNotEmpty) 'userIds': userIds,
        },
        flags: RequestFlags(idempotent: true, idempotencyKey: idempotencyKey),
      );

  /// `GET /api/group-chats/:id/details`.
  Future<GroupDetails> getGroupDetails(String groupId) => _client.get(
        '/api/group-chats/${_seg(groupId)}/details',
        GroupDetails.fromJson,
      );

  /// `PATCH /api/group-chats/:id/info`.
  Future<Map<String, Object?>> updateGroupInfo(
    String groupId, {
    String? name,
    String? description,
    String? avatarKey,
    String? avatar,
  }) =>
      _client.patch(
        '/api/group-chats/${_seg(groupId)}/info',
        ApiClient.objectBody,
        body: {
          'name': ?name,
          'description': ?description,
          'avatarKey': ?avatarKey,
          'avatar': ?avatar,
        },
      );

  /// `PATCH /api/group-chats/:id/settings`.
  Future<void> updateGroupSettings(
    String groupId, {
    bool? groupUpdatesActive,
    String? whoCanJoin,
    String? visibility,
    bool? allowSharing,
    String? editGroupPermission,
  }) =>
      _client.patch(
        '/api/group-chats/${_seg(groupId)}/settings',
        ApiClient.ignoreBody,
        body: {
          'groupUpdatesActive': ?groupUpdatesActive,
          'whoCanJoin': ?whoCanJoin,
          'visibility': ?visibility,
          'allowSharing': ?allowSharing,
          'editGroupPermission': ?editGroupPermission,
        },
      );

  /// `PATCH /api/group-chats/:id/permissions`.
  Future<void> updateGroupPermissions(String groupId, String permission) =>
      _client.patch(
        '/api/group-chats/${_seg(groupId)}/permissions',
        ApiClient.ignoreBody,
        body: {'permission': permission},
      );

  /// `POST /api/group-chats/:id/members`.
  Future<void> addGroupMember(String groupId, String userId) => _client.post(
        '/api/group-chats/${_seg(groupId)}/members',
        ApiClient.ignoreBody,
        body: {'userId': userId},
      );

  /// `DELETE /api/group-chats/:id/members/:targetUserId`.
  Future<void> removeGroupMember(String groupId, String targetUserId) =>
      _client.delete(
        '/api/group-chats/${_seg(groupId)}/members/${_seg(targetUserId)}',
        ApiClient.ignoreBody,
      );

  /// `POST /api/group-chats/:id/leave`.
  Future<void> leaveGroup(String groupId) => _client.post(
        '/api/group-chats/${_seg(groupId)}/leave',
        ApiClient.ignoreBody,
      );

  /// `POST /api/group-chats/:id/end`.
  Future<void> endGroup(String groupId) => _client.post(
        '/api/group-chats/${_seg(groupId)}/end',
        ApiClient.ignoreBody,
      );

  /// `POST /api/group-chats/:id/owner`.
  Future<void> transferGroupOwnership(String groupId, String targetUserId) =>
      _client.post(
        '/api/group-chats/${_seg(groupId)}/owner',
        ApiClient.ignoreBody,
        body: {'targetUserId': targetUserId},
      );

  /// `POST /api/group-chats/:id/admins`.
  Future<void> promoteGroupAdmin(String groupId, String targetUserId) =>
      _client.post(
        '/api/group-chats/${_seg(groupId)}/admins',
        ApiClient.ignoreBody,
        body: {'targetUserId': targetUserId},
      );

  /// `DELETE /api/group-chats/:id/admins/:targetUserId`.
  Future<void> demoteGroupAdmin(String groupId, String targetUserId) =>
      _client.delete(
        '/api/group-chats/${_seg(groupId)}/admins/${_seg(targetUserId)}',
        ApiClient.ignoreBody,
      );

  /// `POST /api/group-chats/:id/requests/:targetUserId/accept`.
  Future<void> acceptGroupJoinRequest(String groupId, String targetUserId) =>
      _client.post(
        '/api/group-chats/${_seg(groupId)}/requests/${_seg(targetUserId)}/accept',
        ApiClient.ignoreBody,
      );

  /// `POST /api/group-chats/:id/requests/:targetUserId/decline`.
  Future<void> declineGroupJoinRequest(String groupId, String targetUserId) =>
      _client.post(
        '/api/group-chats/${_seg(groupId)}/requests/${_seg(targetUserId)}/decline',
        ApiClient.ignoreBody,
      );

  /// `GET /api/group-chats/:id/join-requests/activity`.
  Future<List<JoinRequestActivityItem>> getGroupJoinRequestActivity(
    String groupId,
  ) =>
      _client.get(
        '/api/group-chats/${_seg(groupId)}/join-requests/activity',
        (data) {
          final map = JsonReader.mapOrNull(data);
          final list = map?['items'] as List<Object?>? ?? const <Object?>[];
          return List.unmodifiable([
            for (final item in list)
              if (JsonReader.mapOrNull(item) != null)
                JoinRequestActivityItem.fromJson(item),
          ]);
        },
      );

  /// `POST /api/group-chats/:id/invite-links`.
  Future<GroupInviteLink> createGroupInviteLink(String groupId) => _client.post(
        '/api/group-chats/${_seg(groupId)}/invite-links',
        GroupInviteLink.fromJson,
      );

  /// `POST /api/group-chats/:id/invite-links/reset`.
  Future<void> resetGroupInviteLinks(String groupId) => _client.post(
        '/api/group-chats/${_seg(groupId)}/invite-links/reset',
        ApiClient.ignoreBody,
      );

  /// `GET /api/group-chats/:id/invite`.
  Future<GroupInvitePreview> getGroupInviteByGroup(
    String groupId, {
    String? code,
    String? messageId,
  }) =>
      _client.get(
        '/api/group-chats/${_seg(groupId)}/invite',
        GroupInvitePreview.fromJson,
        query: {
          if (code != null && code.isNotEmpty) 'code': code,
          if (messageId != null && messageId.isNotEmpty) 'messageId': messageId,
        },
      );

  /// `GET /api/group-invites/:code`.
  Future<GroupInvitePreview> getGroupInviteByCode(String code) => _client.get(
        '/api/group-invites/${_seg(code)}',
        GroupInvitePreview.fromJson,
      );

  /// `POST /api/group-chats/:id/join`.
  Future<GroupJoinResult> joinOrRequestGroup(
    String groupId, {
    String? code,
    String? messageId,
  }) =>
      _client.post(
        '/api/group-chats/${_seg(groupId)}/join',
        GroupJoinResult.fromJson,
        body: {
          if (code != null && code.isNotEmpty) 'code': code,
          if (messageId != null && messageId.isNotEmpty) 'messageId': messageId,
        },
      );
}
