import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../communities/communities.dart';
import '../domain/message_preview.dart';

/// Quoted reply preview rendered inside a [MessageBubble] (`ReplyPreviewContent.jsx`).
class ReplyPreviewContent extends ConsumerWidget {
  const ReplyPreviewContent({
    super.key,
    required this.replyTo,
    required this.isMe,
    this.viewerId,
    this.onTap,
  });

  final MessageReplyTo replyTo;
  final bool isMe;
  final String? viewerId;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final desc = describeReplyPreview(replyTo);
    final isOwnOriginal = replyTo.from == 'me' ||
        (viewerId != null && viewerId!.isNotEmpty && replyTo.senderId == viewerId);
    final authorLabel = replyTo.senderName.trim().isNotEmpty
        ? replyTo.senderName.trim()
        : (isOwnOriginal ? 'You' : 'Replying to');

    final bg = isMe
        ? const Color.fromRGBO(255, 255, 255, 0.17)
        : (colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.08)
            : const Color.fromRGBO(0, 0, 0, 0.07));
    final currentColor = isMe ? const Color(0xFFFFFFFF) : colors.textMain;
    final bodyColor = currentColor.withValues(
      alpha: desc.isMutedItalic ? 0.72 : 0.90,
    );

    final thumbRef = desc.thumbRef;
    // A shared person, community or group shows its own picture, 26 px, as
    // the web's ReplyEntityAvatar does (a circle for a profile, the
    // community shape for a community); without one, the avatar's fallback.
    final Widget? entityAvatar = switch (desc.kind) {
      ReplyPreviewKind.sharedProfile => UserAvatar(avatar: desc.avatarRef, size: 26, name: desc.text),
      ReplyPreviewKind.groupInvite => UserAvatar(avatar: desc.avatarRef, size: 26, name: desc.text, group: true),
      ReplyPreviewKind.sharedCommunity => CommunityAvatar(
          community: CommunitySummary.fromJson({
            'id': (desc.entityId?.isNotEmpty ?? false) ? desc.entityId : 'shared-community',
            'name': desc.text,
            'avatarKey': ?desc.avatarRef,
            'color': ?desc.entityColor,
          }),
          size: 26,
        ),
      _ => null,
    };
    final IconPathData? kindIcon = switch (desc.kind) {
      ReplyPreviewKind.photo || ReplyPreviewKind.gif => MeetifyyIcons.imageIcon,
      ReplyPreviewKind.video => MeetifyyIcons.video,
      ReplyPreviewKind.voice => MeetifyyIcons.mic,
      ReplyPreviewKind.file => MeetifyyIcons.fileText,
      ReplyPreviewKind.link => MeetifyyIcons.link2,
      ReplyPreviewKind.groupInvite ||
      ReplyPreviewKind.sharedCommunity =>
        MeetifyyIcons.users,
      ReplyPreviewKind.sharedProfile => MeetifyyIcons.user,
      ReplyPreviewKind.sharedActivity => MeetifyyIcons.calendar,
      ReplyPreviewKind.sharedPost ||
      ReplyPreviewKind.sharedConfession =>
        MeetifyyIcons.messageSquare,
      ReplyPreviewKind.unsent => MeetifyyIcons.ban,
      ReplyPreviewKind.unavailable => MeetifyyIcons.alertCircle,
      _ => null,
    };

    Widget body = Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: const BoxConstraints(minWidth: 150),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12.4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 4,
            child: ColoredBox(color: currentColor),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 8, 11, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  authorLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 12.3,
                    weight: FontWeight.w600,
                    color: currentColor,
                  ).copyWith(letterSpacing: 0.1),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (entityAvatar != null) ...[
                      entityAvatar,
                      const SizedBox(width: 8),
                    ] else if (thumbRef != null && thumbRef.isNotEmpty) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          width: 34,
                          height: 34,
                          child: _ReplyThumbnail(
                            thumbRef: thumbRef,
                            fallbackIcon: kindIcon,
                            iconColor: bodyColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ] else if (kindIcon != null) ...[
                      Opacity(
                        opacity: 0.85,
                        child: MeetifyyIcon(
                          kindIcon,
                          size: 15,
                          color: currentColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        desc.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 13.3,
                          height: 1.35,
                          style: desc.isMutedItalic
                              ? FontStyle.italic
                              : FontStyle.normal,
                          color: bodyColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (onTap != null) {
      body = Pressable(
        onTap: onTap,
        pressedScale: 0.98,
        semanticLabel: 'Jump to replied message from $authorLabel',
        child: body,
      );
    }
    return body;
  }
}

class _ReplyThumbnail extends ConsumerWidget {
  const _ReplyThumbnail({
    required this.thumbRef,
    this.fallbackIcon,
    required this.iconColor,
  });

  final String thumbRef;
  final IconPathData? fallbackIcon;
  final Color iconColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.postThumbSources(thumbRef);
    if (sources.isEmpty) {
      return fallbackIcon != null
          ? Center(
              child: MeetifyyIcon(fallbackIcon!, size: 15, color: iconColor),
            )
          : ColoredBox(color: context.colors.bgSoft);
    }
    return Image(
      image: ResizeImage(
        MediaImage(
          ref: thumbRef,
          variant: 'reply-thumb',
          sources: sources,
          loader: loader,
        ),
        width: 112,
        height: 112,
        policy: ResizeImagePolicy.fit,
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallbackIcon != null
          ? Center(
              child: MeetifyyIcon(fallbackIcon!, size: 15, color: iconColor),
            )
          : ColoredBox(color: context.colors.bgSoft),
    );
  }
}

/// Reply dock shown directly above the text composer while composing a reply.
class ComposerReplyBar extends StatelessWidget {
  const ComposerReplyBar({
    super.key,
    required this.replyTo,
    required this.onDismiss,
    this.viewerId,
  });

  final MessageReplyTo replyTo;
  final VoidCallback onDismiss;
  final String? viewerId;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final desc = describeReplyPreview(replyTo);
    final isOwn = replyTo.from == 'me' ||
        (viewerId != null && viewerId!.isNotEmpty && replyTo.senderId == viewerId);
    final authorLabel = isOwn
        ? 'yourself'
        : (replyTo.senderName.trim().isNotEmpty ? replyTo.senderName.trim() : 'User');

    final padding = MediaQuery.paddingOf(context);
    return Container(
      margin: EdgeInsets.fromLTRB(
        12 + padding.left,
        0,
        12 + padding.right,
        2,
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: colors.isDark ? const Color(0xFF1D1D20) : colors.bgWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colors.isDark
              ? const Color.fromRGBO(255, 255, 255, 0.09)
              : colors.border,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 32,
            decoration: BoxDecoration(
              color: colors.primaryInk,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Replying to $authorLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w600,
                    color: colors.primaryInk,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  desc.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    style: desc.isMutedItalic ? FontStyle.italic : FontStyle.normal,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          Pressable(
            onTap: onDismiss,
            semanticLabel: 'Cancel reply',
            child: SizedBox(
              width: 32,
              height: 32,
              child: Center(
                child: MeetifyyIcon(
                  MeetifyyIcons.x,
                  size: 18,
                  color: colors.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
