import 'package:meta/meta.dart';

import '../transport/json_reader.dart';
import 'community_summary.dart';

/// Author summary embedded in a post, comment, or mention search result.
@immutable
class PostAuthor {
  const PostAuthor({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatar,
    this.isCampusRep = false,
    this.collegeId,
    this.collegeName,
    this.mutualCount = 0,
    this.json = const <String, Object?>{},
  });

  factory PostAuthor.fromJson(Object? value, {String fallbackId = ''}) {
    final map = JsonReader.mapOrNull(value);
    if (map == null) {
      return PostAuthor(
        id: fallbackId,
        username: 'user',
        displayName: 'User',
      );
    }
    final id = JsonReader.stringOrNull(map, 'id') ??
        (map['id'] is num ? '${map['id']}' : fallbackId);
    final username = _nonEmpty(JsonReader.stringOrNull(map, 'username')) ?? 'user';
    final displayName = _nonEmpty(JsonReader.stringOrNull(map, 'displayName')) ??
        _nonEmpty(JsonReader.stringOrNull(map, 'name')) ??
        username;
    final avatar = _nonEmpty(JsonReader.stringOrNull(map, 'avatar')) ??
        _nonEmpty(JsonReader.stringOrNull(map, 'avatarUrl'));
    final collegeMap = JsonReader.mapOrNull(map['college']);
    final affiliationMap = JsonReader.mapOrNull(map['campusAffiliation']);
    final affiliationCollege = JsonReader.mapOrNull(affiliationMap?['college']);
    final collegeName = _nonEmpty(JsonReader.stringOrNull(map, 'collegeName')) ??
        _nonEmpty(JsonReader.stringOrNull(collegeMap ?? const {}, 'shortName')) ??
        _nonEmpty(JsonReader.stringOrNull(collegeMap ?? const {}, 'name')) ??
        _nonEmpty(JsonReader.stringOrNull(affiliationCollege ?? const {}, 'shortName')) ??
        _nonEmpty(JsonReader.stringOrNull(affiliationCollege ?? const {}, 'name'));
    return PostAuthor(
      id: id,
      username: username,
      displayName: displayName,
      avatar: avatar,
      isCampusRep: JsonReader.boolOr(map, 'isCampusRep', false),
      collegeId: _nonEmpty(JsonReader.stringOrNull(map, 'collegeId')),
      collegeName: collegeName,
      mutualCount: JsonReader.intOr(map, 'mutualCount', 0),
      json: Map.unmodifiable(map),
    );
  }

  final String id;
  final String username;
  final String displayName;
  final String? avatar;
  final bool isCampusRep;
  final String? collegeId;
  final String? collegeName;
  final int mutualCount;
  final Map<String, Object?> json;

  String get shownName => displayName.isNotEmpty ? displayName : username;

  bool get isCollegeRepresentative => isCampusRep;

  Map<String, Object?> toJson() => {
        ...json,
        'id': id,
        'username': username,
        'displayName': displayName,
        'avatar': avatar,
        'isCampusRep': isCampusRep,
        if (collegeId != null) 'collegeId': collegeId,
        if (collegeName != null) 'collegeName': collegeName,
        if (mutualCount > 0) 'mutualCount': mutualCount,
      };

  static String? _nonEmpty(String? v) => v == null || v.trim().isEmpty ? null : v.trim();

  @override
  bool operator ==(Object other) =>
      other is PostAuthor &&
      other.id == id &&
      other.username == username &&
      other.displayName == displayName &&
      other.avatar == avatar &&
      other.isCampusRep == isCampusRep &&
      other.collegeId == collegeId &&
      other.collegeName == collegeName;

  @override
  int get hashCode =>
      Object.hash(id, username, displayName, avatar, isCampusRep, collegeId, collegeName);
}

/// Structured `@username` mention range inside a post or comment body.
@immutable
class PostMention {
  const PostMention({
    required this.userId,
    required this.username,
    required this.start,
    required this.end,
  });

  factory PostMention.fromJson(Object? value) {
    final map = JsonReader.map(value, 'mention');
    return PostMention(
      userId: JsonReader.stringOrNull(map, 'userId') ??
          (map['userId'] is num ? '${map['userId']}' : ''),
      username: JsonReader.stringOrNull(map, 'username') ?? '',
      start: JsonReader.intOr(map, 'start', 0),
      end: JsonReader.intOr(map, 'end', 0),
    );
  }

  final String userId;
  final String username;
  final int start;
  final int end;

  PostMention shift(int delta) => PostMention(
        userId: userId,
        username: username,
        start: start + delta,
        end: end + delta,
      );

  Map<String, Object?> toJson() => {
        'userId': userId,
        'username': username,
        'start': start,
        'end': end,
      };

  @override
  bool operator ==(Object other) =>
      other is PostMention &&
      other.userId == userId &&
      other.username == username &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(userId, username, start, end);
}

/// Normalized media attachment on a post (`MediaGrid.jsx` `normalizeMedia`).
@immutable
class PostMediaItem {
  const PostMediaItem({
    required this.rawSrc,
    required this.type,
    this.width,
    this.height,
    this.aspectRatio,
    this.poster,
    this.placeholder,
  });

