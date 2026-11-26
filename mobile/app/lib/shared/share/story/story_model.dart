import 'package:flutter/foundation.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../widgets/activity_cover.dart';

/// What an Instagram Story card SHOWS, decided without drawing anything
/// (frontend/src/shared/lib/share/story/model.js, ported rule for rule): which
/// images make the collage, how many poll options fit, what the counts read
/// as. The renderer (story_renderer.dart) only places what it is given.

/// The card is laid out at this width; Instagram scales the sticker freely.
const double storyCardWidth = 1000;

/// The Story background behind the sticker, as `#RRGGBB` (Instagram paints a
/// vertical gradient between them; the in-app preview paints the same).
const storyBackgroundTop = '#1D4ED8';
const storyBackgroundBottom = '#0F172A';

const _maxCollageImages = 4;
const _maxPollOptions = 4;

/// Where a picture comes from, which decides how it is fetched (the same
/// source chains the screens use).
enum StoryImageKind { avatar, community, post, cover, communityCover, preset }

/// One picture a card may draw.
@immutable
class StoryImage {
  const StoryImage(this.ref, this.kind);

  final String ref;
  final StoryImageKind kind;

  @override
  bool operator ==(Object other) => other is StoryImage && other.ref == ref && other.kind == kind;

  @override
  int get hashCode => Object.hash(ref, kind);
}

/// "12", "1.2K", "12.4K", "3.1M".
String compactCount(int n) {
  final count = n > 0 ? n : 0;
  String trim(String s) => s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  if (count >= 1000000) return '${trim((count / 1000000).toStringAsFixed(1))}M';
  if (count >= 1000) return '${trim((count / 1000).toStringAsFixed(1))}K';
  return '$count';
}

/// "1 like", "24 likes", "1.5K likes".
String countLabel(int n, String one, String many) => '${compactCount(n)} ${n == 1 ? one : many}';

enum CollageLayout { single, pair, feature, grid }

@immutable
class StoryCollage {
  const StoryCollage(this.layout, this.images, this.more);

  /// The arrangement for these images: 1 single, 2 pair, 3 feature (one tall
  /// left, two stacked right), 4+ a 2×2 grid whose last tile carries "+N".
  factory StoryCollage.of(List<StoryImage> images, {int moreBefore = 0}) {
    final shown = images.take(_maxCollageImages).toList();
    final layout = switch (shown.length) {
      0 => null,
      1 => CollageLayout.single,
      2 => CollageLayout.pair,
      3 => CollageLayout.feature,
      _ => CollageLayout.grid,
    };
    return StoryCollage(layout, shown, moreBefore + (images.length - shown.length));
  }

  final CollageLayout? layout;
  final List<StoryImage> images;
  final int more;
}

@immutable
class StoryPollOption {
  const StoryPollOption(this.text, this.pct, this.leading);

  final String text;

  /// Null when nobody has voted (a row of 0 % bars reads as a dead poll).
  final int? pct;
  final bool leading;
}

@immutable
class StoryPoll {
  const StoryPoll({required this.question, required this.options, required this.hiddenOptions, required this.votesLabel});

  factory StoryPoll.of(PostPoll poll) {
    final total = poll.totalVotes;
    final shown = poll.options.take(_maxPollOptions).toList();
    final leader = total > 0 ? poll.options.map((o) => o.votes).fold<int>(0, (a, b) => b > a ? b : a) : -1;
    return StoryPoll(
      // Only when it says something the post text does not already say.
      question: poll.question.isNotEmpty && poll.question != 'Poll' ? poll.question : '',
      options: [
        for (final o in shown)
          StoryPollOption(o.text, total > 0 ? (o.votes / total * 100).round() : null, total > 0 && o.votes == leader),
      ],
      hiddenOptions: poll.options.length > _maxPollOptions ? poll.options.length - _maxPollOptions : 0,
      votesLabel: '${compactCount(total)} ${total == 1 ? 'vote' : 'votes'}',
    );
  }

  final String question;
  final List<StoryPollOption> options;
  final int hiddenOptions;
  final String votesLabel;
}

/// A cover: an uploaded picture, a CSS gradient (drawn from its colour
/// stops), or nothing.
@immutable
class StoryCover {
  const StoryCover.empty()
      : image = null,
        gradient = null;
  const StoryCover.image(StoryImage this.image) : gradient = null;
  const StoryCover.gradient(String this.gradient) : image = null;

  /// `describeCover`: the old platform-default keys point at deleted objects
  /// and count as empty.
  factory StoryCover.describe(String? raw, StoryImageKind kind) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty || value.contains('/api/media/defaults/')) return const StoryCover.empty();
    if (RegExp(r'^(linear|radial|conic)-gradient').hasMatch(value)) return StoryCover.gradient(value);
    return StoryCover.image(StoryImage(value, kind));
  }

  final StoryImage? image;
  final String? gradient;
}

/// The card model the renderer draws.
@immutable
sealed class StoryModel {
  const StoryModel({required this.url});

  /// The public link; the card prints its host.
  final String url;

  /// Pictures to load before drawing.
  List<StoryImage> get images;
}

