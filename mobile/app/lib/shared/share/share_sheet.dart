import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/feedback/toasts.dart';
import '../widgets/user_avatar.dart';

const String _defaultSiteOrigin = 'https://meetifyy.app';
const int _xTextLimit = 280 - 23 - 1;
const int _redditTitleLimit = 300;

String _siteOrigin(Uri? siteUrl) {
  final raw = siteUrl?.toString().trim() ?? '';
  if (raw.isEmpty) return _defaultSiteOrigin;
  return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
}

/// Canonical public share URL for a post (`shared/components/share/ShareSheet.jsx`).
String buildPostShareUrl(String postId, {Uri? siteUrl}) =>
    '${_siteOrigin(siteUrl)}/post/${Uri.encodeComponent(postId)}';

/// Canonical public share URL for a user profile.
String buildProfileShareUrl(String username, {Uri? siteUrl}) =>
    '${_siteOrigin(siteUrl)}/profile/${Uri.encodeComponent(username)}';

String _clampShareText(String value, int limit) {
  final text = value.trim();
  if (text.length <= limit) return text;
  final cut = text.substring(0, limit - 1);
  final lastSpace = cut.lastIndexOf(' ');
  final body = lastSpace > (limit * 0.6).floor() ? cut.substring(0, lastSpace) : cut;
  final cleaned = body.replaceAll(RegExp(r'[\s.,;:!-]+$'), '');
  return '$cleaned…';
}

/// External share target URLs matching `shared/lib/share/shareTargets.js`.
Uri buildWhatsAppShareUri({required String url, String text = ''}) {
  final body = text.trim();
  final combined = body.isEmpty ? url : '$body $url';
  return Uri.parse(
    'https://api.whatsapp.com/send?text=${Uri.encodeQueryComponent(combined)}',
  );
}

Uri buildXShareUri({required String url, String text = ''}) {
  final clamped = _clampShareText(text, _xTextLimit);
  return Uri.parse(
    'https://x.com/intent/post?text=${Uri.encodeQueryComponent(clamped)}&url=${Uri.encodeQueryComponent(url)}',
  );
}

Uri buildLinkedInShareUri({required String url}) => Uri.parse(
      'https://www.linkedin.com/sharing/share-offsite/?url=${Uri.encodeQueryComponent(url)}',
    );

Uri buildRedditShareUri({required String url, String title = ''}) {
  final clamped = _clampShareText(title, _redditTitleLimit);
  return Uri.parse(
    'https://www.reddit.com/submit?url=${Uri.encodeQueryComponent(url)}&title=${Uri.encodeQueryComponent(clamped)}',
  );
}

Uri? _resolveSiteUrl(WidgetRef ref) {
  try {
    return ref.watch(appConfigProvider).siteUrl;
  } on StateError {
    return null;
  }
}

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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = buildPostShareUrl(post.id, siteUrl: _resolveSiteUrl(ref));
    final snippet = post.content.trim().isNotEmpty
        ? post.content.trim()
        : (post.poll != null
            ? 'Poll · ${post.poll!.options.length} options'
            : (post.media.isNotEmpty
                ? 'Shared ${post.media.length} media item(s)'
                : 'Post on Meetifyy'));
    final shareTitle = '${post.author.shownName} on Meetifyy';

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
        _ShareUrlRow(url: url),
        const SizedBox(height: 16),
        _ShareTargetsRow(
          url: url,
          title: shareTitle,
          text: snippet,
        ),
      ],
    );
  }
}

class _ShareProfileSheetBody extends ConsumerWidget {
  const _ShareProfileSheetBody({required this.profile});

  final UserProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = buildProfileShareUrl(profile.username, siteUrl: _resolveSiteUrl(ref));
    final bio = profile.bio?.trim();
    final shareTitle = '${profile.shownName} (@${profile.username}) on Meetifyy';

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
        _ShareUrlRow(url: url),
        const SizedBox(height: 16),
        _ShareTargetsRow(
          url: url,
          title: shareTitle,
          text: shareTitle,
        ),
      ],
    );
  }
}

class _ShareUrlRow extends StatelessWidget {
  const _ShareUrlRow({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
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
    );
  }
}

class _ShareTargetsRow extends ConsumerWidget {
  const _ShareTargetsRow({
    required this.url,
    required this.title,
    required this.text,
  });

  final String url;
  final String title;
  final String text;

  Future<void> _copyLink(
    BuildContext context,
    WidgetRef ref, {
    String message = 'Link copied',
  }) async {
    await Clipboard.setData(ClipboardData(text: url));
    ref.read(toastsProvider).notice(message);
    if (context.mounted) {
      DragSheet.maybeOf(context)?.close();
    }
  }

  Future<void> _launchExternal(
    BuildContext context,
    WidgetRef ref,
    Uri targetUri,
  ) async {
    var launched = false;
    try {
      launched = await launchUrl(
        targetUri,
        mode: LaunchMode.externalApplication,
      );
    } on Object {
      launched = false;
    }
    if (!launched) {
      if (context.mounted) {
        await _copyLink(context, ref, message: 'Link copied instead');
      }
      return;
    }
    if (context.mounted) {
      DragSheet.maybeOf(context)?.close();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targets = <({String label, IconPathData icon, VoidCallback onTap})>[
      (
        label: 'Copy link',
        icon: MeetifyyIcons.copy,
        onTap: () => unawaited(_copyLink(context, ref)),
      ),
      (
        label: 'WhatsApp',
        icon: MeetifyyIcons.whatsapp,
        onTap: () => unawaited(
          _launchExternal(
            context,
            ref,
            buildWhatsAppShareUri(url: url, text: text),
          ),
        ),
      ),
      (
        label: 'X',
        icon: MeetifyyIcons.xPlatform,
        onTap: () => unawaited(
          _launchExternal(
            context,
            ref,
            buildXShareUri(url: url, text: text),
          ),
        ),
      ),
      (
        label: 'LinkedIn',
        icon: MeetifyyIcons.linkedin,
        onTap: () => unawaited(
          _launchExternal(
            context,
            ref,
            buildLinkedInShareUri(url: url),
          ),
        ),
      ),
      (
        label: 'Reddit',
        icon: MeetifyyIcons.reddit,
        onTap: () => unawaited(
          _launchExternal(
            context,
            ref,
            buildRedditShareUri(url: url, title: title),
          ),
        ),
      ),
    ];

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final target in targets)
          Expanded(
            child: _ShareTargetTile(
              label: target.label,
              icon: target.icon,
              onTap: target.onTap,
            ),
          ),
      ],
    );
  }
}

class _ShareTargetTile extends StatelessWidget {
  const _ShareTargetTile({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconPathData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: colors.bgSoft,
                shape: BoxShape.circle,
                border: Border.all(color: colors.borderLight),
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(icon, size: 20, color: colors.textMain),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 11.5,
                weight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
