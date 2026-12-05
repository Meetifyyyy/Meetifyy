import 'activity_time.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import 'share_picker.dart';
import 'story/instagram_story_panel.dart';
import 'story/story_model.dart';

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
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Share profile',
    builder: (context) => _ShareProfileSheetBody(profile: profile),
  );
}

/// Opens the post share bottom sheet (`ShareSheet.jsx`).
Future<void> showSharePostSheet({
  required BuildContext context,
  required Post post,
}) {
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Share post',
    builder: (context) => _SharePostSheetBody(post: post),
  );
}

/// Opens the community share bottom sheet (`ShareCommunityModal.jsx`).
Future<void> showShareCommunitySheet({
  required BuildContext context,
  required CommunitySummary community,
}) {
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Share community',
    builder: (context) => _ShareCommunitySheetBody(community: community),
  );
}

/// Opens the in-app-only confession share bottom sheet (`ConfessionsPage.jsx`
/// through `ShareSheet.jsx`). Confessions stay inside the campus: no external
/// URL row or social targets.
Future<void> showShareConfessionSheet({
  required BuildContext context,
  required Confession confession,
}) {
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Share confession',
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
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Share activity',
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
    final url = buildPostShareUrl(post.id, siteUrl: _resolveSiteUrl(ref));
    final snippet = post.content.trim().isNotEmpty
        ? post.content.trim()
        : (post.poll != null
            ? 'Poll · ${post.poll!.options.length} options'
            : (post.media.isNotEmpty
                ? 'Shared ${post.media.length} media item(s)'
                : 'Post on Meetifyy'));
    return ShareSheetBody(
      url: url,
      title: '${post.author.shownName} on Meetifyy',
      text: snippet,
      inviteData: _buildPostChatInvite(post),
      story: PostStory.of(post, url: url),
    );
  }
}

class _ShareProfileSheetBody extends ConsumerWidget {
  const _ShareProfileSheetBody({required this.profile});

  final UserProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = buildProfileShareUrl(profile.username, siteUrl: _resolveSiteUrl(ref));
    final shareTitle = '${profile.shownName} (@${profile.username}) on Meetifyy';
    return ShareSheetBody(
      url: url,
      title: shareTitle,
      text: shareTitle,
      inviteData: _buildProfileChatInvite(profile),
      story: IdentityStory.profile(profile, url: url),
    );
  }
}

class _ShareCommunitySheetBody extends ConsumerWidget {
  const _ShareCommunitySheetBody({required this.community});

  final CommunitySummary community;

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
    final url = buildCommunityShareUrl(community.id, siteUrl: _resolveSiteUrl(ref));
    return ShareSheetBody(
      url: url,
      title: '${community.name} on Meetifyy',
      text: _externalTeaser(community.description?.trim() ?? ''),
      inviteData: _buildCommunityChatInvite(community),
      story: IdentityStory.community(community, url: url),
    );
  }
}

class _ShareConfessionSheetBody extends StatelessWidget {
  const _ShareConfessionSheetBody({required this.confession});

  final Confession confession;

  @override
  Widget build(BuildContext context) {
    return ShareSheetBody(
      inviteData: <String, Object?>{
        'type': 'confessionShare',
        'confessionId': confession.id,
        'confession': <String, Object?>{
          'id': confession.id,
          'handle': confession.handle,
          'content': confession.content,
        },
      },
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
    final url = buildActivityShareUrl(activityId, siteUrl: _resolveSiteUrl(ref));
    final when = activityTimeOnly((timeLabel ?? '').trim());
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
    return ShareSheetBody(
      url: url,
      title: title,
      text: teaser,
      inviteData: inviteData,
      story: ActivityStory.of(
        url: url,
        id: activityId,
        title: title,
        coverImage: coverImage,
        startDateIso: startDateIso,
        timeLabel: timeLabel,
        location: location,
      ),
    );
  }
}

/// What every share sheet is: the chat picker (search, people, Send) with, in
/// place of the Send button while nobody is picked, the row of destinations
/// outside the app (`ShareSheet.jsx`). With no [url] (a confession) the row is
/// replaced by a line saying who can open it.
class ShareSheetBody extends StatefulWidget {
  const ShareSheetBody({
    super.key,
    this.url,
    this.title = '',
    this.text = '',
    this.inviteData,
    this.story,
  });

  final String? url;
  final String title;
  final String text;
  final Map<String, Object?>? inviteData;

  /// The Instagram Story card for this content (P12): on Android a "Story"
  /// tile leads the destinations and opens the story step in place.
  final StoryModel? story;