  factory PostMediaItem.fromJson(Object? value) {
    if (value is String) {
      final isVid = _looksLikeVideo(value, '');
      return PostMediaItem(rawSrc: value, type: isVid ? 'video' : 'image');
    }
    final map = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final rawSrc = JsonReader.stringOrNull(map, 'url') ??
        JsonReader.stringOrNull(map, 'storageKey') ??
        JsonReader.stringOrNull(map, 'path') ??
        JsonReader.stringOrNull(map, 'objectKey') ??
        JsonReader.stringOrNull(map, 'mediaKey') ??
        '';
    final typeStr = (JsonReader.stringOrNull(map, 'type') ??
            JsonReader.stringOrNull(map, 'mimeType') ??
            JsonReader.stringOrNull(map, 'mediaType') ??
            '')
        .toLowerCase();
    final isVid = _looksLikeVideo(rawSrc, typeStr);
    final rawNested = JsonReader.mapOrNull(map['raw']);
    final width = _positiveInt(
      JsonReader.numOrNull(map, 'width') ??
          JsonReader.numOrNull(rawNested ?? const {}, 'width') ??
          JsonReader.numOrNull(map, 'originalWidth'),
    );
    final height = _positiveInt(
      JsonReader.numOrNull(map, 'height') ??
          JsonReader.numOrNull(rawNested ?? const {}, 'height') ??
          JsonReader.numOrNull(map, 'originalHeight'),
    );
    final explicitAspect = _positiveDouble(
      JsonReader.numOrNull(map, 'aspectRatio') ??
          JsonReader.numOrNull(rawNested ?? const {}, 'aspectRatio'),
    );
    final aspect = explicitAspect ??
        (width != null && height != null && height > 0 ? width / height : null);
    final poster = JsonReader.stringOrNull(map, 'poster') ??
        JsonReader.stringOrNull(map, 'thumbnail') ??
        JsonReader.stringOrNull(map, 'thumbnailUrl');
    final placeholder = _safePlaceholder(
      JsonReader.stringOrNull(map, 'placeholder') ??
          JsonReader.stringOrNull(map, 'blurDataUrl'),
    );
    return PostMediaItem(
      rawSrc: rawSrc,
      type: isVid ? 'video' : 'image',
      width: width,
      height: height,
      aspectRatio: aspect,
      poster: poster,
      placeholder: placeholder,
    );
  }

  final String rawSrc;
  final String type;
  final int? width;
  final int? height;
  final double? aspectRatio;
  final String? poster;
  final String? placeholder;

  bool get isVideo => type == 'video';

  String get url => rawSrc;
  String? get thumbnailUrl => poster;
  String? get blurDataUrl => placeholder;

  double? get declaredAspect =>
      aspectRatio ?? (width != null && height != null && height! > 0 ? width! / height! : null);

  Map<String, Object?> toJson() => {
        'url': rawSrc,
        'type': type,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (aspectRatio != null) 'aspectRatio': aspectRatio,
        if (poster != null) 'poster': poster,
        if (placeholder != null) 'placeholder': placeholder,
      };

  static bool _looksLikeVideo(String src, String typeStr) {
    final lowerSrc = src.toLowerCase().split('?').first;
    return typeStr == 'video' ||
        typeStr.startsWith('video/') ||
        lowerSrc.endsWith('.mp4') ||
        lowerSrc.endsWith('.webm') ||
        lowerSrc.endsWith('.ogv') ||
        src.startsWith('data:video');
  }

  static int? _positiveInt(num? n) => n != null && n > 0 ? n.toInt() : null;
  static double? _positiveDouble(num? n) =>
      n != null && n.isFinite && n > 0 ? n.toDouble() : null;

  static final RegExp _placeholderDataUrl =
      RegExp(r'^data:image\/(?:webp|jpeg|png);base64,[A-Za-z0-9+/]+={0,2}$');

  static String? _safePlaceholder(String? value) {
    if (value == null || value.length > 1500) return null;
    return _placeholderDataUrl.hasMatch(value) ? value : null;
  }

  @override
  bool operator ==(Object other) =>
      other is PostMediaItem &&
      other.rawSrc == rawSrc &&
      other.type == type &&
      other.width == width &&
      other.height == height &&
      other.aspectRatio == aspectRatio &&
      other.poster == poster &&
      other.placeholder == placeholder;

  @override
  int get hashCode =>
      Object.hash(rawSrc, type, width, height, aspectRatio, poster, placeholder);
}

/// Open Graph link preview card attached to a post.
@immutable
class PostLinkPreview {
  const PostLinkPreview({
    required this.url,
    required this.title,
    this.site,
    this.description,
    this.image,
  });

  factory PostLinkPreview.fromJson(Object? value) {
    final map = JsonReader.map(value, 'linkPreview');
    return PostLinkPreview(
      url: JsonReader.stringOrNull(map, 'url') ?? '',
      title: JsonReader.stringOrNull(map, 'title') ?? '',
      site: JsonReader.stringOrNull(map, 'site') ?? JsonReader.stringOrNull(map, 'siteName'),
      description: JsonReader.stringOrNull(map, 'description'),
      image: JsonReader.stringOrNull(map, 'image'),
    );
  }

  final String url;
  final String title;
  final String? site;
  final String? description;
  final String? image;

  String? get siteName => site;

  Map<String, Object?> toJson() => {
        'url': url,
        'title': title,
        if (site != null) 'site': site,
        if (description != null) 'description': description,
        if (image != null) 'image': image,
      };

