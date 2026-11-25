import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../domain/conversation_url.dart';
import 'conversations_controller.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

const int maxClientIdLength = 128;

const Set<String> _forwardableShareTypes = <String>{
  'postShare',
  'profileShare',
  'communityShare',
  'activityShare',
  'confessionShare',
};

/// Generates a CSPRNG operation ID for forwarding (`forwardDelivery.js`).
String newForwardOperationId() {
  final rng = math.Random.secure();
  final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Deterministic client ID (`fwd_<opId>_<recipientId>` capped at 128 chars).
String forwardClientId(String operationId, String recipientId) {
  final full = 'fwd_${operationId}_$recipientId';
  return full.length > maxClientIdLength
      ? full.substring(0, maxClientIdLength)
      : full;
}

/// Returns share payload if forwardable (`group_invite` is intentionally omitted).
Map<String, Object?>? forwardedInviteData(ChatMessage msg) {
  final invite = msg.inviteData;
  if (invite == null || invite.isEmpty) return null;
  final type = invite['type']?.toString();
  if (type == null || !_forwardableShareTypes.contains(type)) return null;
  return invite;
}

/// Opens a direct message thread with [targetUserId], checking verification,
/// existing DM lookup, and falling back to `/messages/new?user=<id>`.
Future<void> openDirectMessage(
  BuildContext context,
  WidgetRef ref, {
  required String targetUserId,
  UserProfile? targetProfile,
  ConversationPartner? partner,
}) async {
  if (targetUserId.isEmpty) return;
  final currentUser = ref.read(sessionControllerProvider).user;
  if (currentUser?.isVerified != true) {
    if (context.mounted) {
      await showVerificationSheet(
        context,
        message: 'Verify your account with a live selfie to send messages.',
        isPending: currentUser?.isVerificationPending ?? false,
      );
    }
    return;
  }

  final convs = ref.read(conversationsProvider);
  for (final c in convs.items) {
    if (!c.isGroup && c.targetUser?.id == targetUserId) {
      if (context.mounted) unawaited(context.openPage<void>(generateConversationUrl(c), effect: PageEffect.none));
      return;
    }
  }

  final resolvedPartner = partner ??
      (targetProfile != null
          ? ConversationPartner(
              id: targetProfile.id.isNotEmpty ? targetProfile.id : targetUserId,
              username: targetProfile.username,
              displayName: targetProfile.displayName,
              avatar: targetProfile.avatar,
            )
          : null);
  if (resolvedPartner != null) {
    ref
        .read(conversationsProvider.notifier)
        .rememberDraftPartner(resolvedPartner);
  }

  try {
    final existing = await ref.read(apiProvider).messages.lookupDm(targetUserId);
    if (!context.mounted) return;
    if (existing != null && existing.publicId.isNotEmpty) {
      final slug = slugifyConversationName(resolvedPartner?.shownName);
      unawaited(
        context.openPage<void>(
          '/messages/$slug/${Uri.encodeComponent(existing.publicId)}',
          effect: PageEffect.none,
        ),
      );
      return;
    }
  } on ApiFailure {
    // Fall back to draft DM route on lookup error.
  }

  if (context.mounted) {
    unawaited(context.openPage<void>(generateDraftConversationUrl(targetUserId), effect: PageEffect.none));
  }
}

/// Target descriptor passed when forwarding a message or sharing an entity
/// into chats (`forwardMessages`).
@immutable
class ForwardRecipient {
  const ForwardRecipient({
    required this.id,
    this.isExistingConversation = false,
  });

  final String id;
  final bool isExistingConversation;
}

/// Forwards [message] (or custom [inviteData]) to [recipients], skipping
/// `group_invite` cards and deduplicating via `forwardClientId`. With [toast]
/// false nothing is announced: the caller (the share sheet) shows the outcome.
Future<({int succeeded, List<String> failedIds})> forwardMessageToChats(
  WidgetRef ref, {
  required List<ForwardRecipient> recipients,
  ChatMessage? message,
  String? customText,
  Map<String, Object?>? customInviteData,
  String? operationId,
  bool toast = true,
}) async {
  if (recipients.isEmpty) return (succeeded: 0, failedIds: const <String>[]);
  final opId = operationId ?? newForwardOperationId();
  final api = ref.read(apiProvider).messages;
  final convNotifier = ref.read(conversationsProvider.notifier);
  final toasts = ref.read(toastsProvider);

  final invite = customInviteData ??
      (message != null ? forwardedInviteData(message) : null);
  final rawText = customText ?? (message?.text ?? '');
  final textToSend =
      (rawText.trim().isEmpty && invite != null) ? '' : rawText.trim();
  final hasMedia = message != null &&
      message.mediaUrl != null &&
      message.mediaUrl!.isNotEmpty &&
      !message.isUnsent;

  final results = await Future.wait<({String id, ChatMessage? sent})>(
    recipients.map((target) async {
      final cId = forwardClientId(opId, target.id);
      try {
        var convId = target.id;
        if (!target.isExistingConversation) {
          final dm = await api.createDm(target.id);
          convId = dm.publicId.isNotEmpty ? dm.publicId : dm.id;
        }
        final input = SendMessageInput(
          text: textToSend,
          clientId: cId,
          tempId: cId,
          mediaUrl: hasMedia ? message.mediaUrl : null,
          mediaType: hasMedia ? message.mediaType : null,
          thumbnailUrl: hasMedia ? message.thumbnailUrl : null,
          width: hasMedia ? message.width : null,
          height: hasMedia ? message.height : null,
          duration: hasMedia ? message.duration : null,
          placeholder: hasMedia ? message.placeholder : null,
          mentions: message?.mentions ?? const <PostMention>[],
          inviteData: invite,
        );
        final sent = await api.sendMessage(convId, input);
        return (id: target.id, sent: sent);
      } on ApiFailure {
        return (id: target.id, sent: null);
      }
    }),
  );

  var succeeded = 0;
  final failedIds = <String>[];
  for (final r in results) {
    if (r.sent != null) {
      convNotifier.applyMessageToList(r.sent!, countUnread: false);
      succeeded++;
    } else {
      failedIds.add(r.id);
    }
  }

  if (succeeded > 0) {
    unawaited(convNotifier.refresh());
    if (!toast) {
      // The sheet says so itself (a "Sent" button, "Not sent" under a name).
    } else if (failedIds.isEmpty) {
      toasts.success(succeeded == 1 ? 'Sent' : 'Sent to $succeeded chats');
    } else {
      toasts.notice('Sent to $succeeded, ${failedIds.length} failed');
    }
  } else if (failedIds.isNotEmpty && toast) {
    toasts.error('Could not forward message');
  }
  return (succeeded: succeeded, failedIds: failedIds);
}
