import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/feedback/toasts.dart';
import '../../core/media/media_image.dart';
import '../../core/media/media_providers.dart';
import '../widgets/activity_cover.dart';
import '../widgets/calendar_badge.dart';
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

/// Canonical public share URL for a community.
String buildCommunityShareUrl(String communityId, {Uri? siteUrl}) =>
    '${_siteOrigin(siteUrl)}/communities/${Uri.encodeComponent(communityId)}';

/// Canonical public share URL for a Crew activity.
String buildActivityShareUrl(String activityId, {Uri? siteUrl}) =>
    '${_siteOrigin(siteUrl)}/crew/${Uri.encodeComponent(cleanActivityId(activityId))}';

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

Map<String, Object?> _buildPostChatInvite(Post post) {
  final primary = post.media.isNotEmpty ? post.media.first.url : null;
  final poll = post.poll;
  return <String, Object?>{
    'type': 'postShare',
    'post': <String, Object?>{
      'id': post.id,
      'authorId': post.authorId,
      'author': post.author.toJson(),
      'authorName': post.author.shownName,
      'authorUsername':
          post.author.username.isNotEmpty ? post.author.username : null,
      'authorAvatar': post.author.avatar,
      if (post.communityId != null) 'communityId': post.communityId,
      if (post.community != null) 'community': post.community!.toJson(),
      if (post.community != null && post.community!.name.isNotEmpty)
        'communityName': post.community!.name,
      'text': post.text,
      if (post.mentions.isNotEmpty)
        'mentions': [for (final m in post.mentions) m.toJson()],
      'time': post.time,
      'createdAt': post.createdAt,
      'media': [for (final m in post.media) m.toJson()],
      'image': primary,
      'mediaUrl': primary,
      if (post.linkPreview != null) 'linkPreview': post.linkPreview!.toJson(),
      'poll': poll != null
          ? <String, Object?>{
              ...poll.toJson(),
              'question': poll.question.isNotEmpty ? poll.question : 'Poll',
            }
          : null,
      'pollQuestion': poll?.question,
      'pollOptions': poll != null
          ? [for (final o in poll.options) o.toJson()]
          : const <Object?>[],
    },
  };
}

Map<String, Object?> _buildProfileChatInvite(UserProfile profile) =>
    <String, Object?>{
      'type': 'profileShare',
      'profile': <String, Object?>{
        'id': profile.id,
        'username': profile.username,
        'displayName': profile.displayName,
        'avatar': profile.avatar,
        'bio': profile.bio,
        'followers': profile.stats?.followers ?? 0,
        'following': profile.stats?.following ?? 0,
      },
    };

Map<String, Object?> _buildCommunityChatInvite(CommunitySummary community) =>
    <String, Object?>{
      'type': 'communityShare',
      'community': <String, Object?>{
        'id': community.id,
        'name': community.name,
        if (community.avatar != null) 'avatar': community.avatar,
        if (community.color != null) 'color': community.color,
        if (community.description != null) 'description': community.description,
        'membersCount': community.memberCount,
        'isPrivate': community.isPrivate,
      },
    };

Uri? _resolveSiteUrl(WidgetRef ref) {
  try {
    return ref.read(appConfigProvider).siteUrl;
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

/// Opens the community share bottom sheet (`ShareCommunityModal.jsx`).
Future<void> showShareCommunitySheet({
  required BuildContext context,
  required CommunitySummary community,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Share community',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      bottomPadding: 22,
    ),
    builder: (context) => _ShareCommunitySheetBody(community: community),
  );
}

/// Opens the in-app-only confession share bottom sheet (`ConfessionShareModal.jsx`).
/// Confessions stay inside the campus: no external URL row or social targets.
Future<void> showShareConfessionSheet({
  required BuildContext context,
  required Confession confession,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Share confession',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      bottomPadding: 22,
    ),
    builder: (context) => _ShareConfessionSheetBody(confession: confession),
  );
}