  @override
  bool operator ==(Object other) =>
      other is PostLinkPreview &&
      other.url == url &&
      other.title == title &&
      other.site == site &&
      other.description == description &&
      other.image == image;

  @override
  int get hashCode => Object.hash(url, title, site, description, image);
}

/// One option in a post's poll (`pollView.js`).
@immutable
class PollOption {
  const PollOption({
    required this.id,
    required this.text,
    this.votes = 0,
  });

  factory PollOption.fromJson(Object? value, {int index = 0, int? overrideVotes}) {
    if (value is String || value is num) {
      return PollOption(
        id: 'opt-$index',
        text: '$value',
        votes: overrideVotes ?? 0,
      );
    }
    final map = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final id = JsonReader.stringOrNull(map, 'id') ??
        (map['id'] is num ? '${map['id']}' : 'opt-$index');
    final text = JsonReader.stringOrNull(map, 'text') ??
        JsonReader.stringOrNull(map, 'label') ??
        JsonReader.stringOrNull(map, 'title') ??
        '';
    final countMap = JsonReader.mapOrNull(map['_count']);
    final rawVotes = overrideVotes ??
        JsonReader.numOrNull(map, 'votes')?.toInt() ??
        JsonReader.numOrNull(map, 'voteCount')?.toInt() ??
        JsonReader.numOrNull(countMap ?? const {}, 'votes')?.toInt() ??
        0;
    return PollOption(
      id: id,
      text: text,
      votes: rawVotes > 0 ? rawVotes : 0,
    );
  }

  final String id;
  final String text;
  final int votes;

  int get votesCount => votes;

  PollOption copyWith({String? id, String? text, int? votes}) => PollOption(
        id: id ?? this.id,
        text: text ?? this.text,
        votes: votes ?? this.votes,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'text': text,
        'votes': votes,
      };

  @override
  bool operator ==(Object other) =>
      other is PollOption && other.id == id && other.text == text && other.votes == votes;

  @override
  int get hashCode => Object.hash(id, text, votes);
}

/// A post's poll (`pollView.js`, `PollCard.jsx`, `useVotePoll.js`).
@immutable
class PostPoll {
  const PostPoll({
    required this.options,
    this.question = '',
    this.totalVotes = 0,
    this.userVotedOptionId,
    this.votedOptionIndex,
    this.myVotes = const <int>[],
    this.selectedUsers = const <String, List<int>>{},
  });

