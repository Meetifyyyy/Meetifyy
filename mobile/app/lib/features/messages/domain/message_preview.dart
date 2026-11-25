import 'package:meetifyy_api/meetifyy_api.dart';

const String unsentPreviewText = 'This message was unsent';
final RegExp _whitespaceRe = RegExp(r'\s+');
final RegExp _videoFileRe = RegExp(
  r'\.(mp4|webm|ogv|mov|m4v)(?:[?#]|$)',
  caseSensitive: false,
);

enum ReplyPreviewKind {
  text,
  photo,
  gif,
  sticker,
  video,
  voice,
  file,
  sharedPost,
  sharedProfile,
  sharedCommunity,
  sharedActivity,
  sharedEvent,
  sharedConfession,
  groupInvite,
  link,
  unsent,
  unavailable,
}

class ReplyPreviewDescription {
  const ReplyPreviewDescription({
    required this.kind,
    required this.text,
    this.thumbRef,
    this.isMutedItalic = false,
    this.avatarRef,
    this.entityColor,
    this.entityId,
  });

  final ReplyPreviewKind kind;
  final String text;
  final String? thumbRef;
  final bool isMutedItalic;

  /// A shared profile's, community's or group's picture (`avatarKey`).
  final String? avatarRef;

  /// A community without a picture: its colour (`entityColor`).
  final String? entityColor;
  final String? entityId;
}

/// A server share type (reply-preview.util.ts `describeShare`) or an invite
/// type, as a preview kind; null for a type the app does not know.
ReplyPreviewKind? _shareKind(String? type) => switch (type) {
      'post' || 'postShare' => ReplyPreviewKind.sharedPost,
      'profile' || 'profileShare' => ReplyPreviewKind.sharedProfile,
      'community' || 'communityShare' => ReplyPreviewKind.sharedCommunity,
      'activity' || 'activityShare' => ReplyPreviewKind.sharedActivity,
      'event' || 'eventShare' => ReplyPreviewKind.sharedEvent,
      'confession' || 'confessionShare' => ReplyPreviewKind.sharedConfession,
      'group_invite' => ReplyPreviewKind.groupInvite,
      _ => null,
    };

/// `KIND_LABEL` (replyPreview.js) for a shared entity with no title.
String _shareLabel(ReplyPreviewKind kind) => switch (kind) {
      ReplyPreviewKind.sharedPost => 'Shared post',
      ReplyPreviewKind.sharedProfile => 'Shared profile',
      ReplyPreviewKind.sharedCommunity => 'Shared community',
      ReplyPreviewKind.sharedActivity => 'Shared activity',
      ReplyPreviewKind.sharedEvent => 'Shared event',
      ReplyPreviewKind.sharedConfession => 'Shared confession',
      ReplyPreviewKind.groupInvite => 'Group invite',
      _ => 'Message',
    };

String clampReplySnippet(String raw, {int maxChars = 120}) {
  final clean = raw.replaceAll(_whitespaceRe, ' ').trim();
  if (clean.length <= maxChars) return clean;
  return '${clean.substring(0, maxChars - 1)}…';
}

/// Conversation-list preview label (`messagePreview.js`).
String conversationPreviewText({
  required String text,
  String? mediaType,
  String? mediaUrl,
  Map<String, Object?>? inviteData,
  bool isUnsent = false,
  bool isSystem = false,
  bool isGroup = false,
  String senderId = '',
  String senderName = '',
  String? viewerId,
  bool includeGroupSender = true,
}) {
  String body;
  if (isUnsent) {
    body = unsentPreviewText;
  } else if (inviteData != null && inviteData.isNotEmpty) {
    final shareType = inviteData['type']?.toString();
    body = switch (shareType) {
      'postShare' => 'Shared a post',
      'profileShare' => 'Shared a profile',
      'communityShare' => 'Shared a community',
      'activityShare' => 'Shared an activity',
      'confessionShare' => 'Shared a confession',
      'group_invite' => (inviteData['groupName']?.toString().trim().isNotEmpty ??
              false)
          ? 'Group invite: ${inviteData['groupName'].toString().trim()}'
          : 'Group invite',
      _ => text.trim().isNotEmpty ? text.trim() : 'Message',
    };
  } else if (text.trim().isNotEmpty) {
    body = text.trim();
  } else if (mediaType != null || (mediaUrl != null && mediaUrl.isNotEmpty)) {
    final mt = (mediaType ?? '').toLowerCase();
    if (mt == 'audio' || mt.startsWith('audio/')) {
      body = 'Voice message';
    } else if (mt == 'video' || mt.startsWith('video/')) {
      body = 'Video';
    } else if (mt == 'image' || mt.startsWith('image/')) {
      body = 'Photo';
    } else {
      body = 'Attachment';
    }
  } else {
    body = 'Message';
  }

  if (!isGroup || !includeGroupSender || isSystem || body.startsWith('@')) {
    return body;
  }
  final isYou =
      (viewerId != null && viewerId.isNotEmpty && senderId == viewerId) ||
          senderName == 'You';
  if (isYou) {
    if (body.startsWith('@')) return body;
    return 'You: $body';
  }
  final first = senderName.trim();
  if (first.isEmpty) return body;
  return '$first: $body';
}

