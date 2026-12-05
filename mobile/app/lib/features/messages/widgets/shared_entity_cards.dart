import '../../../shared/share/activity_time.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/offline_guard.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/richtext/rich_text_view.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../posts/posts.dart';
import '../sheets/group_preview_sheet.dart';
import 'chat_media_widgets.dart';

const List<String> _defaultActivityCovers = [
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-1.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-2.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-3.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-4.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-5.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-6.webp',
];

String getDefaultActivityCover(String seed) {
  var hash = 0;
  for (var i = 0; i < seed.length; i++) {
    hash = ((hash << 5) - hash + seed.codeUnitAt(i)).toSigned(32);
  }
  return _defaultActivityCovers[hash.abs() % _defaultActivityCovers.length];
}

Color _cardBg(MeetifyyColors colors) =>
    colors.isDark ? const Color(0xFF24252A) : const Color(0xFFF2F2F5);

Color _cardBorder(MeetifyyColors colors) => colors.isDark
    ? const Color.fromRGBO(255, 255, 255, 0.08)
    : const Color.fromRGBO(0, 0, 0, 0.07);

final RegExp _vidExtRe = RegExp(
  r'\.(mp4|webm|ogv|mov|m4v)(?:[?#]|$)',
  caseSensitive: false,
);

class _PostMediaEntry {
  const _PostMediaEntry({
    required this.url,
    required this.isVideo,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.aspectRatio,
    this.placeholder,
  });

  factory _PostMediaEntry.fromPostMediaItem(PostMediaItem item) =>
      _PostMediaEntry(
        url: item.url,
        isVideo: item.isVideo,
        thumbnailUrl: item.thumbnailUrl,
        width: item.width,
        height: item.height,
        aspectRatio: item.aspectRatio,
        placeholder: item.blurDataUrl,
      );

  final String url;
  final bool isVideo;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final double? aspectRatio;
  final String? placeholder;

  PostMediaItem toPostMediaItem({double? resolvedAspect}) => PostMediaItem(
        rawSrc: url,
        type: isVideo ? 'video' : 'image',
        width: width,
        height: height,
        aspectRatio: aspectRatio ?? resolvedAspect,
        poster: thumbnailUrl,
        placeholder: placeholder,
      );
}

List<_PostMediaEntry> _extractPostMedia(Map<String, Object?> post) {
  final out = <_PostMediaEntry>[];

  void addFromItem(Object? item, {bool forceImage = false}) {
    if (item is String && item.trim().isNotEmpty) {
      final url = item.trim();
      out.add(
        _PostMediaEntry(
          url: url,
          isVideo: !forceImage && _vidExtRe.hasMatch(url),
        ),
      );
      return;
    }
    final m = JsonReader.mapOrNull(item);
    if (m == null) return;
    final rawNested = JsonReader.mapOrNull(m['raw']);
    final url = (m['url'] ??
            m['mediaUrl'] ??
            m['storageKey'] ??
            m['objectKey'] ??
            m['path'] ??
            m['mediaKey'] ??
            '')
        .toString()
        .trim();
    if (url.isEmpty) return;
    final type =
        (m['type'] ?? m['mimeType'] ?? m['mediaType'] ?? '').toString().toLowerCase();
    final isVideo = !forceImage &&
        (type == 'video' ||
            type.startsWith('video/') ||
            m['isVideo'] == true ||
            _vidExtRe.hasMatch(url));
    final width =
        ((m['width'] ?? rawNested?['width'] ?? m['originalWidth']) as num?)
            ?.toInt();
    final height =
        ((m['height'] ?? rawNested?['height'] ?? m['originalHeight']) as num?)
            ?.toInt();
    final explicitAspect =
        ((m['aspectRatio'] ?? rawNested?['aspectRatio']) as num?)?.toDouble();
    final aspect = (explicitAspect != null &&
            explicitAspect.isFinite &&
            explicitAspect > 0)
        ? explicitAspect
        : (width != null && height != null && width > 0 && height > 0
            ? width / height
            : null);
    final thumb =
        (m['thumbnailUrl'] ?? m['poster'] ?? m['thumbnail'])?.toString().trim();
    final placeholder =
        (m['placeholder'] ?? m['blurDataUrl'])?.toString().trim();
    out.add(
      _PostMediaEntry(
        url: url,
        isVideo: isVideo,
        thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
        width: (width != null && width > 0) ? width : null,
        height: (height != null && height > 0) ? height : null,
        aspectRatio: aspect,
        placeholder:
            (placeholder != null && placeholder.isNotEmpty) ? placeholder : null,
      ),
    );
  }

  final rawMedia = post['media'];
  if (rawMedia is List) {
    for (final item in rawMedia) {
      addFromItem(item);
    }
  } else if (rawMedia is Map) {
    addFromItem(rawMedia);
  }

  if (out.isEmpty && post['images'] is List) {
    for (final img in post['images']! as List<Object?>) {
      addFromItem(img, forceImage: true);
    }
  }

  if (out.isEmpty) {
    final fallbackUrl = (post['mediaUrl'] ??
            post['mediaKey'] ??
            post['image'] ??
            post['video'] ??
            '')
        .toString()
        .trim();
    if (fallbackUrl.isNotEmpty) {
      final isVideo = post['video'] != null ||
          post['mediaType']?.toString().toLowerCase().startsWith('video') ==
              true ||
          _vidExtRe.hasMatch(fallbackUrl);
      final width = (post['width'] as num?)?.toInt();
      final height = (post['height'] as num?)?.toInt();
      final explicitAspect = (post['aspectRatio'] as num?)?.toDouble();
      final thumb =
          (post['thumbnailUrl'] ?? post['poster'])?.toString().trim();
      out.add(
        _PostMediaEntry(
          url: fallbackUrl,
          isVideo: isVideo,
          thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
          width: (width != null && width > 0) ? width : null,
          height: (height != null && height > 0) ? height : null,
          aspectRatio:
              (explicitAspect != null && explicitAspect > 0) ? explicitAspect : null,
        ),
      );
    }
  }
  return out;
}

int _extractOptionVotes(Object? opt) {
  final m = JsonReader.mapOrNull(opt);
  if (m == null) return 0;
  final countMap = JsonReader.mapOrNull(m['_count']);
  final c =
      m['votes'] ?? m['voteCount'] ?? m['votesCount'] ?? m['count'] ?? countMap?['votes'];
  if (c is num) return c > 0 ? c.toInt() : 0;
  final voters = m['votes'] ?? m['voters'];
  if (voters is List) return voters.length;
  return 0;
}

String _extractOptionText(Object? opt) {
  if (opt is String) return opt.trim();
  if (opt is num) return '$opt';
  final m = JsonReader.mapOrNull(opt);
  if (m == null) return '';
  for (final key in const ['text', 'label', 'title', 'question']) {
    final v = m[key];
    if (v is String && v.trim().isNotEmpty) return v.trim();
  }
  for (final key in const ['text', 'label', 'title']) {
    final v = m[key];
    if (v is Map) {
      final nested = _extractOptionText(v);
      if (nested.isNotEmpty) return nested;
    }
  }
  return '';
}