/// Opens the Crew activity share bottom sheet (`ShareActivityModal.jsx`).
Future<void> showShareActivitySheet({
  required BuildContext context,
  required String activityId,
  required String title,
  String? coverImage,
  String? coverColor,
  String? startDateIso,
  String? timeLabel,
  String? location,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Share activity',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      bottomPadding: 22,
    ),
    builder: (context) => _ShareActivitySheetBody(
      activityId: cleanActivityId(activityId),
      title: title,
      coverImage: coverImage,
      coverColor: coverColor,
      startDateIso: startDateIso,
      timeLabel: timeLabel,
      location: location,
    ),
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
          inviteData: _buildPostChatInvite(post),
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
          inviteData: _buildProfileChatInvite(profile),
        ),
      ],
    );
  }
}

class _ShareCommunitySheetBody extends ConsumerWidget {
  const _ShareCommunitySheetBody({required this.community});

  final CommunitySummary community;

  BoxDecoration _avatarFallbackDecoration(MeetifyyColors colors) {
    final css = community.color?.trim() ?? '';
    if (css.isNotEmpty) {
      final matches = RegExp(r'#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b')
          .allMatches(css)
          .toList();
      if (matches.isNotEmpty) {
        final stops = <Color>[
          for (final m in matches)
            Color(
              int.parse(
                'FF${m.group(1)!.length == 3 ? m.group(1)!.split('').map((c) => '$c$c').join() : m.group(1)!}',
                radix: 16,
              ),
            ),
        ];
        if (stops.length >= 2) {
          return BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: stops,
            ),
          );
        }
        return BoxDecoration(color: stops.first);
      }
    }
    return BoxDecoration(color: colors.primary);
  }

  String _externalTeaser(String rawDesc) {
    final cleaned = rawDesc
        .replaceAll(RegExp(r'https?:\/\/\S+', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) {
      return 'Join ${community.name} on Meetifyy.';
    }
    return _clampShareText(cleaned, 140);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = buildCommunityShareUrl(
      community.id,
      siteUrl: _resolveSiteUrl(ref),
    );
    final membersLabel = community.memberCount == 1
        ? '1 member'
        : '${community.memberCount} members';
    final desc = community.description?.trim() ?? '';
    final teaser = _externalTeaser(desc);
    final shareTitle = '${community.name} on Meetifyy';
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.communitySources(community.avatar);
    final initial = community.name.trim().isEmpty
        ? '?'
        : community.name.trim().characters.first.toUpperCase();

    final avatarFallback = DecoratedBox(
      decoration: _avatarFallbackDecoration(colors),
      child: Center(
        child: Text(
          initial,
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Share Community',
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
                ClipRRect(
                  borderRadius:
                      BorderRadius.circular(Radii.communityAvatar(44)),
                  child: SizedBox.square(
                    dimension: 44,
                    child: sources.isEmpty
                        ? avatarFallback
                        : Image(
                            image: MediaImage(
                              ref: community.avatar!,
                              variant: 'community',
                              sources: sources,
                              loader: loader,
                            ),
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => avatarFallback,
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        community.name,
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
                        membersLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 12.6,
                          color: colors.textMuted,
                        ),
                      ),
                      if (desc.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          desc,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 12.6,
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
          text: teaser,
          inviteData: _buildCommunityChatInvite(community),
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
    this.inviteData,
  });

  final String url;
  final String title;
  final String text;
  final Map<String, Object?>? inviteData;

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

    final buildChats = ShareChatsSectionScope.maybeOf(context);
    final targetsRow = Row(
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
    if (buildChats == null) return targetsRow;
    final shareMsgText = text.isNotEmpty ? '$title\n$text\n$url' : '$title\n$url';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildChats(
          customText: inviteData != null ? '' : shareMsgText,
          customInviteData: inviteData,
          onSent: () => DragSheet.maybeOf(context)?.close(),
        ),
        const SizedBox(height: 16),
        targetsRow,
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

class _ShareConfessionSheetBody extends StatelessWidget {
  const _ShareConfessionSheetBody({required this.confession});

  final Confession confession;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final buildChats = ShareChatsSectionScope.maybeOf(context);
    final inviteData = <String, Object?>{
      'type': 'confessionShare',
      'confessionId': confession.id,
      'confession': <String, Object?>{
        'id': confession.id,
        'handle': confession.handle,
        'content': confession.content,
      },
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Share Confession',
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 12),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '@${confession.handle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 13.2,
                    weight: FontWeight.w600,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  confession.content.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 13.2,
                    height: 1.4,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (buildChats != null)
          buildChats(
            customText: '',
            customInviteData: inviteData,
            emptySelectionNote: 'Only students on your campus can open a confession.',
            onSent: () => DragSheet.maybeOf(context)?.close(),
          )
        else
          Text(
            'Only students on your campus can open a confession.',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 12.6,
              color: colors.textMuted,
            ),
          ),
      ],
    );
  }
}

class _ShareActivitySheetBody extends ConsumerWidget {
  const _ShareActivitySheetBody({
    required this.activityId,
    required this.title,
    this.coverImage,
    this.coverColor,
    this.startDateIso,
    this.timeLabel,
    this.location,
  });

  final String activityId;
  final String title;
  final String? coverImage;
  final String? coverColor;
  final String? startDateIso;
  final String? timeLabel;
  final String? location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = buildActivityShareUrl(activityId, siteUrl: _resolveSiteUrl(ref));
    final when = (timeLabel ?? '').trim();
    final loc = (location ?? '').trim();
    final teaser = when.isNotEmpty
        ? '$title — $when. Join on Meetifyy.'
        : 'Join $title on Meetifyy.';
    final inviteData = <String, Object?>{
      'type': 'activityShare',
      'activity': <String, Object?>{
        'id': activityId,
        'title': title,
        if (coverImage != null && coverImage!.isNotEmpty) ...{
          'image': coverImage,
          'coverImage': coverImage,
        },
        if (coverColor != null && coverColor!.isNotEmpty)
          'coverColor': coverColor,
        if (startDateIso != null && startDateIso!.isNotEmpty) ...{
          'startDate': startDateIso,
          'date': startDateIso,
        },
        if (when.isNotEmpty) 'time': when,
        if (loc.isNotEmpty) 'location': loc,
      },
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Share Activity',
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
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ActivityCoverImage(
                      seed: title.isNotEmpty ? title : activityId,
                      size: 56,
                      borderRadius: 12,
                      coverImage: coverImage,
                      coverColor: coverColor,
                    ),
                    if (startDateIso != null && startDateIso!.isNotEmpty)
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: CalendarBadge(
                          date: startDateIso,
                          size: CalendarBadgeSize.micro,
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 14.5,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                      if (when.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          when,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 12.2,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                      if (loc.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          loc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 12.2,
                            color: colors.textLight,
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
        const SizedBox(height: 12),
        _ShareUrlRow(url: url),
        const SizedBox(height: 14),
        _ShareTargetsRow(
          url: url,
          title: title,
          text: teaser,
          inviteData: inviteData,
        ),
      ],
    );
  }
}

/// Optional chat forward section builder provided via [ShareChatsSectionScope]
/// so `shared/` does not depend on `features/`.
typedef ShareChatsSectionBuilder = Widget Function({
  String? customText,
  Map<String, Object?>? customInviteData,
  String? emptySelectionNote,
  VoidCallback? onSent,
});

/// Supplies the P6 4-column conversation picker inside share sheets without
/// nesting an extra `ProviderScope` or importing `features/` into `shared/`.
class ShareChatsSectionScope extends InheritedWidget {
  const ShareChatsSectionScope({
    super.key,
    required this.builder,
    required super.child,
  });

  final ShareChatsSectionBuilder builder;

  static ShareChatsSectionBuilder? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ShareChatsSectionScope>()
      ?.builder;

  @override
  bool updateShouldNotify(ShareChatsSectionScope oldWidget) =>
      builder != oldWidget.builder;
}