  static const String _confessionNote = 'Only students on your campus can open a confession.';

  @override
  State<ShareSheetBody> createState() => _ShareSheetBodyState();
}

class _ShareSheetBodyState extends State<ShareSheetBody> {
  bool _storyView = false;

  @override
  Widget build(BuildContext context) {
    final story = widget.story;
    if (_storyView && story != null) {
      return SharePickerFrame(
        title: 'Instagram Story',
        onClose: () => DragSheet.maybeOf(context)?.close(),
        child: InstagramStoryPanel(
          model: story,
          onBack: () => setState(() => _storyView = false),
          onDone: () => DragSheet.maybeOf(context)?.close(),
        ),
      );
    }
    final url = widget.url;
    final title = widget.title;
    final text = widget.text;
    final inviteData = widget.inviteData;
    final link = url;
    final showStory = story != null && defaultTargetPlatform == TargetPlatform.android;
    final destinations = link == null
        ? null
        : ShareDestinationsRow(
            destinations: () {
              final others = buildShareDestinations(context, link: link, title: title, text: text);
              // App: Instagram Story is second, after Copy link, and opens in
              // place.
              return [
                ...others.take(1),
                if (showStory)
                  ShareDestination(
                    id: 'instagram-story',
                    label: 'Story',
                    icon: MeetifyyIcons.instagram,
                    onTap: () async {
                      setState(() => _storyView = true);
                      return null;
                    },
                  ),
                ...others.skip(1),
              ];
            }(),
          );
    final buildChats = ShareChatsSectionScope.maybeOf(context);
    final shareMsgText = link == null
        ? ''
        : (text.isNotEmpty ? '$title\n$text\n$link' : '$title\n$link');
    return SharePickerFrame(
      onClose: () => DragSheet.maybeOf(context)?.close(),
      child: buildChats == null
          ? Align(
              alignment: Alignment.bottomCenter,
              child: SharePickerFooter(
                child: destinations ?? const SharePickerNote(ShareSheetBody._confessionNote),
              ),
            )
          : buildChats(
              customText: inviteData != null ? '' : shareMsgText,
              customInviteData: inviteData,
              idleFooter: destinations,
              emptySelectionNote: link == null ? ShareSheetBody._confessionNote : null,
              onSent: () => DragSheet.maybeOf(context)?.close(),
            ),
    );
  }
}

/// The destinations outside the app (`ShareTargets.jsx`): Copy link, WhatsApp,
/// X, LinkedIn, Reddit. Opening one closes the sheet; a failed open copies the
/// link instead.
List<ShareDestination> buildShareDestinations(
  BuildContext context, {
  required String link,
  required String title,
  required String text,
}) {
  Future<ShareFeedback?> copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: link));
      return const ShareFeedback(label: 'Copied!', ok: true);
    } on Object {
      return const ShareFeedback(label: 'Failed', ok: false);
    }
  }

  Future<ShareFeedback?> open(Uri target) async {
    var launched = false;
    try {
      launched = await launchUrl(target, mode: LaunchMode.externalApplication);
    } on Object {
      launched = false;
    }
    if (!launched) return copy();
    if (context.mounted) DragSheet.maybeOf(context)?.close();
    return null;
  }

  return <ShareDestination>[
    ShareDestination(id: 'copy', label: 'Copy link', icon: MeetifyyIcons.link, onTap: copy),
    ShareDestination(
      id: 'whatsapp',
      label: 'WhatsApp',
      icon: MeetifyyIcons.whatsapp,
      onTap: () => open(buildWhatsAppShareUri(url: link, text: text)),
    ),
    ShareDestination(
      id: 'x',
      label: 'X',
      icon: MeetifyyIcons.xPlatform,
      onTap: () => open(buildXShareUri(url: link, text: text)),
    ),
    ShareDestination(
      id: 'linkedin',
      label: 'LinkedIn',
      icon: MeetifyyIcons.linkedin,
      onTap: () => open(buildLinkedInShareUri(url: link)),
    ),
    ShareDestination(
      id: 'reddit',
      label: 'Reddit',
      icon: MeetifyyIcons.reddit,
      onTap: () => open(buildRedditShareUri(url: link, title: title)),
    ),
  ];
}

/// Optional chat forward section builder provided via [ShareChatsSectionScope]
/// so `shared/` does not depend on `features/`. It returns the picker's
/// contents (search, people, footer); [idleFooter] is what the footer shows
/// while nobody is picked.
typedef ShareChatsSectionBuilder = Widget Function({
  String? customText,
  Map<String, Object?>? customInviteData,
  Widget? idleFooter,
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