PostPoll? _extractPostPoll(Map<String, Object?> post) {
  final pollMap = JsonReader.mapOrNull(post['poll']);
  final rawOptions = pollMap?['options'] is List
      ? (pollMap!['options']! as List<Object?>)
      : (post['pollOptions'] is List
          ? (post['pollOptions']! as List<Object?>)
          : null);
  if (rawOptions == null || rawOptions.isEmpty) return null;

  final parallelVotes =
      pollMap?['votes'] is List ? (pollMap!['votes']! as List<Object?>) : null;
  final options = <PollOption>[];
  for (var i = 0; i < rawOptions.length; i++) {
    final rawOpt = rawOptions[i];
    final optMap = JsonReader.mapOrNull(rawOpt);
    final id = (optMap?['id'] != null && optMap!['id'].toString().trim().isNotEmpty)
        ? optMap['id'].toString().trim()
        : 'opt-$i';
    final text = _extractOptionText(rawOpt);
    if (text.isEmpty) continue;
    final votes = (parallelVotes != null &&
            i < parallelVotes.length &&
            parallelVotes[i] is num)
        ? (parallelVotes[i]! as num).toInt()
        : _extractOptionVotes(rawOpt);
    options.add(
      PollOption(
        id: id,
        text: text,
        votes: votes > 0 ? votes : 0,
      ),
    );
  }
  if (options.isEmpty) return null;

  final summed = options.fold<int>(0, (acc, o) => acc + o.votes);
  final declaredTotal = (pollMap?['totalVotes'] as num?)?.toInt();
  final totalVotes =
      (declaredTotal != null && declaredTotal >= summed) ? declaredTotal : summed;
  final question = _extractOptionText(pollMap?['question'] ?? post['pollQuestion']);
  final userVotedOptionId =
      pollMap?['userVotedOptionId']?.toString().trim();
  var votedOptionIndex = (pollMap?['votedOptionIndex'] as num?)?.toInt();
  if (votedOptionIndex == null &&
      pollMap?['hasVoted'] == true &&
      (userVotedOptionId == null || userVotedOptionId.isEmpty)) {
    votedOptionIndex = 0;
  }
  final myVotes = <int>[
    if (pollMap?['myVotes'] case final List<Object?> list)
      for (final item in list)
        if (item is num) item.toInt(),
  ];
  final selectedUsers = <String, List<int>>{};
  final rawSelected = JsonReader.mapOrNull(pollMap?['selectedUsers']);
  if (rawSelected != null) {
    for (final entry in rawSelected.entries) {
      if (entry.value case final List<Object?> list) {
        selectedUsers[entry.key] = [
          for (final item in list)
            if (item is num) item.toInt(),
        ];
      }
    }
  }
  return PostPoll(
    question: question,
    options: List.unmodifiable(options),
    totalVotes: totalVotes,
    userVotedOptionId:
        (userVotedOptionId != null && userVotedOptionId.isNotEmpty)
            ? userVotedOptionId
            : null,
    votedOptionIndex: votedOptionIndex,
    myVotes: List.unmodifiable(myVotes),
    selectedUsers: Map.unmodifiable(selectedUsers),
  );
}

PostLinkPreview? _extractPostLinkPreview(Map<String, Object?> post) {
  final map = JsonReader.mapOrNull(post['linkPreview']);
  if (map == null) return null;
  final url = (map['url'] ?? '').toString().trim();
  if (url.isEmpty) return null;
  return PostLinkPreview.fromJson(map);
}

List<PostMention> _extractPostMentions(Map<String, Object?> post) {
  final raw = post['mentions'];
  if (raw is! List) return const <PostMention>[];
  return List.unmodifiable([
    for (final item in raw)
      if (JsonReader.mapOrNull(item) != null) PostMention.fromJson(item),
  ]);
}

/// Renders `inviteData` / shared entity cards inside a chat message (`MessageBubble.jsx`
/// + `previews/Shared*.jsx`), optionally with a `.msgImageFooter` pill below when
/// rendered standalone outside a text bubble.
class SharedEntityCard extends ConsumerWidget {
  const SharedEntityCard({
    super.key,
    required this.message,
    required this.isMe,
    this.isOnline = true,
    this.standaloneTimeLabel,
    this.maxWidth,
  });

  final ChatMessage message;
  final bool isMe;
  final bool isOnline;
  final String? standaloneTimeLabel;
  final double? maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invite = message.inviteData;
    if (invite == null || invite.isEmpty) return const SizedBox.shrink();
    final rawType = invite['type']?.toString() ?? '';
    final type = switch (rawType) {
      'post' => 'postShare',
      'profile' => 'profileShare',
      'community' => 'communityShare',
      'activity' => 'activityShare',
      'confession' => 'confessionShare',
      _ => rawType,
    };

    void guardAndNavigate(String route) {
      if (ref.read(offlineGuardProvider).refuseOffline()) return;
      unawaited(context.openPage<void>(route, effect: PageEffect.slide));
    }

    if (type == 'confessionShare') {
      final cid = invite['confessionId']?.toString() ?? '';
      return _ConfessionShareCard(
        confessionId: cid,
        inlineData: invite,
        isMe: isMe,
        standaloneTimeLabel: standaloneTimeLabel,
        onTap: cid.isEmpty
            ? null
            : () => guardAndNavigate(Routes.confession(cid)),
      );
    }

    Widget card;
    switch (type) {
      case 'postShare':
        final post = JsonReader.mapOrNull(invite['post']) ?? invite;
        final postId = post['id']?.toString().trim() ?? '';
        card = _SharedPostCard(
          post: post,
          maxWidth: maxWidth,
          onTap: postId.isEmpty
              ? null
              : () => guardAndNavigate(Routes.post(postId)),
        );

      case 'profileShare':
        final prof = JsonReader.mapOrNull(invite['profile']) ?? invite;
        final username = prof['username']?.toString().trim() ?? '';
        card = _SharedProfileCard(
          profile: prof,
          onTap: username.isEmpty
              ? null
              : () => guardAndNavigate(Routes.userProfile(username)),
        );

      case 'communityShare':
        final comm = JsonReader.mapOrNull(invite['community']) ?? invite;
        final commId = comm['id']?.toString().trim() ?? '';
        card = _SharedCommunityCard(
          community: comm,
          onTap: commId.isEmpty
              ? null
              : () => guardAndNavigate(Routes.community(commId)),
        );

      case 'activityShare':
        final act = JsonReader.mapOrNull(invite['activity']) ?? invite;
        final actId = act['id']?.toString().trim() ?? '';
        card = _SharedActivityCard(
          activity: act,
          onTap: actId.isEmpty
              ? null
              : () => guardAndNavigate(Routes.activity(actId)),
        );

      default:
        final targetGroupId =
            (invite['groupId'] ?? invite['conversationId'])?.toString().trim() ??
                '';
        final groupName =
            invite['groupName']?.toString().trim().isNotEmpty == true
                ? invite['groupName'].toString().trim()
                : 'Group';
        final groupAvatar = invite['groupAvatar']?.toString().trim();
        final fromText = isMe
            ? 'you'
            : (message.senderName.trim().isNotEmpty
                ? message.senderName.trim()
                : 'someone');
        final isConfirmed =
            message.id.isNotEmpty && !message.isSending && !message.isFailed;

        card = _GroupInviteCard(
          groupId: targetGroupId,
          groupName: groupName,
          groupAvatar: groupAvatar,
          fromText: fromText,
          onTap: (targetGroupId.isEmpty || !isConfirmed)
              ? null
              : () => unawaited(
                    showGroupPreviewSheet(
                      context,
                      groupId: targetGroupId,
                      messageId: message.id,
                      snapshotName: groupName,
                      snapshotAvatar: groupAvatar,
                    ),
                  ),
        );
    }

