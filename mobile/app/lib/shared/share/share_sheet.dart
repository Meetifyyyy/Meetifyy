import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/feedback/toasts.dart';
import '../widgets/user_avatar.dart';

/// Canonical public share URL for a post (`shared/components/modals/ShareSheet.jsx`).
String buildPostShareUrl(String postId) => 'https://meetifyy.app/post/$postId';

/// Canonical public share URL for a user profile.
String buildProfileShareUrl(String username) =>
    'https://meetifyy.app/profile/${Uri.encodeComponent(username)}';

/// Opens the profile share bottom sheet (`ShareProfileModal.jsx`).
Future<void> showShareProfileSheet({
  required BuildContext context,
  required UserProfile profile,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Share profile',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      bottomPadding: 22,
    ),
    builder: (context) => _ShareProfileSheetBody(profile: profile),
  );
}

/// Opens the post share bottom sheet (`ShareSheet.jsx`).
Future<void> showSharePostSheet({
  required BuildContext context,
  required Post post,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Share post',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      bottomPadding: 22,
    ),
    builder: (context) => _SharePostSheetBody(post: post),
  );
}

class _SharePostSheetBody extends ConsumerWidget {
  const _SharePostSheetBody({required this.post});

  final Post post;

  Future<void> _copyLink(BuildContext context, WidgetRef ref) async {
    final url = buildPostShareUrl(post.id);
    await Clipboard.setData(ClipboardData(text: url));
    ref.read(toastsProvider).notice('Link copied');
    if (context.mounted) {
      DragSheet.of(context).close();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = buildPostShareUrl(post.id);
    final snippet = post.content.trim().isNotEmpty
        ? post.content.trim()
        : (post.poll != null
            ? 'Poll · ${post.poll!.options.length} options'
            : (post.media.isNotEmpty ? 'Shared ${post.media.length} media item(s)' : 'Post on Meetifyy'));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Share Post',
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                UserAvatar(
                  avatar: post.author.avatar,
                  size: 36,
                  name: post.author.shownName,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              post.author.shownName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 13.8,
                                weight: FontWeight.w600,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '@${post.author.username}',
                            style: MeetifyyFonts.interStyle(
                              size: 12.5,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        snippet,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          height: 1.4,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                MeetifyyIcon(MeetifyyIcons.link2, size: 17, color: colors.textMuted),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 12.8,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ActionButton(
          label: 'Copy link',
          icon: MeetifyyIcons.copy,
          tone: ActionButtonTone.primary,
          onPressed: () => unawaited(_copyLink(context, ref)),
        ),
      ],
    );
  }
}

class _ShareProfileSheetBody extends ConsumerWidget {
  const _ShareProfileSheetBody({required this.profile});

  final UserProfile profile;

  Future<void> _copyLink(BuildContext context, WidgetRef ref) async {
    final url = buildProfileShareUrl(profile.username);
    await Clipboard.setData(ClipboardData(text: url));
    ref.read(toastsProvider).notice('Link copied');
    if (context.mounted) {
      DragSheet.of(context).close();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = buildProfileShareUrl(profile.username);
    final bio = profile.bio?.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Share Profile',
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                UserAvatar(
                  avatar: profile.avatar,
                  size: 44,
                  name: profile.shownName,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.shownName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 14.5,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '@${profile.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 12.8,
                          color: colors.textMuted,
                        ),
                      ),
                      if (bio != null && bio.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          bio,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 12.8,
                            height: 1.35,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                MeetifyyIcon(MeetifyyIcons.link2, size: 17, color: colors.textMuted),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 12.8,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ActionButton(
          label: 'Copy link',
          icon: MeetifyyIcons.copy,
          tone: ActionButtonTone.primary,
          onPressed: () => unawaited(_copyLink(context, ref)),
        ),
      ],
    );
  }
}