  factory PostPoll.fromJson(Object? value) {
    final map = JsonReader.map(value, 'poll');
    final rawOptions = map['options'];
    final parallelVotes = map['votes'] is List ? map['votes'] as List<Object?> : null;
    final options = <PollOption>[];
    if (rawOptions is List) {
      for (var i = 0; i < rawOptions.length; i++) {
        final parallel = parallelVotes != null && i < parallelVotes.length
            ? (parallelVotes[i] is num ? (parallelVotes[i]! as num).toInt() : null)
            : null;
        final opt = PollOption.fromJson(rawOptions[i], index: i, overrideVotes: parallel);
        if (opt.text.isNotEmpty) options.add(opt);
      }
    }
    final summed = options.fold<int>(0, (acc, o) => acc + o.votes);
    final declaredTotal = JsonReader.numOrNull(map, 'totalVotes')?.toInt();
    final totalVotes = declaredTotal != null && declaredTotal >= 0 ? declaredTotal : summed;
    final myVotes = <int>[
      if (map['myVotes'] case final List<Object?> list)
        for (final item in list)
          if (item is num) item.toInt(),
    ];
    final selectedUsers = <String, List<int>>{};
    final rawSelected = JsonReader.mapOrNull(map['selectedUsers']);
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
      question: JsonReader.stringOrNull(map, 'question') ?? '',
      options: List.unmodifiable(options),
      totalVotes: totalVotes,
      userVotedOptionId: JsonReader.stringOrNull(map, 'userVotedOptionId'),
      votedOptionIndex: JsonReader.numOrNull(map, 'votedOptionIndex')?.toInt(),
      myVotes: List.unmodifiable(myVotes),
      selectedUsers: Map.unmodifiable(selectedUsers),
    );
  }

  final String question;
  final List<PollOption> options;
  final int totalVotes;
  final String? userVotedOptionId;
  final int? votedOptionIndex;
  final List<int> myVotes;
  final Map<String, List<int>> selectedUsers;

  /// Where the viewer's vote is in [options], or `-1` when not voted (`votedOptionIndex` in `pollView.js`).
  int votedIndexFor(String? viewerId) {
    if (userVotedOptionId != null && userVotedOptionId!.isNotEmpty) {
      final byId = options.indexWhere((o) => o.id == userVotedOptionId);
      if (byId >= 0) return byId;
    }
    final mine = (viewerId != null ? selectedUsers[viewerId] : null) ??
        (myVotes.isNotEmpty ? myVotes : null);
    if (mine != null && mine.isNotEmpty) {
      final idx = mine.first;
      if (idx >= 0 && idx < options.length) return idx;
    }
    final idx = votedOptionIndex;
    if (idx != null && idx >= 0 && idx < options.length) return idx;
    return -1;
  }

  bool hasVoted(String? viewerId) => votedIndexFor(viewerId) >= 0;

  /// Largest-remainder whole-number percentages summing to 100 (`pollPercentages` in `pollView.js`).
  List<int> get percentages => computePercentages([for (final o in options) o.votes]);

  static List<int> computePercentages(List<int> votes) {
    final counts = [for (final v in votes) v > 0 ? v : 0];
    final total = counts.fold<int>(0, (a, b) => a + b);
    if (total == 0) return List<int>.filled(counts.length, 0);
    final exact = [for (final v in counts) (v / total) * 100.0];
    final floors = [for (final x in exact) x.floor()];
    var left = 100 - floors.fold<int>(0, (a, b) => a + b);
    final byRemainder = [
      for (var i = 0; i < exact.length; i++) (i: i, r: exact[i] - floors[i]),
    ]..sort((a, b) {
        final cmp = b.r.compareTo(a.r);
        return cmp != 0 ? cmp : a.i.compareTo(b.i);
      });
    for (final entry in byRemainder) {
      if (left <= 0) break;
      floors[entry.i] += 1;
      left -= 1;
    }
    return floors;
  }

  /// Optimistic vote (`withOptimisticVote` in `useVotePoll.js`).
  PostPoll withOptimisticVote(String optionId, String? viewerId) {
    if (hasVoted(viewerId)) return this;
    final index = options.indexWhere((o) => o.id == optionId);
    if (index < 0) return this;
    final nextMyVotes = <int>[index];
    final nextSelected = <String, List<int>>{
      ...selectedUsers,
      if (viewerId != null && viewerId.isNotEmpty) viewerId: nextMyVotes,
    };
    return PostPoll(
      question: question,
      options: List.unmodifiable([
        for (var i = 0; i < options.length; i++)
          if (i == index) options[i].copyWith(votes: options[i].votes + 1) else options[i],
      ]),
      totalVotes: totalVotes + 1,
      userVotedOptionId: optionId,
      votedOptionIndex: index,
      myVotes: List.unmodifiable(nextMyVotes),
      selectedUsers: Map.unmodifiable(nextSelected),
    );
  }

  /// Merges a server/realtime poll update while preserving this viewer's vote (`mergePollCounts` in `pollView.js`).
  PostPoll mergeCounts(PostPoll update, {String? viewerId, bool takeViewerVote = false}) {
    final votesById = {for (final o in update.options) o.id: o.votes};
    final mergedOptions = [
      for (final o in options)
        if (votesById.containsKey(o.id)) o.copyWith(votes: votesById[o.id]) else o,
    ];
    final nextMyVotes = takeViewerVote && update.myVotes.isNotEmpty ? update.myVotes : myVotes;
    return PostPoll(
      question: update.question.isNotEmpty ? update.question : question,
      options: List.unmodifiable(mergedOptions),
      totalVotes: update.totalVotes,
      userVotedOptionId: takeViewerVote
          ? (update.userVotedOptionId ?? userVotedOptionId)
          : userVotedOptionId,
      votedOptionIndex: takeViewerVote
          ? (update.votedOptionIndex ?? votedOptionIndex)
          : votedOptionIndex,
      myVotes: List.unmodifiable(nextMyVotes),
      selectedUsers: Map.unmodifiable({
        ...selectedUsers,
        if (viewerId != null && nextMyVotes.isNotEmpty) viewerId: nextMyVotes,
      }),
    );
  }

  Map<String, Object?> toJson() => {
        'question': question,
        'options': [for (final o in options) o.toJson()],
        'totalVotes': totalVotes,
        if (userVotedOptionId != null) 'userVotedOptionId': userVotedOptionId,
        if (votedOptionIndex != null) 'votedOptionIndex': votedOptionIndex,
        if (myVotes.isNotEmpty) 'myVotes': myVotes,
        if (selectedUsers.isNotEmpty) 'selectedUsers': selectedUsers,
      };

  @override
  bool operator ==(Object other) {
    if (other is! PostPoll) return false;
    if (other.totalVotes != totalVotes ||
        other.userVotedOptionId != userVotedOptionId ||
        other.votedOptionIndex != votedOptionIndex ||
        other.options.length != options.length) {
      return false;
    }
    for (var i = 0; i < options.length; i++) {
      if (other.options[i] != options[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(totalVotes, userVotedOptionId, votedOptionIndex, Object.hashAll(options));
}

/// A comment or reply on a post (`CommentNode.jsx`, `useAddComment.js`, `useDeleteComment.js`).
@immutable
class Comment {
  const Comment({
    required this.id,
    required this.postId,
    required this.authorId,
    required this.author,
    required this.text,
    this.parentId,
    this.mentions = const <PostMention>[],
    this.likeCount = 0,
    this.isLiked = false,
    this.isDeleted = false,
    this.canDelete,
    this.createdAt,
    this.time,
  });

  factory Comment.fromJson(Object? value, {String fallbackPostId = ''}) {
    final map = JsonReader.map(value, 'comment');
    final id = JsonReader.requireString(map, 'id');
    final postId = JsonReader.stringOrNull(map, 'postId') ?? fallbackPostId;
    final authorId = JsonReader.stringOrNull(map, 'authorId') ??
        JsonReader.stringOrNull(JsonReader.mapOrNull(map['author']) ?? const {}, 'id') ??
        '';
    final isDeleted = JsonReader.boolOr(map, 'isDeleted', false);
    final author = PostAuthor.fromJson(map['author'], fallbackId: authorId);
    final mentions = <PostMention>[
      if (map['mentions'] case final List<Object?> list)
        for (final item in list)
          if (JsonReader.mapOrNull(item) != null) PostMention.fromJson(item),
    ];
    final likeCount = JsonReader.numOrNull(map, 'likeCount')?.toInt() ??
        JsonReader.numOrNull(map, 'likesCount')?.toInt() ??
        JsonReader.numOrNull(map, 'likes')?.toInt() ??
        0;
    final isLiked = map['hasLiked'] is bool
        ? map['hasLiked']! as bool
        : map['isLiked'] is bool
            ? map['isLiked']! as bool
            : JsonReader.boolOr(map, 'isLikedByMe', false);
    return Comment(
      id: id,
      postId: postId,
      parentId: JsonReader.stringOrNull(map, 'parentId'),
      authorId: authorId,
      author: author,
      text: isDeleted ? '' : (JsonReader.stringOrNull(map, 'text') ?? ''),
      mentions: List.unmodifiable(mentions),
      likeCount: likeCount > 0 ? likeCount : 0,
      isLiked: isLiked,
      isDeleted: isDeleted,
      canDelete: map['canDelete'] is bool ? map['canDelete']! as bool : null,
      createdAt: JsonReader.stringOrNull(map, 'createdAt'),
      time: JsonReader.stringOrNull(map, 'time'),
    );
  }

  final String id;
  final String postId;
  final String? parentId;
  final String authorId;
  final PostAuthor author;
  final String text;
  final List<PostMention> mentions;
  final int likeCount;
  final bool isLiked;
  final bool isDeleted;
  final bool? canDelete;
  final String? createdAt;
  final String? time;

  String get content => text;
  int get likesCount => likeCount;

  bool canBeDeletedBy(String? viewerId) =>
      canDelete ?? (viewerId != null && viewerId.isNotEmpty && authorId == viewerId);

  Comment copyWith({
    String? id,
    String? postId,
    String? parentId,
    String? authorId,
    PostAuthor? author,
    String? text,
    List<PostMention>? mentions,
    int? likeCount,
    bool? isLiked,
    bool? isDeleted,
    bool? canDelete,
    String? createdAt,
    String? time,
  }) =>
      Comment(
        id: id ?? this.id,
        postId: postId ?? this.postId,
        parentId: parentId ?? this.parentId,
        authorId: authorId ?? this.authorId,
        author: author ?? this.author,
        text: text ?? this.text,
        mentions: mentions ?? this.mentions,
        likeCount: likeCount ?? this.likeCount,
        isLiked: isLiked ?? this.isLiked,
        isDeleted: isDeleted ?? this.isDeleted,
        canDelete: canDelete ?? this.canDelete,
        createdAt: createdAt ?? this.createdAt,
        time: time ?? this.time,
      );

  /// Scrubs private fields when deleted while replies still hang off it (`useDeleteComment.js`).
  Comment asScrubbedDeleted() => Comment(
        id: id,
        postId: postId,
        parentId: parentId,
        authorId: '',
        author: const PostAuthor(id: '', username: 'deleted', displayName: 'Deleted'),
        text: '',
        isDeleted: true,
        createdAt: createdAt,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'postId': postId,
        if (parentId != null) 'parentId': parentId,
        'authorId': authorId,
        'author': author.toJson(),
        'text': text,
        if (mentions.isNotEmpty) 'mentions': [for (final m in mentions) m.toJson()],
        'likeCount': likeCount,
        'likesCount': likeCount,
        'isLiked': isLiked,
        'hasLiked': isLiked,
        'isDeleted': isDeleted,
        if (canDelete != null) 'canDelete': canDelete,
        if (createdAt != null) 'createdAt': createdAt,
        if (time != null) 'time': time,
      };

  @override
  bool operator ==(Object other) =>
      other is Comment &&
      other.id == id &&
      other.postId == postId &&
      other.parentId == parentId &&
      other.authorId == authorId &&
      other.text == text &&
      other.likeCount == likeCount &&
      other.isLiked == isLiked &&
      other.isDeleted == isDeleted &&
      other.canDelete == canDelete;

  @override
  int get hashCode => Object.hash(
        id,
        postId,
        parentId,
        authorId,
        text,
        likeCount,
        isLiked,
        isDeleted,
        canDelete,
      );
}

/// Prunes deleted leaf comments to a fixed point (`applyOptimisticDelete` in `useDeleteComment.js`).
List<Comment> applyOptimisticCommentDelete(List<Comment> comments, String commentId) {
  var survivors = [
    for (final c in comments)
      if (c.id == commentId) c.asScrubbedDeleted() else c,
  ];
  for (;;) {
    final parentsWithChildren = {
      for (final c in survivors)
        if (c.parentId != null && c.parentId!.isNotEmpty) c.parentId!,
    };
    final next = [
      for (final c in survivors)
        if (!c.isDeleted || parentsWithChildren.contains(c.id)) c,
    ];
    if (next.length == survivors.length) return next;
    survivors = next;
  }
}

/// Page of comments returned by `GET /api/posts/:id/comments`.
@immutable
class CommentsPage {
  const CommentsPage({required this.comments, this.nextCursor});

  factory CommentsPage.fromJson(Object? value, {String postId = ''}) {
    if (value is List) {
      return CommentsPage(
        comments: List.unmodifiable([
          for (final item in value)
            if (JsonReader.mapOrNull(item) != null) Comment.fromJson(item, fallbackPostId: postId),
        ]),
      );
    }
    final map = JsonReader.map(value, 'commentsPage');
    final rawList = map['comments'] ?? map['items'];
    return CommentsPage(
      comments: List.unmodifiable([
        if (rawList is List)
          for (final item in rawList)
            if (JsonReader.mapOrNull(item) != null) Comment.fromJson(item, fallbackPostId: postId),
      ]),
      nextCursor: _nonEmpty(JsonReader.stringOrNull(map, 'nextCursor')),
    );
  }

  final List<Comment> comments;
  final String? nextCursor;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  static String? _nonEmpty(String? v) => v == null || v.isEmpty ? null : v;
}

/// A Meetifyy post (`Post.jsx`, `postCache.js`, `useLikePost.js`, `useSavePost.js`).
@immutable
class Post {
  const Post({
    required this.id,
    required this.authorId,
    required this.author,
    required this.text,
    this.communityId,
    this.community,
    this.mentions = const <PostMention>[],
    this.media = const <PostMediaItem>[],
    this.poll,
    this.linkPreview,
    this.likeCount = 0,
    this.commentCount = 0,
    this.isLiked = false,
    this.isBookmarked = false,
    this.canDelete,
    this.isDeleting = false,
    this.createdAt,
    this.updatedAt,
    this.time,
    this.comments,
    this.commentsNextCursor,
  });

  factory Post.fromJson(Object? value) {
    final map = JsonReader.map(value, 'post');
    final id = JsonReader.requireString(map, 'id');
    final authorMap = JsonReader.mapOrNull(map['author']);
    final authorId = JsonReader.stringOrNull(map, 'authorId') ??
        JsonReader.stringOrNull(authorMap ?? const {}, 'id') ??
        '';
    final author = PostAuthor.fromJson(authorMap, fallbackId: authorId);
    final communityMap = JsonReader.mapOrNull(map['community']);
    final community = communityMap != null && communityMap['id'] != null
        ? CommunitySummary.fromJson(communityMap)
        : null;
    final communityId = JsonReader.stringOrNull(map, 'communityId') ?? community?.id;
    final text = JsonReader.stringOrNull(map, 'text') ??
        JsonReader.stringOrNull(map, 'content') ??
        '';
    final mentions = <PostMention>[
      if (map['mentions'] case final List<Object?> list)
        for (final item in list)
          if (JsonReader.mapOrNull(item) != null) PostMention.fromJson(item),
    ];
    final media = _parseMedia(map);
    final poll = _parsePoll(map);
    final linkPreviewMap = JsonReader.mapOrNull(map['linkPreview']);
    final linkPreview = linkPreviewMap != null &&
            (JsonReader.stringOrNull(linkPreviewMap, 'url')?.isNotEmpty ?? false)
        ? PostLinkPreview.fromJson(linkPreviewMap)
        : null;
    final likeCount = _countOf(map['likeCount'] ?? map['likesCount'] ?? map['likes']);
    final commentCount =
        _countOf(map['commentCount'] ?? map['commentsCount'] ?? map['comments']);
    final isLiked = map['hasLiked'] is bool
        ? map['hasLiked']! as bool
        : map['isLiked'] is bool
            ? map['isLiked']! as bool
            : JsonReader.boolOr(map, 'isLikedByMe', false);
    final isBookmarked = map['hasBookmarked'] is bool
        ? map['hasBookmarked']! as bool
        : map['isBookmarked'] is bool
            ? map['isBookmarked']! as bool
            : JsonReader.boolOr(map, 'isSaved', false);
    final rawComments = map['comments'] ?? map['replies'];
    List<Comment>? comments;
    if (rawComments is List) {
      comments = List.unmodifiable([
        for (final item in rawComments)
          if (JsonReader.mapOrNull(item) != null) Comment.fromJson(item, fallbackPostId: id),
      ]);
    }
    return Post(
      id: id,
      authorId: authorId,
      author: author,
      communityId: communityId,
      community: community,
      text: text,
      mentions: List.unmodifiable(mentions),
      media: List.unmodifiable(media),
      poll: poll,
      linkPreview: linkPreview,
      likeCount: likeCount,
      commentCount: commentCount,
      isLiked: isLiked,
      isBookmarked: isBookmarked,
      canDelete: map['canDelete'] is bool ? map['canDelete']! as bool : null,
      isDeleting: JsonReader.boolOr(map, '__deleting', false),
      createdAt: JsonReader.stringOrNull(map, 'createdAt'),
      updatedAt: JsonReader.stringOrNull(map, 'updatedAt'),
      time: JsonReader.stringOrNull(map, 'time'),
      comments: comments,
      commentsNextCursor: _nonEmpty(JsonReader.stringOrNull(map, 'commentsNextCursor')),
    );
  }

  final String id;
  final String authorId;
  final PostAuthor author;
  final String? communityId;
  final CommunitySummary? community;
  final String text;
  final List<PostMention> mentions;
  final List<PostMediaItem> media;
  final PostPoll? poll;
  final PostLinkPreview? linkPreview;
  final int likeCount;
  final int commentCount;
  final bool isLiked;
  final bool isBookmarked;
  final bool? canDelete;
  final bool isDeleting;
  final String? createdAt;
  final String? updatedAt;
  final String? time;
  final List<Comment>? comments;
  final String? commentsNextCursor;

  String get content => text;
  int get likesCount => likeCount;
  int get commentsCount => commentCount;

  bool isOwnPost(String? viewerId) =>
      viewerId != null && viewerId.isNotEmpty && authorId == viewerId;

  bool canBeDeletedBy(String? viewerId) => canDelete ?? isOwnPost(viewerId);

  Post copyWith({
    String? id,
    String? authorId,
    PostAuthor? author,
    String? communityId,
    CommunitySummary? community,
    String? text,
    List<PostMention>? mentions,
    List<PostMediaItem>? media,
    PostPoll? poll,
    PostLinkPreview? linkPreview,
    int? likeCount,
    int? commentCount,
    bool? isLiked,
    bool? isBookmarked,
    bool? canDelete,
    bool? isDeleting,
    String? createdAt,
    String? updatedAt,
    String? time,
    List<Comment>? comments,
    String? commentsNextCursor,
    bool clearCommentsNextCursor = false,
  }) =>
      Post(
        id: id ?? this.id,
        authorId: authorId ?? this.authorId,
        author: author ?? this.author,
        communityId: communityId ?? this.communityId,
        community: community ?? this.community,
        text: text ?? this.text,
        mentions: mentions ?? this.mentions,
        media: media ?? this.media,
        poll: poll ?? this.poll,
        linkPreview: linkPreview ?? this.linkPreview,
        likeCount: likeCount ?? this.likeCount,
        commentCount: commentCount ?? this.commentCount,
        isLiked: isLiked ?? this.isLiked,
        isBookmarked: isBookmarked ?? this.isBookmarked,
        canDelete: canDelete ?? this.canDelete,
        isDeleting: isDeleting ?? this.isDeleting,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        time: time ?? this.time,
        comments: comments ?? this.comments,
        commentsNextCursor: clearCommentsNextCursor
            ? null
            : (commentsNextCursor ?? this.commentsNextCursor),
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'authorId': authorId,
        'author': author.toJson(),
        if (communityId != null) 'communityId': communityId,
        if (community != null) 'community': community!.toJson(),
        'text': text,
        if (mentions.isNotEmpty) 'mentions': [for (final m in mentions) m.toJson()],
        if (media.isNotEmpty) 'media': [for (final m in media) m.toJson()],
        if (poll != null) 'poll': poll!.toJson(),
        if (linkPreview != null) 'linkPreview': linkPreview!.toJson(),
        'likeCount': likeCount,
        'likesCount': likeCount,
        'commentCount': commentCount,
        'commentsCount': commentCount,
        'isLiked': isLiked,
        'hasLiked': isLiked,
        'isBookmarked': isBookmarked,
        'hasBookmarked': isBookmarked,
        if (canDelete != null) 'canDelete': canDelete,
        if (isDeleting) '__deleting': true,
        if (createdAt != null) 'createdAt': createdAt,
        if (updatedAt != null) 'updatedAt': updatedAt,
        if (time != null) 'time': time,
      };

  static List<PostMediaItem> _parseMedia(Map<String, Object?> map) {
    final rawMedia = map['media'];
    if (rawMedia is List && rawMedia.isNotEmpty) {
      return [
        for (final item in rawMedia)
          if (item != null) PostMediaItem.fromJson(item),
      ].where((m) => m.rawSrc.isNotEmpty).toList();
    }
    if (rawMedia is Map) {
      final item = PostMediaItem.fromJson(rawMedia);
      return item.rawSrc.isNotEmpty ? [item] : const [];
    }
    final rawImages = map['images'];
    if (rawImages is List && rawImages.isNotEmpty) {
      return [
        for (final img in rawImages)
          if (img != null) PostMediaItem.fromJson(img),
      ].where((m) => m.rawSrc.isNotEmpty).toList();
    }
    final single = JsonReader.stringOrNull(map, 'mediaUrl') ??
        JsonReader.stringOrNull(map, 'mediaKey') ??
        JsonReader.stringOrNull(map, 'image');
    if (single != null && single.isNotEmpty) {
      return [
        PostMediaItem.fromJson({
          'url': single,
          'type': JsonReader.stringOrNull(map, 'mediaType') ?? 'image',
        }),
      ];
    }
    return const [];
  }

  static PostPoll? _parsePoll(Map<String, Object?> map) {
    final pollMap = JsonReader.mapOrNull(map['poll']);
    if (pollMap != null) {
      final parsed = PostPoll.fromJson(pollMap);
      return parsed.options.isNotEmpty ? parsed : null;
    }
    if (map['pollOptions'] case final List<Object?> rawOptions when rawOptions.isNotEmpty) {
      final parsed = PostPoll.fromJson({
        'question': map['pollQuestion'] ?? '',
        'options': rawOptions,
      });
      return parsed.options.isNotEmpty ? parsed : null;
    }
    return null;
  }

  static int _countOf(Object? value) {
    if (value is num) return value > 0 ? value.toInt() : 0;
    if (value is String) {
      final n = int.tryParse(value);
      return n != null && n > 0 ? n : 0;
    }
    return 0;
  }

  static String? _nonEmpty(String? v) => v == null || v.isEmpty ? null : v;
}

/// Cursor-paged feed or bookmarks response (`GET /api/posts/feed`, `GET /api/posts/bookmarks`).
@immutable
class FeedPage {
  const FeedPage({required this.posts, this.nextCursor});

  factory FeedPage.fromJson(Object? value) {
    if (value is List) {
      return FeedPage(
        posts: List.unmodifiable([
          for (final item in value)
            if (JsonReader.mapOrNull(item) != null) Post.fromJson(item),
        ]),
      );
    }
    final map = JsonReader.map(value, 'feedPage');
    final rawList = map['posts'] ?? map['items'];
    final posts = <Post>[];
    if (rawList is List) {
      final seen = <String>{};
      for (final item in rawList) {
        if (JsonReader.mapOrNull(item) == null) continue;
        final post = Post.fromJson(item);
        if (seen.add(post.id)) posts.add(post);
      }
    }
    final cursor = JsonReader.stringOrNull(map, 'nextCursor');
    return FeedPage(
      posts: List.unmodifiable(posts),
      nextCursor: cursor != null && cursor.isNotEmpty ? cursor : null,
    );
  }

  final List<Post> posts;
  final String? nextCursor;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;
}

/// Server response to a like/unlike mutation (`likeSync.js`).
@immutable
class LikeResult {
  const LikeResult({this.liked, this.likeCount, this.version});

  factory LikeResult.fromJson(Object? value) {
    final map = JsonReader.mapOrNull(value);
    if (map == null) return const LikeResult();
    final liked = map['liked'] is bool
        ? map['liked']! as bool
        : map['isLiked'] is bool
            ? map['isLiked']! as bool
            : null;
    return LikeResult(
      liked: liked,
      likeCount: JsonReader.numOrNull(map, 'likeCount')?.toInt(),
      version: JsonReader.numOrNull(map, 'version')?.toInt(),
    );
  }

  final bool? liked;
  final int? likeCount;
  final int? version;
}

/// Public unauthenticated projection of a shared post (`GET /api/share/post/:id`, `PublicPostPage.jsx`).
@immutable
class PublicSharedPost {
  const PublicSharedPost({
    required this.id,
    required this.authorUsername,
    required this.authorDisplayName,
    this.authorAvatarUrl,
    this.communityName,
    this.text = '',
    this.gallery = const <({String url, int? width, int? height})>[],
    this.imageCount = 0,
    this.videoCount = 0,
    this.isPoll = false,
    this.pollOptions = const <String>[],
    this.pollOptionCount = 0,
  });

  factory PublicSharedPost.fromResponse(Object? value) {
    final root = JsonReader.map(value, 'publicPostResponse');
    final postMap = JsonReader.mapOrNull(root['post']) ?? root;
    final authorMap = JsonReader.mapOrNull(postMap['author']) ?? const <String, Object?>{};
    final username = JsonReader.stringOrNull(authorMap, 'username') ?? 'user';
    final displayName = JsonReader.stringOrNull(authorMap, 'displayName') ?? username;
    final rawGallery = postMap['gallery'];
    final gallery = <({String url, int? width, int? height})>[];
    if (rawGallery is List) {
      for (final item in rawGallery) {
        final m = JsonReader.mapOrNull(item);
        final url = m != null ? JsonReader.stringOrNull(m, 'url') : null;
        if (url != null && url.isNotEmpty) {
          gallery.add((
            url: url,
            width: JsonReader.numOrNull(m!, 'width')?.toInt(),
            height: JsonReader.numOrNull(m, 'height')?.toInt(),
          ));
        }
      }
    }
    final rawPollOptions = postMap['pollOptions'];
    final pollOptions = <String>[
      if (rawPollOptions is List)
        for (final opt in rawPollOptions)
          if (opt is String && opt.isNotEmpty) opt,
    ];
    return PublicSharedPost(
      id: JsonReader.stringOrNull(postMap, 'id') ?? '',
      authorUsername: username,
      authorDisplayName: displayName,
      authorAvatarUrl: JsonReader.stringOrNull(authorMap, 'avatarUrl') ??
          JsonReader.stringOrNull(authorMap, 'avatar'),
      communityName: JsonReader.stringOrNull(postMap, 'communityName'),
      text: JsonReader.stringOrNull(postMap, 'text') ?? '',
      gallery: List.unmodifiable(gallery),
      imageCount: JsonReader.intOr(postMap, 'imageCount', gallery.length),
      videoCount: JsonReader.intOr(postMap, 'videoCount', 0),
      isPoll: JsonReader.boolOr(postMap, 'isPoll', pollOptions.isNotEmpty),
      pollOptions: List.unmodifiable(pollOptions),
      pollOptionCount: JsonReader.intOr(postMap, 'pollOptionCount', pollOptions.length),
    );
  }

  final String id;
  final String authorUsername;
  final String authorDisplayName;
  final String? authorAvatarUrl;
  final String? communityName;
  final String text;
  final List<({String url, int? width, int? height})> gallery;
  final int imageCount;
  final int videoCount;
  final bool isPoll;
  final List<String> pollOptions;
  final int pollOptionCount;

  String get shownAuthorName =>
      authorDisplayName.isNotEmpty ? authorDisplayName : authorUsername;
}