@immutable
class PostStory extends StoryModel {
  const PostStory({
    required super.url,
    required this.authorName,
    required this.authorUsername,
    required this.authorAvatar,
    required this.text,
    required this.collage,
    required this.poll,
    required this.stats,
  });

  factory PostStory.of(Post post, {required String url}) {
    final pictures = [
      for (final m in post.media)
        if (!_isVideo(m) && m.url.trim().isNotEmpty) StoryImage(m.url.trim(), StoryImageKind.post),
    ];
    final avatar = post.author.avatar?.trim();
    return PostStory(
      url: url,
      authorName: post.author.shownName.isNotEmpty ? post.author.shownName : 'Someone',
      authorUsername: post.author.username,
      authorAvatar: avatar == null || avatar.isEmpty ? null : StoryImage(avatar, StoryImageKind.avatar),
      text: post.text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(),
      collage: StoryCollage.of(pictures),
      poll: post.poll == null ? null : StoryPoll.of(post.poll!),
      // The footer carries the post's reactions, not its age: a story is
      // seen for a day, and "3h ago" would be wrong within the hour.
      stats: '${countLabel(post.likeCount, 'like', 'likes')} · ${countLabel(post.commentCount, 'comment', 'comments')}',
    );
  }

  final String authorName;
  final String authorUsername;
  final StoryImage? authorAvatar;
  final String text;
  final StoryCollage collage;
  final StoryPoll? poll;
  final String stats;

  @override
  List<StoryImage> get images => [?authorAvatar, ...collage.images];
}

/// A profile or a community: cover, avatar, name and one or two lines.
@immutable
class IdentityStory extends StoryModel {
  const IdentityStory({
    required super.url,
    required this.name,
    required this.subtitle,
    required this.avatar,
    required this.cover,
    this.avatarColor,
    this.squareAvatar = false,
    this.description = '',
  });

  factory IdentityStory.profile(UserProfile profile, {required String url}) {
    final avatar = profile.avatar?.trim();
    return IdentityStory(
      url: url,
      name: profile.shownName,
      subtitle: profile.username.isEmpty ? '' : '@${profile.username}',
      avatar: avatar == null || avatar.isEmpty ? null : StoryImage(avatar, StoryImageKind.avatar),
      cover: StoryCover.describe(profile.cover, StoryImageKind.cover),
    );
  }

  factory IdentityStory.community(CommunitySummary community, {required String url}) {
    final avatar = community.avatar?.trim();
    return IdentityStory(
      url: url,
      name: community.name.isNotEmpty ? community.name : 'Community',
      subtitle: '${compactCount(community.memberCount)} ${community.memberCount == 1 ? 'member' : 'members'}',
      avatar: avatar == null || avatar.isEmpty ? null : StoryImage(avatar, StoryImageKind.community),
      avatarColor: community.color,
      // Communities use a rounded square, like their avatar in the app.
      squareAvatar: true,
      description: (community.description ?? '').replaceAll(RegExp(r'\s+'), ' ').trim(),
      cover: StoryCover.describe(community.coverImage, StoryImageKind.communityCover),
    );
  }

  final String name;
  final String subtitle;
  final StoryImage? avatar;
  final String? avatarColor;
  final bool squareAvatar;
  final String description;
  final StoryCover cover;

  @override
  List<StoryImage> get images => [?avatar, ?cover.image];
}

/// A Crew activity: the chat's activity card, scaled up.
@immutable
class ActivityStory extends StoryModel {
  const ActivityStory({
    required super.url,
    required this.title,
    required this.meta,
    required this.location,
    required this.month,
    required this.day,
    required this.image,
  });

  factory ActivityStory.of({
    required String url,
    required String id,
    required String title,
    String? coverImage,
    String? startDateIso,
    String? timeLabel,
    String? location,
    DateTime? today,
  }) {
    final date = startDateIso == null ? null : DateTime.tryParse(startDateIso)?.toLocal();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final now = today ?? DateTime.now();
    final day = date ?? now;
    final dayLabel = date == null ? '' : '${months[date.month - 1]} ${date.day}';
    final time = (timeLabel ?? '').trim();
    final cover = (coverImage ?? '').trim();
    return ActivityStory(
      url: url,
      title: title,
      meta: [dayLabel, if (time.isNotEmpty) time else 'TBD'].where((s) => s.isNotEmpty).join(' • '),
      location: (location ?? '').trim(),
      month: months[day.month - 1].toUpperCase(),
      day: '${day.day}',
      // The same deterministic fallback the chat card shows.
      image: cover.isNotEmpty
          ? StoryImage(cover, StoryImageKind.post)
          : StoryImage(defaultActivityCoverUrl(id.isNotEmpty ? id : title), StoryImageKind.preset),
    );
  }

  final String title;
  final String meta;
  final String location;
  final String month;
  final String day;
  final StoryImage image;

  @override
  List<StoryImage> get images => [image];
}

/// The feed's own rule: a video is typed `video`/`video/*` or has a video
/// extension; everything else is a picture.
bool _isVideo(PostMediaItem item) {
  final type = item.type.toLowerCase();
  final src = item.url;
  return type == 'video' || type.startsWith('video/') || RegExp(r'\.(mp4|webm)(\?|$)', caseSensitive: false).hasMatch(src);
}