    if (standaloneTimeLabel == null || standaloneTimeLabel!.isEmpty) {
      return card;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        card,
        StandaloneTimeFooter(timeText: standaloneTimeLabel!, isMe: isMe),
      ],
    );
  }
}

/// 1. `SharedPostPreview` — renders shared posts in chat with the exact visual
/// appearance of [PostCard] (`FloatingGlassCard` shell, `40.74 px` ringed avatar,
/// `15.05 px` author name + [CollegeRepresentativeBadge], `12.99 px`
/// `Community · timeAgo` / `@username · timeAgo` subtitle, [RichTextView] body,
/// `19.4 px` rounded media frame & horizontal peeking carousel, [LinkPreviewCard],
/// and [PollCard]).
class _SharedPostCard extends ConsumerWidget {
  const _SharedPostCard({required this.post, this.onTap, this.maxWidth});

  final Map<String, Object?> post;
  final VoidCallback? onTap;
  final double? maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final maxCardW =
        maxWidth ?? math.min(MediaQuery.sizeOf(context).width * 0.78, 326.0);
    final minCardW = math.min(220.0, maxCardW);
    final postId = post['id']?.toString().trim() ?? '';
    final livePost =
        postId.isNotEmpty ? ref.watch(postEntityProvider(postId)) : null;
    final userId =
        ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isUnavailable = post['isUnavailable'] == true ||
        post['isDeleted'] == true ||
        ref.watch(deletedPostIdsProvider).contains(postId) ||
        ref.read(apiProvider).client.gone.contains(postId) ||
        (livePost != null && livePost.isDeleting);

    final rawText = (livePost != null && livePost.text.trim().isNotEmpty
            ? livePost.text
            : (post['text'] ?? post['content'] ?? ''))
        .toString()
        .trim();
    final media = (livePost != null && livePost.media.isNotEmpty)
        ? [for (final item in livePost.media) _PostMediaEntry.fromPostMediaItem(item)]
        : _extractPostMedia(post);
    final poll = livePost?.poll ?? _extractPostPoll(post);
    final linkPreview =
        livePost?.linkPreview ?? _extractPostLinkPreview(post);