/// Preview string for a live [ChatMessage] applied into the inbox list.
String messagePreviewFromChat(
  ChatMessage message, {
  String? viewerId,
  bool isGroup = false,
}) =>
    conversationPreviewText(
      text: message.text,
      mediaType: message.mediaType,
      mediaUrl: message.mediaUrl,
      inviteData: message.inviteData,
      isUnsent: message.isUnsent,
      isSystem: message.isSystem,
      isGroup: isGroup,
      senderId: message.senderId,
      senderName: message.senderName,
      viewerId: viewerId,
    );

/// Structured description for `ReplyPreviewContent` (both composer bar and
/// quoted bubble block, matching `replyPreview.js`).
ReplyPreviewDescription describeReplyPreview(MessageReplyTo? reply) {
  if (reply == null) {
    return const ReplyPreviewDescription(
      kind: ReplyPreviewKind.unavailable,
      text: 'Message unavailable',
      isMutedItalic: true,
    );
  }
  if (reply.isUnsent) {
    return const ReplyPreviewDescription(
      kind: ReplyPreviewKind.unsent,
      text: 'This message was deleted',
      isMutedItalic: true,
    );
  }
  final invite = reply.inviteData;
  // The server's snapshot of a quoted share (a reply loaded from history or
  // pushed by the socket): shareType and shareTitle, no inviteData. Without
  // this the quote read "Message" (replyPreview.js `resolveShare`).
  if ((invite == null || invite.isEmpty) && reply.shareType != null) {
    final kind = _shareKind(reply.shareType);
    final title = reply.shareTitle?.trim() ?? '';
    return ReplyPreviewDescription(
      kind: kind ?? ReplyPreviewKind.text,
      text: title.isNotEmpty ? clampReplySnippet(title) : _shareLabel(kind ?? ReplyPreviewKind.text),
      avatarRef: reply.shareAvatar,
      entityColor: reply.shareColor,
      entityId: reply.shareId,
    );
  }
  if (invite != null && invite.isNotEmpty) {
    final shareType = invite['type']?.toString();
    String firstNonEmpty(List<Object?> candidates, String fallback) {
      for (final c in candidates) {
        if (c is String && c.trim().isNotEmpty) return clampReplySnippet(c);
      }
      return fallback;
    }

    final post =
        reply.post ?? (invite['post'] is Map ? invite['post'] as Map : null);
    final profile = invite['profile'] is Map ? invite['profile'] as Map : null;
    final community = invite['community'] is Map ? invite['community'] as Map : null;
    final activity = invite['activity'] is Map ? invite['activity'] as Map : null;
    final event = invite['event'] is Map ? invite['event'] as Map : null;
    String? picture(Map<Object?, Object?>? entity, List<String> keys) {
      for (final k in keys) {
        final v = entity?[k];
        if (v is String && v.trim().isNotEmpty) return v.trim();
      }
      return null;
    }

    return switch (shareType) {
      'postShare' || 'post' => ReplyPreviewDescription(
          kind: ReplyPreviewKind.sharedPost,
          text: firstNonEmpty(
            [
              post?['text'],
              post?['content'],
              post?['authorDisplayName'],
              post?['authorName'],
              reply.text,
            ],
            'Shared post',
          ),
        ),
      'profileShare' || 'profile' => ReplyPreviewDescription(
          kind: ReplyPreviewKind.sharedProfile,
          text: firstNonEmpty(
            [profile?['displayName'], profile?['name'], profile?['username']],
            'Shared profile',
          ),
          avatarRef: picture(profile, const ['avatar', 'avatarUrl']),
          entityId: profile?['id']?.toString(),
        ),
      'communityShare' || 'community' => ReplyPreviewDescription(
          kind: ReplyPreviewKind.sharedCommunity,
          text: firstNonEmpty([community?['name']], 'Shared community'),
          avatarRef: picture(community, const ['avatarKey', 'avatar']),
          entityColor: community?['color']?.toString(),
          entityId: community?['id']?.toString(),
        ),
      'eventShare' || 'event' => ReplyPreviewDescription(
          kind: ReplyPreviewKind.sharedEvent,
          text: firstNonEmpty([event?['title'], event?['name']], 'Shared event'),
        ),
      'activityShare' || 'activity' => ReplyPreviewDescription(
          kind: ReplyPreviewKind.sharedActivity,
          text: firstNonEmpty([activity?['title']], 'Shared activity'),
        ),
      'confessionShare' || 'confession' => const ReplyPreviewDescription(
          kind: ReplyPreviewKind.sharedConfession,
          text: 'Shared confession',
        ),
      'group_invite' => ReplyPreviewDescription(
          kind: ReplyPreviewKind.groupInvite,
          text: (invite['groupName']?.toString().trim().isNotEmpty ?? false)
              ? invite['groupName'].toString().trim()
              : 'Group invite',
          avatarRef: picture(invite, const ['groupAvatar', 'avatarKey', 'avatar']),
          entityId: (invite['groupId'] ?? invite['conversationId'])?.toString(),
        ),
      _ => ReplyPreviewDescription(
          kind: ReplyPreviewKind.text,
          text: clampReplySnippet(
            reply.text.isNotEmpty ? reply.text : 'Message',
          ),
        ),
    };
  }
  final mt = (reply.mediaType ?? '').toLowerCase();
  final hasText = reply.text.trim().isNotEmpty;
  if (mt == 'audio' || mt.startsWith('audio/')) {
    return ReplyPreviewDescription(
      kind: ReplyPreviewKind.voice,
      text: hasText ? clampReplySnippet(reply.text) : 'Voice message',
    );
  }
  if (mt == 'video' || mt.startsWith('video/')) {
    final rawThumb = reply.thumbnailUrl?.trim();
    final safeThumb = (rawThumb != null &&
            rawThumb.isNotEmpty &&
            rawThumb != reply.mediaUrl?.trim() &&
            !_videoFileRe.hasMatch(rawThumb))
        ? rawThumb
        : null;
    return ReplyPreviewDescription(
      kind: ReplyPreviewKind.video,
      text: hasText ? clampReplySnippet(reply.text) : 'Video',
      thumbRef: safeThumb,
    );
  }
  if (mt == 'image/gif' ||
      (reply.mediaUrl?.toLowerCase().endsWith('.gif') ?? false)) {
    return ReplyPreviewDescription(
      kind: ReplyPreviewKind.gif,
      text: hasText ? clampReplySnippet(reply.text) : 'GIF',
      thumbRef: reply.thumbnailUrl ?? reply.mediaUrl,
    );
  }
  if (mt.startsWith('image') || mt == 'image') {
    return ReplyPreviewDescription(
      kind: ReplyPreviewKind.photo,
      text: hasText ? clampReplySnippet(reply.text) : 'Photo',
      thumbRef: reply.thumbnailUrl ?? reply.mediaUrl,
    );
  }
  if (reply.mediaUrl != null && reply.mediaUrl!.isNotEmpty) {
    return ReplyPreviewDescription(
      kind: ReplyPreviewKind.file,
      text: hasText ? clampReplySnippet(reply.text) : 'File',
    );
  }
  if (hasText) {
    return ReplyPreviewDescription(
      kind: ReplyPreviewKind.text,
      text: clampReplySnippet(reply.text),
    );
  }
  return const ReplyPreviewDescription(
    kind: ReplyPreviewKind.text,
    text: 'Message',
  );
}
