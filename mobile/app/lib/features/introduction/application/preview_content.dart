import 'package:meetifyy_api/meetifyy_api.dart';

import 'preview_media.dart';

/// Representative content for the previews, the same as the website's
/// (`previewData.js`). The widgets that draw it are the app's own; only the
/// people, posts and events are made up.
class PreviewContent {
  PreviewContent() : _now = DateTime.now();

  final DateTime _now;

  static const String me = 'intro-me';

  static Map<String, Object?> _person(String id, String username, String name, String course, int year) => {
        'id': 'intro-$id',
        'username': username,
        'displayName': name,
        'avatar': '${introductionAssets}avatar-$id.webp',
        'course': course,
        'passingYear': year,
      };

  static final _aarav = _person('aarav', 'aarav.m', 'Aarav Mehta', 'B.Tech', 2028);
  static final _sana = _person('sana', 'sana_iq', 'Sana Iqbal', 'B.Des', 2027);
  static final _kabir = _person('kabir', 'kabir.rao', 'Kabir Rao', 'BBA', 2029);
  static final _meera = _person('meera', 'meera', 'Meera Joshi', 'B.Tech', 2028);
  static final _zoya = _person('zoya', 'zoya.k', 'Zoya Khan', 'BA', 2027);

  String _minutesAgo(int minutes) => _now.subtract(Duration(minutes: minutes)).toUtc().toIso8601String();

  Post _post(String id, Map<String, Object?> author, int minutes, Map<String, Object?> rest) => Post.fromJson({
        'id': 'intro-post-$id',
        'authorId': author['id'],
        'author': author,
        'createdAt': _minutesAgo(minutes),
        'canDelete': false,
        ...rest,
      });

  late final Post lawnPost = _post('lawn', _meera, 12, {
    'text': 'Last class got cancelled. You know where to find us.',
    'media': [
      {'type': 'image', 'url': '${introductionAssets}photo-lawn.webp', 'width': 640, 'height': 400},
    ],
    'likesCount': 48,
    'commentsCount': 9,
  });

  late final Post libraryPost = _post('library', _kabir, 34, {
    'text': 'Library is open till midnight this week.',
    'likesCount': 31,
    'commentsCount': 4,
  });

  late final Post pollPost = _post('poll', _zoya, 26, {
    'text': 'Where are we going after the last exam?',
    'poll': {
      'options': [
        {'id': 'hills', 'text': 'The hills', 'votes': 62},
        {'id': 'beach', 'text': 'The beach', 'votes': 41},
        {'id': 'sleep', 'text': 'Straight to bed', 'votes': 27},
      ],
      'totalVotes': 130,
      'userVotedOptionId': 'hills',
    },
    'likesCount': 22,
    'commentsCount': 14,
  });

  late final List<DirectoryUser> people = [
    for (final p in [_aarav, _zoya, _kabir]) DirectoryUser.fromJson(p),
  ];

  ({String? avatar, String name}) get matchedYou => (avatar: '${_aarav['avatar']}', name: 'Aarav');
  ({String? avatar, String name}) get matchedThem => (avatar: '${_sana['avatar']}', name: 'Sana');

  late final List<ChatMessage> chat = [
    ChatMessage.fromJson({
      'id': 'intro-m1',
      'conversationId': 'intro-chat',
      'senderId': _sana['id'],
      'senderName': 'Sana',
      'status': 'read',
      'createdAt': _minutesAgo(3),
      'text': 'Hey! Coffee near the library?',
    }),
    ChatMessage.fromJson({
      'id': 'intro-m2',
      'conversationId': 'intro-chat',
      'senderId': me,
      'from': 'me',
      'status': 'read',
      'createdAt': _minutesAgo(2),
      'text': 'On my way',
    }),
  ];

  late final List<ChatMessage> greetings = [
    for (final (id, author, text) in [
      ('g1', _kabir, 'Hey, you made it!'),
      ('g2', _zoya, 'We saved you a seat.'),
    ])
      ChatMessage.fromJson({
        'id': 'intro-$id',
        'conversationId': 'intro-chat',
        'senderId': author['id'],
        'senderName': author['displayName'],
        'status': 'read',
        'createdAt': _minutesAgo(1),
        'text': text,
      }),
  ];

  late final List<CommunitySummary> communities = [
    for (final (id, name, description, color) in const [
      ('music', 'Music Club', 'Jam sessions every Friday', '#2563EB'),
      ('code', 'Code Circle', 'Build things together', '#0F766E'),
    ])
      CommunitySummary.fromJson({
        'id': 'intro-$id',
        'name': name,
        'description': description,
        'avatar': '${introductionAssets}cover-$id.webp',
        'color': color,
      }),
  ];

  CampusEvent _event(String id, String title, String host, String venue, int days) {
    final start = DateTime(_now.year, _now.month, _now.day + days, 17);
    return CampusEvent(
      id: 'intro-$id',
      title: title,
      hostedBy: host,
      venue: venue,
      startTime: start,
      endTime: start.add(const Duration(hours: 3)),
      posterUrl: '${introductionAssets}poster-$id.webp',
    );
  }

  late final List<CampusEvent> events = [
    _event('concert', 'Campus Night Live', 'Music Club', 'Open Air Theatre', 4),
    _event('holi', 'Colours on the Lawn', 'Student Council', 'Central Lawn', 9),
    _event('cricket', 'Inter-Hostel Cricket', 'Sports Club', 'Main Ground', 12),
  ];
}