    if (isUnavailable ||
        (postId.isEmpty &&
            rawText.isEmpty &&
            media.isEmpty &&
            poll == null &&
            linkPreview == null)) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: math.min(210.0, maxCardW),
          maxWidth: maxCardW,
        ),
        child: DashedRoundedBorder(
          color: colors.borderDark,
          backgroundColor: _cardBg(colors),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MeetifyyIcon(
                MeetifyyIcons.fileX,
                size: 14,
                color: colors.textMuted,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'This post is no longer available',
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final authorObj = JsonReader.mapOrNull(post['author']);
    final rawHandle = (livePost != null &&
            livePost.author.username.isNotEmpty &&
            livePost.author.username != 'user'
        ? livePost.author.username
        : (post['authorUsername'] ??
            authorObj?['username'] ??
            post['username'] ??
            ''))
        .toString()
        .trim();
    final handle =
        rawHandle.startsWith('@') ? rawHandle.substring(1) : rawHandle;
    final authorName = (livePost != null &&
            livePost.author.shownName.isNotEmpty &&
            livePost.author.shownName != 'User'
        ? livePost.author.shownName
        : (post['authorDisplayName'] ??
            post['authorName'] ??
            authorObj?['displayName'] ??
            authorObj?['name'] ??
            (handle.isNotEmpty ? handle : 'Meetifyy')))
        .toString()
        .trim();
    final avatar = livePost?.author.avatar ??
        (post['authorAvatar'] ?? authorObj?['avatar'] ?? authorObj?['avatarUrl'])
            ?.toString()
            .trim();
    final isCampusRep =
        (livePost?.author.isCollegeRepresentative ?? false) ||
            post['isCampusRep'] == true ||
            authorObj?['isCampusRep'] == true;
    final collegeName = livePost?.author.collegeName ??
        (post['collegeName'] ?? authorObj?['collegeName'])?.toString().trim();

    final communityObj = JsonReader.mapOrNull(post['community']);
    final communityName = (livePost?.community?.name ??
            post['communityName'] ??
            communityObj?['name'] ??
            '')
        .toString()
        .trim();

    final createdAt =
        livePost?.createdAt ?? (post['createdAt'] ?? post['timestamp'])?.toString();
    final ago = formatTimeAgo(createdAt);
    final rawTime = (livePost?.time ?? post['time'] ?? '').toString().trim();
    final timeLabel = ago.isNotEmpty ? ago : rawTime;

    final mentions = (livePost != null && livePost.mentions.isNotEmpty)
        ? livePost.mentions
        : _extractPostMentions(post);
    final bodyText = rawText.isNotEmpty
        ? rawText
        : (poll != null &&
                poll.question.trim().isNotEmpty &&
                poll.question.trim() != 'Poll'
            ? poll.question.trim()
            : '');

    final avatarRingColor = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.10)
        : const Color.fromRGBO(41, 37, 36, 0.08);

    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: minCardW, maxWidth: maxCardW),
        child: FloatingGlassCard(
          showShadow: false,
          child: Padding(
            padding: const EdgeInsets.all(13.5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: avatarRingColor,
                          width: 1,
                        ),
                      ),
                      child: UserAvatar(
                        avatar: avatar,
                        size: 40.74,
                        name: authorName,
                      ),
                    ),
                    const SizedBox(width: 10.1),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  authorName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeetifyyFonts.interStyle(
                                    size: 15.05,
                                    weight: FontWeight.w600,
                                    letterSpacingEm: -0.01,
                                    height: 1.25,
                                    color: colors.textMain,
                                  ),
                                ),
                              ),
                              if (isCampusRep) ...[
                                const SizedBox(width: 4),
                                CollegeRepresentativeBadge(
                                  collegeName: collegeName,
                                ),
                              ],
                            ],
                          ),
                          if (communityName.isNotEmpty ||
                              handle.isNotEmpty ||
                              timeLabel.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            _SharedPostSubtitle(
                              communityName: communityName,
                              handle: handle,
                              timeLabel: timeLabel,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (bodyText.isNotEmpty) ...[
                  const SizedBox(height: 11.64),
                  RichTextView(
                    text: bodyText,
                    mentions: mentions,
                    truncate: true,
                    onTapBackground: onTap,
                  ),
                ],
                if (media.isNotEmpty) ...[
                  const SizedBox(height: 11.64),
                  _PostMediaCollage(
                    postId: postId,
                    media: media,
                  ),
                ],
                if (linkPreview != null) ...[
                  const SizedBox(height: 11.64),
                  LinkPreviewCard(preview: linkPreview),
                ],
                if (poll != null) ...[
                  const SizedBox(height: 11.64),
                  PollCard(
                    poll: poll,
                    viewerId: userId,
                    onVote: (optionId) {
                      if (livePost != null) {
                        unawaited(
                          ref.read(postActionsProvider).votePoll(
                                livePost,
                                optionId,
                              ),
                        );
                      } else {
                        onTap?.call();
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SharedPostSubtitle extends StatelessWidget {
  const _SharedPostSubtitle({
    required this.communityName,
    required this.handle,
    required this.timeLabel,
  });

  final String communityName;
  final String handle;
  final String timeLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final baseStyle = MeetifyyFonts.interStyle(
      size: 12.99,
      height: 1.25,
      color: colors.textLight,
    );

    if (communityName.isNotEmpty) {
      final highlightColor = colors.primaryInk;
      return Text.rich(
        TextSpan(
          style: baseStyle,
          children: [
            TextSpan(
              text: communityName,
              style: baseStyle.copyWith(
                fontWeight: FontWeight.w700,
                color: highlightColor,
              ),
            ),
            if (timeLabel.isNotEmpty) TextSpan(text: ' · $timeLabel'),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final joined = [
      if (handle.isNotEmpty) '@$handle',
      if (timeLabel.isNotEmpty) timeLabel,
    ].join(' · ');

    return Text(
      joined,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: baseStyle,
    );
  }
}

/// Renders post media attachments using the exact [MediaGrid] geometry from
/// [PostCard]:
/// - 1 item: aspect ratio clamped to `[0.6, 2.2]` (`19.4 px` corners, `1 px`
///   `borderLight` frame).
/// - 2+ items: horizontal peeking carousel (`carouselHeightRatio`, `6 px` gap,
///   `19.4 px` corners, `92%` max tile width so the next tile peeks on the right).
class _PostMediaCollage extends StatefulWidget {
  const _PostMediaCollage({
    required this.media,
    this.postId = '',
  });

  final List<_PostMediaEntry> media;
  final String postId;

  @override
  State<_PostMediaCollage> createState() => _PostMediaCollageState();
}

class _PostMediaCollageState extends State<_PostMediaCollage> {
  static const double _tileRadius = 19.4;
  static const double _carouselGap = 6.0;

  final Map<int, double> _resolvedAspects = <int, double>{};

  @override
  void didUpdateWidget(_PostMediaCollage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.media.length != widget.media.length ||
        !_sameMediaUrls(oldWidget.media, widget.media)) {
      _resolvedAspects.clear();
    }
  }

  static bool _sameMediaUrls(
    List<_PostMediaEntry> a,
    List<_PostMediaEntry> b,
  ) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].url != b[i].url || a[i].thumbnailUrl != b[i].thumbnailUrl) {
        return false;
      }
    }
    return true;
  }

  void _recordResolvedAspect(int index, double aspect) {
    if (!mounted || !aspect.isFinite || aspect <= 0) return;
    final prev = _resolvedAspects[index];
    if (prev != null && (prev - aspect).abs() <= 0.01) return;
    setState(() => _resolvedAspects[index] = aspect);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.media.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final items = [for (final m in widget.media) m.toPostMediaItem()];
    final mediaBorder = BoxDecoration(
      borderRadius: BorderRadius.circular(_tileRadius),
      border: Border.all(color: colors.borderLight),
    );

    if (widget.media.length == 1) {
      final firstEntry = widget.media.first;
      final declared = declaredMediaAspect(items.first);
      final effectiveAspect = declared ?? _resolvedAspects[0];
      final frame = frameForAspect(
        effectiveAspect,
        fallback: firstEntry.isVideo ? 16 / 9 : 1.25,
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          final width =
              constraints.maxWidth.isFinite ? constraints.maxWidth : 260.0;
          final maxH = math.min(width * 1.25, 320.0);
          final desiredW = math.min(width, maxH * frame.aspect);
          final desiredH = desiredW / frame.aspect;
          final tileFit = (effectiveAspect == null || frame.crop)
              ? BoxFit.cover
              : BoxFit.contain;
          return Align(
            alignment: Alignment.center,
            child: Container(
              width: desiredW,
              height: desiredH,
              foregroundDecoration: mediaBorder,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(_tileRadius),
                child: _PostMediaTile(
                  entry: firstEntry,
                  largePlay: true,
                  fit: tileFit,
                  onAspectResolved: declared == null
                      ? (a) => _recordResolvedAspect(0, a)
                      : null,
                ),
              ),
            ),
          );
        },
      );
    }

    final effectiveItems = [
      for (var i = 0; i < widget.media.length; i++)
        widget.media[i].toPostMediaItem(
          resolvedAspect:
              declaredMediaAspect(items[i]) == null ? _resolvedAspects[i] : null,
        ),
    ];
    final heightRatio = carouselHeightRatio(effectiveItems);
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth =
            constraints.maxWidth.isFinite ? constraints.maxWidth : 260.0;
        final rowHeight = math.min(
          availableWidth * heightRatio,
          math.min(availableWidth * 1.05, 260.0),
        );
        final maxTileWidth = availableWidth * carouselPeekMax;

        return ClipRRect(
          borderRadius: BorderRadius.circular(_tileRadius),
          child: SizedBox(
            height: rowHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: widget.media.length,
              separatorBuilder: (_, _) => const SizedBox(width: _carouselGap),
              itemBuilder: (context, index) {
                final entry = widget.media[index];
                final declared = declaredMediaAspect(items[index]);
                final frame = frameForAspect(
                  declaredMediaAspect(effectiveItems[index]),
                  fallback: entry.isVideo ? 16 / 9 : 1.0,
                );
                final tileWidth =
                    math.min(rowHeight * frame.aspect, maxTileWidth);
                return Container(
                  key: ValueKey('shared-post-carousel-${widget.postId}-$index'),
                  width: tileWidth,
                  height: rowHeight,
                  foregroundDecoration: mediaBorder,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_tileRadius),
                    child: _PostMediaTile(
                      entry: entry,
                      largePlay: true,
                      fit: BoxFit.cover,
                      onAspectResolved: declared == null
                          ? (a) => _recordResolvedAspect(index, a)
                          : null,
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _PostMediaTile extends StatelessWidget {
  const _PostMediaTile({
    required this.entry,
    this.largePlay = false,
    this.fit = BoxFit.cover,
    this.onAspectResolved,
  });

  final _PostMediaEntry entry;
  final bool largePlay;
  final BoxFit fit;
  final ValueChanged<double>? onAspectResolved;

  @override
  Widget build(BuildContext context) {
    final playSize = largePlay ? 44.0 : 28.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (entry.isVideo)
          ChatVideoPosterImage(
            mediaUrl: entry.url,
            thumbnailUrl: entry.thumbnailUrl,
            fit: fit,
            maxDecodeDimension: 720,
            onMetadataResolved: onAspectResolved == null
                ? null
                : (meta) {
                    if (meta.width > 0 && meta.height > 0) {
                      onAspectResolved!(meta.width / meta.height);
                    }
                  },
          )
        else
          SignedChatImage(
            primaryRef: entry.thumbnailUrl,
            fallbackRef: entry.url,
            variant: 'shared-post-media',
            fit: fit,
            maxDecodeDimension: 720,
            onDimensionsResolved: onAspectResolved == null
                ? null
                : (dims) {
                    if (dims.width > 0 && dims.height > 0) {
                      onAspectResolved!(dims.width / dims.height);
                    }
                  },
          ),
        if (entry.isVideo)
          Center(
            child: Container(
              width: playSize,
              height: playSize,
              decoration: BoxDecoration(
                color: const Color(0xA6000000),
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0x59FFFFFF),
                  width: 1.5,
                ),
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: MeetifyyIcon(
                    MeetifyyIcons.play,
                    size: largePlay ? 18 : 12,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 2. `SharedProfilePreview` (`SharedProfilePreview.jsx` + `.module.css`)
class _SharedProfileCard extends StatelessWidget {
  const _SharedProfileCard({required this.profile, this.onTap});

  final Map<String, Object?> profile;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final username = (profile['username'] ?? '').toString().trim();
    final name =
        (profile['displayName'] ?? profile['name'] ?? '').toString().trim();
    final isUnavailable = profile['isUnavailable'] == true ||
        profile['isDeleted'] == true ||
        (username.isEmpty && name.isEmpty);

    if (isUnavailable) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 210, maxWidth: 280),
        child: DashedRoundedBorder(
          color: colors.borderDark,
          backgroundColor: _cardBg(colors),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MeetifyyIcon(
                MeetifyyIcons.userX,
                size: 16,
                color: colors.textMuted,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'This profile is no longer available',
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final displayName = name.isNotEmpty ? name : username;
    final handle = username.startsWith('@') ? username.substring(1) : username;
    final avatar = (profile['avatar'] ?? profile['avatarUrl'])?.toString();

    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 210, maxWidth: 280),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _cardBg(colors),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _cardBorder(colors)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              UserAvatar(avatar: avatar, size: 44, name: displayName),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.7,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                    if (handle.isNotEmpty)
                      Text(
                        '@$handle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 11.8,
                          weight: FontWeight.w500,
                          color: colors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              MeetifyyIcon(
                MeetifyyIcons.chevronRight,
                size: 16,
                color: colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 3. `SharedCommunityPreview` (`SharedCommunityPreview.jsx` + `.module.css`)
class _SharedCommunityCard extends ConsumerWidget {
  const _SharedCommunityCard({required this.community, this.onTap});

  final Map<String, Object?> community;
  final VoidCallback? onTap;

  Color _parseColor(Object? raw) {
    if (raw is String) {
      final hex = raw.trim().replaceFirst('#', '');
      if (hex.length == 6) {
        final v = int.tryParse(hex, radix: 16);
        if (v != null) return Color(0xFF000000 | v);
      }
    }
    return const Color(0xFF2563EB);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final id = (community['id'] ?? '').toString().trim();
    final name = (community['name'] ?? '').toString().trim();
    final isUnavailable =
        community['isUnavailable'] == true || (id.isEmpty && name.isEmpty);

    if (isUnavailable) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
        child: DashedRoundedBorder(
          color: colors.borderDark,
          backgroundColor: _cardBg(colors),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MeetifyyIcon(
                MeetifyyIcons.users,
                size: 16,
                color: colors.textMuted,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'This community is no longer available',
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final displayName = name.isNotEmpty ? name : 'Community';
    final rawCount = community['membersCount'] ?? community['memberCount'];
    final count = rawCount is num
        ? rawCount.toInt()
        : (rawCount is List ? rawCount.length : 0);
    final avatarRef =
        (community['avatarKey'] ?? community['avatar'])?.toString().trim();
    final loader = ref.watch(mediaLoaderProvider);
    final commSources = loader.communitySources(avatarRef);
    final initial = displayName.substring(0, 1).toUpperCase();
    final squircleColor = _parseColor(community['color']);

    final initialWidget = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: squircleColor,
        borderRadius: BorderRadius.circular(11.2),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: MeetifyyFonts.interStyle(
          size: 17.6,
          weight: FontWeight.w700,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );

    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          decoration: BoxDecoration(
            color: _cardBg(colors),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _cardBorder(colors)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11.2),
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: commSources.isNotEmpty
                      ? Image(
                          image: ResizeImage(
                            MediaImage(
                              ref: avatarRef!,
                              variant: 'community-share',
                              sources: commSources,
                              loader: loader,
                            ),
                            width: 160,
                            height: 160,
                            policy: ResizeImagePolicy.fit,
                          ),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => initialWidget,
                        )
                      : initialWidget,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.4,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                    Text(
                      '${formatCompactCount(count)} ${count == 1 ? 'Member' : 'Members'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 11.8,
                        weight: FontWeight.w500,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              MeetifyyIcon(
                MeetifyyIcons.chevronRight,
                size: 16,
                color: colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 4. `SharedActivityPreview` (`ActivityPreviewCard.jsx` + `CalendarIcon.jsx`)
class _SharedActivityCard extends StatelessWidget {
  const _SharedActivityCard({required this.activity, this.onTap});

  final Map<String, Object?> activity;
  final VoidCallback? onTap;

  static const _monthsUpper = [
    'JAN',
    'FEB',
    'MAR',
    'APR',
    'MAY',
    'JUN',
    'JUL',
    'AUG',
    'SEP',
    'OCT',
    'NOV',
    'DEC',
  ];
  static const _monthsShort = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  static const _weekdaysShort = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static final RegExp _monthWordRe = RegExp(r'\b([A-Za-z]{3})\b');
  static final RegExp _dayNumRe = RegExp(r'\b(\d{1,2})\b');

  static ({String month, String day, String metaDate}) _parseDateParts(
    Map<String, Object?> act,
  ) {
    final startDate = act['startDate']?.toString().trim();
    final date = act['date']?.toString().trim();
    final dateLabel = act['dateLabel']?.toString().trim();
    final target = (startDate != null && startDate.isNotEmpty)
        ? startDate
        : (date != null && date.isNotEmpty ? date : dateLabel);

    final parsed = target != null ? DateTime.tryParse(target)?.toLocal() : null;
    if (parsed != null) {
      return (
        month: _monthsUpper[parsed.month - 1],
        day: '${parsed.day}',
        metaDate:
            '${_weekdaysShort[parsed.weekday - 1]}, ${_monthsShort[parsed.month - 1]} ${parsed.day}',
      );
    }

    var month = _monthsUpper[DateTime.now().month - 1];
    var day = '${DateTime.now().day}';
    if (target != null && target.isNotEmpty) {
      final mMatch = _monthWordRe.firstMatch(target);
      if (mMatch != null) month = mMatch.group(1)!.toUpperCase();
      final dMatch = _dayNumRe.firstMatch(target);
      if (dMatch != null) day = dMatch.group(1)!;
      return (month: month, day: day, metaDate: target);
    }
    return (month: month, day: day, metaDate: 'TBD');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final id = (activity['id'] ?? '').toString().trim();
    final title = (activity['title'] ?? '').toString().trim();
    final isUnavailable =
        activity['isUnavailable'] == true || (id.isEmpty && title.isEmpty);

    if (isUnavailable) {
      return SizedBox(
        width: 270,
        child: DashedRoundedBorder(
          color: colors.borderDark,
          backgroundColor: _cardBg(colors),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MeetifyyIcon(
                MeetifyyIcons.calendarX,
                size: 16,
                color: colors.textMuted,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'This activity is no longer available',
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final displayTitle = title.isNotEmpty ? title : 'Activity';
    final defaultCover =
        getDefaultActivityCover(id.isNotEmpty ? id : displayTitle);
    final rawCover =
        (activity['image'] ?? activity['coverImage'])?.toString().trim();
    final cover =
        (rawCover != null && rawCover.isNotEmpty) ? rawCover : defaultCover;
    final dateParts = _parseDateParts(activity);
    final rawTime = activity['time']?.toString().trim();
    final timeOnly = rawTime == null ? '' : activityTimeOnly(rawTime);
    final timeStr = timeOnly.isNotEmpty ? timeOnly : 'TBD';
    final location = (activity['location'] ?? '').toString().trim();

    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: Container(
        width: 270,
        // 330 at the default font size; the info block below may grow (D-099).
        constraints: const BoxConstraints(minHeight: 330),
        decoration: BoxDecoration(
          color: _cardBg(colors),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _cardBorder(colors)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 230,
              margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: colors.bgSoft,
              ),
              child: SignedChatImage(
                primaryRef: cover,
                fallbackRef: defaultCover,
                variant: 'activity-cover',
                maxDecodeDimension: 640,
              ),
            ),
            // 90 at the default font size; taller when the title and meta
            // lines grow, never clipped (D-099).
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 90),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _ActivityCalendarBadge(
                      month: dateParts.month,
                      day: dateParts.day,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 14.2,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${dateParts.metaDate} • $timeStr',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 11.5,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                          if (location.isNotEmpty) ...[
                            const SizedBox(height: 1.5),
                            Row(
                              children: [
                                MeetifyyIcon(
                                  MeetifyyIcons.mapPin,
                                  size: 12,
                                  color: colors.textMuted,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    location,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeetifyyFonts.interStyle(
                                      size: 11.5,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityCalendarBadge extends StatelessWidget {
  const _ActivityCalendarBadge({required this.month, required this.day});

  final String month;
  final String day;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 46,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFFFFF), width: 2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 3),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFEF4444), Color(0xFFE11D48)],
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                month,
                style: MeetifyyFonts.interStyle(
                  size: 9.2,
                  weight: FontWeight.w700,
                  color: const Color(0xFFFFFFFF),
                  height: 1.0,
                ).copyWith(letterSpacing: 0.5),
              ),
            ),
            Expanded(
              child: Container(
                width: double.infinity,
                color: const Color(0xFFF8FAFC),
                alignment: Alignment.center,
                child: Text(
                  day,
                  style: MeetifyyFonts.interStyle(
                    size: 17,
                    weight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfessionFetchEntry {
  const _ConfessionFetchEntry({
    this.data,
    this.gone = false,
  });

  final Map<String, Object?>? data;
  final bool gone;
}

class _ConfessionShareCache {
  _ConfessionShareCache(this._deleted);

  /// Deleted in this session: never shown from the kept copy.
  final GoneContent _deleted;

  static const int maxEntries = 80;
  final LinkedHashMap<String, _ConfessionFetchEntry> _entries =
      LinkedHashMap<String, _ConfessionFetchEntry>();

  _ConfessionFetchEntry? get(String id) {
    if (_deleted.contains(id)) return const _ConfessionFetchEntry(gone: true);
    final hit = _entries.remove(id);
    if (hit != null) {
      _entries[id] = hit;
    }
    return hit;
  }

  void put(String id, _ConfessionFetchEntry entry) {
    _entries.remove(id);
    _entries[id] = entry;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

final _confessionShareCacheProvider = Provider<_ConfessionShareCache>((ref) {
  ref.watch(sessionControllerProvider.select((s) => s.user?.id));
  final cache = _ConfessionShareCache(ref.watch(apiProvider).client.gone);
  ref.onDispose(cache.clear);
  return cache;
});

/// 5. `SharedConfessionPreview` (`SharedConfessionPreview.jsx` + `ConfessionShareMessage`)
class _ConfessionShareCard extends ConsumerStatefulWidget {
  const _ConfessionShareCard({
    required this.confessionId,
    required this.inlineData,
    required this.isMe,
    this.standaloneTimeLabel,
    this.onTap,
  });

  final String confessionId;
  final Map<String, Object?> inlineData;
  final bool isMe;
  final String? standaloneTimeLabel;
  final VoidCallback? onTap;

  @override
  ConsumerState<_ConfessionShareCard> createState() =>
      _ConfessionShareCardState();
}

class _ConfessionShareCardState extends ConsumerState<_ConfessionShareCard> {
  bool _loading = false;
  bool _gone = false;
  bool _error = false;
  Map<String, Object?>? _data;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _initLoad();
  }

  @override
  void didUpdateWidget(_ConfessionShareCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.confessionId != widget.confessionId) {
      _gen++;
      _initLoad();
    }
  }

  void _initLoad() {
    final inlineConf = JsonReader.mapOrNull(widget.inlineData['confession']) ??
        widget.inlineData;
    final inlineText =
        (inlineConf['content'] ?? inlineConf['text'])?.toString().trim();
    if (inlineText != null && inlineText.isNotEmpty) {
      _data = inlineConf;
      _loading = false;
      _gone = false;
      _error = false;
      return;
    }

    if (widget.confessionId.isEmpty) {
      _gone = true;
      _loading = false;
      _error = false;
      return;
    }

    final cached =
        ref.read(_confessionShareCacheProvider).get(widget.confessionId);
    if (cached != null) {
      _data = cached.data;
      _gone = cached.gone;
      _loading = false;
      _error = false;
      return;
    }

    unawaited(_fetch(skipSyncSetState: true));
  }

  Future<void> _fetch({bool skipSyncSetState = false}) async {
    final id = widget.confessionId;
    if (id.isEmpty) return;
    final gen = ++_gen;
    if (skipSyncSetState) {
      _loading = true;
      _error = false;
      _gone = false;
    } else if (mounted) {
      setState(() {
        _loading = true;
        _error = false;
        _gone = false;
      });
    }
    try {
      final raw = await ref.read(apiProvider).client.get<Map<String, Object?>>(
            '/api/confessions/${Uri.encodeComponent(id)}',
            ApiClient.objectBody,
          );
      if (!mounted || gen != _gen) return;
      final cache = ref.read(_confessionShareCacheProvider);
      final unwrapped = JsonReader.mapOrNull(raw['confession']) ?? raw;
      if (unwrapped.isEmpty || unwrapped['isDeleted'] == true) {
        cache.put(id, const _ConfessionFetchEntry(gone: true));
        setState(() {
          _loading = false;
          _gone = true;
        });
        return;
      }
      cache.put(id, _ConfessionFetchEntry(data: unwrapped));
      setState(() {
        _loading = false;
        _data = unwrapped;
      });
    } on ApiFailure catch (err) {
      if (!mounted || gen != _gen) return;
      if (err is HttpFailure &&
          (err.status == 403 || err.status == 404 || err.status == 410)) {
        ref
            .read(_confessionShareCacheProvider)
            .put(id, const _ConfessionFetchEntry(gone: true));
        setState(() {
          _loading = false;
          _gone = true;
        });
      } else {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    } on Object {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  static List<Color> _anonGradient(String seed) {
    var hash = 0;
    for (var i = 0; i < seed.length; i++) {
      hash = ((hash << 5) - hash + seed.codeUnitAt(i)).toSigned(32);
    }
    const palettes = [
      [Color(0xFF6366F1), Color(0xFF4F46E5)],
      [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
      [Color(0xFFEC4899), Color(0xFFBE185D)],
      [Color(0xFF0EA5E9), Color(0xFF0369A1)],
      [Color(0xFF10B981), Color(0xFF047857)],
      [Color(0xFFF59E0B), Color(0xFFD97706)],
    ];
    return palettes[hash.abs() % palettes.length];
  }

  Widget _wrapWithFooter(Widget card) {
    final t = widget.standaloneTimeLabel;
    if (t == null || t.isEmpty) return card;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          widget.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        card,
        StandaloneTimeFooter(timeText: t, isMe: widget.isMe),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    if (_gone) {
      final incomingBg =
          colors.isDark ? const Color(0xFF33343A) : const Color(0xFFE8E8EE);
      return Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: widget.isMe ? null : incomingBg,
          border: widget.isMe ? null : Border.all(color: _cardBorder(colors)),
          gradient: widget.isMe
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF2563EB), Color(0xFF4F46E5)],
                )
              : null,
        ),
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 10,
          runSpacing: 2,
          children: [
            Text(
              'This confession is no longer available',
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                style: FontStyle.italic,
                color: (widget.isMe ? const Color(0xFFFFFFFF) : colors.textMain)
                    .withValues(alpha: 0.70),
              ),
            ),
            if (widget.standaloneTimeLabel != null)
              BubbleTimeLabel(
                timeText: widget.standaloneTimeLabel!,
                isMe: widget.isMe,
                opacity: 0.60,
              ),
          ],
        ),
      );
    }

    if (_loading) {
      return _wrapWithFooter(
        Container(
          width: 270,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _cardBg(colors),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _cardBorder(colors)),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Skeleton.circle(size: 34),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Skeleton.text(width: 100, height: 12),
                        SizedBox(height: 5),
                        Skeleton.text(width: 140, height: 10),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 10),
              Skeleton.text(height: 12),
              SizedBox(height: 6),
              Skeleton.text(width: 190, height: 12),
            ],
          ),
        ),
      );
    }

    if (_error || _data == null) {
      return _wrapWithFooter(
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 230, maxWidth: 300),
          child: DashedRoundedBorder(
            color: colors.borderDark,
            backgroundColor: _cardBg(colors),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'Couldn’t load this confession.',
                    style: MeetifyyFonts.interStyle(
                      size: 12.5,
                      color: colors.textMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Pressable(
                  onTap: () => unawaited(_fetch()),
                  child: Text(
                    'Retry',
                    style: MeetifyyFonts.interStyle(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: colors.primaryInk,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final c = _data!;
    final rawHandle = (c['handle'] ?? c['anonHandle'] ?? 'anon').toString().trim();
    final handle = rawHandle.startsWith('@') ? rawHandle.substring(1) : rawHandle;
    final content = (c['content'] ?? c['text'] ?? '').toString().trim();
    final ago = formatRelativeShort(c['createdAt']?.toString());
    final grad = _anonGradient(handle.isNotEmpty ? handle : widget.confessionId);

    var reactionsTotal = (c['reactionsCount'] as num?)?.toInt() ?? 0;
    final reactionsMap = JsonReader.mapOrNull(c['reactions']);
    if (reactionsMap != null) {
      var sum = 0;
      for (final val in reactionsMap.values) {
        if (val is num) sum += val.toInt();
      }
      if (sum > 0) reactionsTotal = sum;
    }

    return _wrapWithFooter(
      Pressable(
        onTap: widget.onTap,
        pressedScale: 0.985,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 260, maxWidth: 330),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _cardBg(colors),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _cardBorder(colors)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: grad,
                        ),
                      ),
                      child: const Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.sparkles,
                          size: 16,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '@$handle',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.6,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          Text(
                            ago.isNotEmpty
                                ? 'Anonymous confession · $ago'
                                : 'Anonymous confession',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 11.4,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (content.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    content,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 14,
                      height: 1.48,
                      color: colors.textMain,
                    ),
                  ),
                ],
                if (reactionsTotal > 0) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.only(top: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: _cardBorder(colors)),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Text('❤️ 😂 😮', style: TextStyle(fontSize: 12)),
                        const SizedBox(width: 6),
                        Text(
                          '$reactionsTotal',
                          style: MeetifyyFonts.interStyle(
                            size: 12,
                            weight: FontWeight.w600,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 6. `GroupInviteCard` (`MessageBubble.jsx` lines 590-663)
class _GroupInviteCard extends StatelessWidget {
  const _GroupInviteCard({
    required this.groupId,
    required this.groupName,
    this.groupAvatar,
    required this.fromText,
    this.onTap,
  });

  final String groupId;
  final String groupName;
  final String? groupAvatar;
  final String fromText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 320),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: _cardBg(colors),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _cardBorder(colors)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  UserAvatar(
                    avatar: groupAvatar,
                    size: 48,
                    name: groupName,
                    group: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          groupName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 14.7,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                        Text(
                          'Group invite from $fromText',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 11.8,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                height: 38,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF6366F1), Color(0xFF4F46E5)],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  groupId.isEmpty ? 'Invite unavailable' : 'View group',
                  style: MeetifyyFonts.interStyle(
                    size: 13.3,
                    weight: FontWeight.w600,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact post preview card displayed **above** a message bubble when replying
/// to a shared post (`PostReplyPreview.jsx` + `.module.css`).
class PostReplyPreviewCard extends ConsumerWidget {
  const PostReplyPreviewCard({
    super.key,
    required this.replyTo,
    required this.isMe,
    this.senderName = '',
    this.viewerId,
    this.onTapFallbackMessage,
    this.maxWidth,
  });

  final MessageReplyTo replyTo;
  final bool isMe;
  final String senderName;
  final String? viewerId;
  final VoidCallback? onTapFallbackMessage;
  final double? maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final maxCardW =
        maxWidth ?? math.min(MediaQuery.sizeOf(context).width * 0.78, 326.0);
    final post = replyTo.post ??
        JsonReader.mapOrNull(replyTo.inviteData?['post']) ??
        const <String, Object?>{};
    // A reply loaded from history or pushed by the socket carries the quoted
    // post as `shareId` alone (no post data); PostReplyPreview.jsx falls back
    // to it and fetches the post when nothing has it yet.
    final inlinePostId = (post['id'] ?? '').toString().trim();
    final postId = inlinePostId.isNotEmpty
        ? inlinePostId
        : (replyTo.shareType == 'post' || replyTo.shareType == 'postShare')
            ? (replyTo.shareId?.trim() ?? '')
            : '';
    final cachedPost =
        postId.isNotEmpty ? ref.watch(postEntityProvider(postId)) : null;
    final hasInlineAuthor = post['author'] != null ||
        post['authorUsername'] != null ||
        post['authorDisplayName'] != null;
    final fetched = postId.isNotEmpty &&
            cachedPost == null &&
            !hasInlineAuthor &&
            !replyTo.isUnsent
        ? ref.watch(quotedPostProvider(postId))
        : null;
    final livePost = cachedPost ?? fetched?.value;
    // Unavailable only when there is nothing to show and nothing to fetch, or
    // the fetch failed (a deleted or hidden post): PostReplyPreview.jsx
    // `isUnavailable`. While the post loads the card shows its frame.
    final unavailable = post['isDeleted'] == true ||
        ref.watch(deletedPostIdsProvider).contains(postId) ||
        ref.read(apiProvider).client.gone.contains(postId) ||
        (livePost == null &&
            post.isEmpty &&
            (postId.isEmpty || fetched?.hasError == true));
    final authorObj = JsonReader.mapOrNull(post['author']);
    final rawHandle = (livePost != null &&
            livePost.author.username.isNotEmpty &&
            livePost.author.username != 'user'
        ? livePost.author.username
        : (post['authorUsername'] ?? authorObj?['username'] ?? ''))
        .toString()
        .trim();
    final handle =
        rawHandle.startsWith('@') ? rawHandle.substring(1) : rawHandle;
    final authorName = (livePost != null &&
            livePost.author.shownName.isNotEmpty &&
            livePost.author.shownName != 'User'
        ? livePost.author.shownName
        : (post['authorDisplayName'] ??
            post['authorName'] ??
            authorObj?['displayName'] ??
            authorObj?['name'] ??
            post['authorUsername'] ??
            authorObj?['username'] ??
            ''))
        .toString()
        .trim();
    final avatar = livePost?.author.avatar ??
        (post['authorAvatar'] ?? authorObj?['avatar'])?.toString().trim();
    final postText = (livePost != null && livePost.text.trim().isNotEmpty
            ? livePost.text
            : (post['text'] ?? post['content'] ?? ''))
        .toString()
        .trim();
    final media = (livePost != null && livePost.media.isNotEmpty)
        ? [for (final item in livePost.media) _PostMediaEntry.fromPostMediaItem(item)]
        : (post.isNotEmpty
            ? _extractPostMedia(post)
            : const <_PostMediaEntry>[]);
    final poll = livePost?.poll ?? (post.isNotEmpty ? _extractPostPoll(post) : null);
    final communityObj = JsonReader.mapOrNull(post['community']);
    final communityName = (livePost?.community?.name ??
            post['communityName'] ??
            communityObj?['name'] ??
            '')
        .toString()
        .trim();
    final createdAt =
        livePost?.createdAt ?? (post['createdAt'] ?? post['timestamp'])?.toString();
    final ago = formatTimeAgo(createdAt);
    final rawTime = (livePost?.time ?? post['time'] ?? '').toString().trim();
    final timeLabel = ago.isNotEmpty ? ago : rawTime;

    final postAuthorId = (livePost != null && livePost.authorId.isNotEmpty
            ? livePost.authorId
            : (post['authorId'] ?? authorObj?['id'] ?? ''))
        .toString();
    final isOwnPost =
        viewerId != null && viewerId!.isNotEmpty && postAuthorId == viewerId;

    final actor = isMe
        ? 'You'
        : (senderName.trim().isNotEmpty ? senderName.trim() : 'Someone');
    final targetLabel = isOwnPost
        ? (isMe ? 'your own post' : 'your post')
        : (authorName.isNotEmpty ? "$authorName's post" : 'a post');

    final cardBg =
        colors.isDark ? const Color(0xFF23242C) : const Color(0xFFDBDBE2);
    final avatarRingColor = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.10)
        : const Color.fromRGBO(41, 37, 36, 0.08);
    final bodyText = postText.isNotEmpty
        ? postText
        : (poll != null &&
                poll.question.trim().isNotEmpty &&
                poll.question.trim() != 'Poll'
            ? poll.question.trim()
            : '');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '$actor replied to $targetLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeetifyyFonts.interStyle(
              size: 11.2,
              weight: FontWeight.w500,
              color: colors.textMuted,
            ),
          ),
        ),
        if (unavailable)
          Pressable(
            onTap: onTapFallbackMessage,
            child: SizedBox(
              width: math.min(236.0, maxCardW),
              child: DashedRoundedBorder(
                color: colors.borderDark,
                radius: 14,
                backgroundColor: cardBg,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MeetifyyIcon(
                      MeetifyyIcons.fileX,
                      size: 14,
                      color: colors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Post unavailable',
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          Pressable(
            onTap: postId.isEmpty
                ? onTapFallbackMessage
                : () {
                    if (ref.read(offlineGuardProvider).refuseOffline()) return;
                    unawaited(
                      context.openPage<void>(
                        Routes.post(postId),
                        effect: PageEffect.slide,
                      ),
                    );
                  },
            pressedScale: 0.985,
            child: SizedBox(
              width: math.min(256.0, maxCardW),
              child: FloatingGlassCard(
                radius: 20,
                showShadow: false,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: avatarRingColor,
                                width: 1,
                              ),
                            ),
                            child: UserAvatar(
                              avatar: avatar,
                              size: 32,
                              name: authorName.isNotEmpty ? authorName : 'User',
                            ),
                          ),
                          const SizedBox(width: 8.5),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  authorName.isNotEmpty
                                      ? authorName
                                      : 'Meetifyy',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.5,
                                    weight: FontWeight.w600,
                                    letterSpacingEm: -0.01,
                                    height: 1.25,
                                    color: colors.textMain,
                                  ),
                                ),
                                if (communityName.isNotEmpty ||
                                    handle.isNotEmpty ||
                                    timeLabel.isNotEmpty) ...[
                                  const SizedBox(height: 1.5),
                                  _SharedPostSubtitle(
                                    communityName: communityName,
                                    handle: handle,
                                    timeLabel: timeLabel,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (bodyText.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          bodyText,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            height: 1.45,
                            color: colors.textMain,
                          ),
                        ),
                      ],
                      if (media.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _PostMediaCollage(
                          postId: postId,
                          media: media,
                        ),
                      ],
                      if (poll != null) ...[
                        const SizedBox(height: 8),
                        PollCard(
                          poll: poll,
                          viewerId: viewerId,
                          disabled: true,
                          onVote: (_) {},
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 4),
      ],
    );
  }
}
