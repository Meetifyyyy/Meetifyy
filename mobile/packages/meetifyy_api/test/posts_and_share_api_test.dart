import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MeetifyyApi api;

  setUp(() {
    adapter = FakeAdapter((o) => jsonResponse(404, {}));
    api = MeetifyyApi(
      ApiClient(
        config: ApiConfig(
          baseUrl: Uri.parse('https://api.example.test'),
          userAgent: 'Meetifyy/2.0.0 (Android)',
          idempotencyKeys: true,
        ),
        credentials: MemoryCredentials(tokens('a1')),
        adapter: adapter,
        clock: () => epoch,
      ),
      clock: () => epoch,
    );
  });

  test('getFeed decodes posts, media, poll, linkPreview, community and deduplicates by id', () async {
    adapter.handler = (o) => jsonResponse(200, {
          'posts': [
            {
              'id': 'p1',
              'authorId': 'u1',
              'author': {
                'id': 'u1',
                'username': 'meera.s',
                'displayName': 'Meera Sharma',
                'avatarUrl': 'avatars/meera.webp',
                'isCampusRep': true,
                'college': {'shortName': 'NIT-N'},
              },
              'community': {'id': 'c1', 'name': 'Design Guild', 'color': '#db2777'},
              'text': 'Hello #campuslife',
              'mentions': [
                {'userId': 'u2', 'username': 'kabir', 'start': 0, 'end': 6},
              ],
              'media': [
                {
                  'url': 'posts/img1.webp',
                  'type': 'image',
                  'width': 1080,
                  'height': 1350,
                  'placeholder': 'data:image/webp;base64,UklGRg==',
                },
                {
                  'url': 'posts/vid.mp4',
                  'type': 'video',
                  'poster': 'posts/vid_thumb.webp',
                },
              ],
              'linkPreview': {
                'url': 'https://meetifyy.app/about',
                'site': 'MEETIFYY.APP',
                'title': 'About Meetifyy',
                'description': 'Campus network.',
              },
              'poll': {
                'question': 'Best slot?',
                'totalVotes': 3,
                'userVotedOptionId': 'opt-2',
                'options': [
                  {'id': 'opt-1', 'text': '7 AM', 'votes': 1},
                  {'id': 'opt-2', 'text': '8 AM', 'votes': 1},
                  {'id': 'opt-3', 'text': '9 AM', 'votes': 1},
                ],
              },
              'likesCount': 12,
              'commentsCount': 4,
              'isLiked': true,
              'hasBookmarked': true,
              'canDelete': false,
              'createdAt': '2026-11-22T00:00:00.000Z',
            },
            // Duplicate id in the same page is dropped.
            {'id': 'p1', 'text': 'Duplicate'},
          ],
          'nextCursor': 'cur-2',
        });

    final page = await api.posts.getFeed(limit: 20, cursor: 'cur-1');
    expect(adapter.requests.single.path, '/api/posts/feed');
    expect(adapter.requests.single.queryParameters, {'limit': '20', 'cursor': 'cur-1'});
    expect(page.nextCursor, 'cur-2');
    expect(page.posts, hasLength(1));

    final p = page.posts.single;
    expect(p.id, 'p1');
    expect(p.author.displayName, 'Meera Sharma');
    expect(p.author.avatar, 'avatars/meera.webp');
    expect(p.author.isCampusRep, isTrue);
    expect(p.author.collegeName, 'NIT-N');
    expect(p.community?.name, 'Design Guild');
    expect(p.media, hasLength(2));
    expect(p.media[0].isVideo, isFalse);
    expect(p.media[0].declaredAspect, closeTo(1080 / 1350, 0.0001));
    expect(p.media[0].placeholder, 'data:image/webp;base64,UklGRg==');
    expect(p.media[1].isVideo, isTrue);
    expect(p.media[1].poster, 'posts/vid_thumb.webp');
    expect(p.linkPreview?.title, 'About Meetifyy');
    expect(p.likeCount, 12);
    expect(p.commentCount, 4);
    expect(p.isLiked, isTrue);
    expect(p.isBookmarked, isTrue);

    final poll = p.poll!;
    expect(poll.votedIndexFor('u-me'), 1);
    expect(poll.hasVoted('u-me'), isTrue);
    // Largest-remainder percentages: three equal options read 34 / 33 / 33.
    expect(poll.percentages, [34, 33, 33]);
  });

  test('poll optimistic vote and server count merge preserve viewer choice', () {
    final initial = PostPoll.fromJson({
      'question': 'Pick one',
      'totalVotes': 2,
      'options': [
        {'id': 'a', 'text': 'A', 'votes': 2},
        {'id': 'b', 'text': 'B', 'votes': 0},
      ],
    });
    expect(initial.hasVoted('u-me'), isFalse);

    final voted = initial.withOptimisticVote('b', 'u-me');
    expect(voted.hasVoted('u-me'), isTrue);
    expect(voted.votedIndexFor('u-me'), 1);
    expect(voted.totalVotes, 3);
    expect(voted.options[1].votes, 1);

    // Remote broadcast from another voter updates counts without overwriting our choice.
    final remote = PostPoll.fromJson({
      'totalVotes': 4,
      'userVotedOptionId': 'a',
      'options': [
        {'id': 'a', 'text': 'A', 'votes': 3},
        {'id': 'b', 'text': 'B', 'votes': 1},
      ],
    });
    final merged = voted.mergeCounts(remote);
    expect(merged.totalVotes, 4);
    expect(merged.options[0].votes, 3);
    expect(merged.votedIndexFor('u-me'), 1);
  });

  test('createPost, deletePost (12s timeout), like, bookmark and vote', () async {
    adapter.handler = (o) {
      if (o.method == 'POST' && o.path == '/api/posts') {
        return jsonResponse(201, {
          'id': 'p-new',
          'authorId': 'u-me',
          'author': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav'},
          'text': 'Created post',
        });
      }
      if (o.method == 'DELETE' && o.path == '/api/posts/p-new') {
        return jsonResponse(200, {'deleted': true});
      }
      if (o.method == 'POST' && o.path == '/api/posts/p-new/like') {
        return jsonResponse(200, {'liked': true, 'likeCount': 7, 'version': 4});
      }
      if (o.method == 'POST' && o.path == '/api/posts/p-new/vote') {
        return jsonResponse(200, {
          'poll': {
            'totalVotes': 1,
            'userVotedOptionId': 'opt-1',
            'options': [
              {'id': 'opt-1', 'text': 'Yes', 'votes': 1},
              {'id': 'opt-2', 'text': 'No', 'votes': 0},
            ],
          },
        });
      }
      return jsonResponse(200, {});
    };

    final created = await api.posts.createPost(
      text: 'Created post',
      mediaKeys: ['posts/k1.webp'],
      poll: (question: 'Created post', options: ['Yes', 'No']),
    );
    expect(created.id, 'p-new');
    expect(adapter.requests.first.headers['Idempotency-Key'], isNotEmpty);

    final likeRes = await api.posts.likePost('p-new');
    expect(likeRes.liked, isTrue);
    expect(likeRes.likeCount, 7);
    expect(likeRes.version, 4);

    final pollRes = await api.posts.voteInPoll('p-new', optionId: 'opt-1');
    expect(pollRes?.totalVotes, 1);
    expect(pollRes?.userVotedOptionId, 'opt-1');

    await api.posts.deletePost('p-new');
    final deleteReq = adapter.requests.last;
    expect(deleteReq.method, 'DELETE');
    expect(deleteReq.receiveTimeout, const Duration(seconds: 12));
  });

  test('comments decode, optimistic delete prunes leaves and keeps non-leaf placeholders', () {
    final comments = [
      Comment.fromJson({'id': 'c1', 'postId': 'p1', 'text': 'Root 1', 'author': {'id': 'u1', 'username': 'a'}}),
      Comment.fromJson({'id': 'c2', 'postId': 'p1', 'parentId': 'c1', 'text': 'Reply', 'author': {'id': 'u2', 'username': 'b'}}),
      Comment.fromJson({'id': 'c3', 'postId': 'p1', 'text': 'Leaf root', 'author': {'id': 'u3', 'username': 'c'}}),
    ];

    // Deleting leaf root c3 removes it outright.
    final afterLeaf = applyOptimisticCommentDelete(comments, 'c3');
    expect(afterLeaf.map((c) => c.id), ['c1', 'c2']);

    // Deleting c1 while c2 hangs off it leaves a scrubbed placeholder for c1.
    final afterRootWithChild = applyOptimisticCommentDelete(afterLeaf, 'c1');
    expect(afterRootWithChild, hasLength(2));
    expect(afterRootWithChild.first.id, 'c1');
    expect(afterRootWithChild.first.isDeleted, isTrue);
    expect(afterRootWithChild.first.text, isEmpty);

    // Deleting c2 now turns c1 into a deleted leaf, so both are pruned.
    final afterReply = applyOptimisticCommentDelete(afterRootWithChild, 'c2');
    expect(afterReply, isEmpty);
  });

  test('ShareApi, ReportsApi and UsersApi.searchMentions send expected requests', () async {
    adapter.handler = (o) {
      if (o.path == '/api/share/post/p1') {
        return jsonResponse(200, {
          'available': true,
          'post': {
            'id': 'p1',
            'text': 'Public post text',
            'author': {'username': 'meera.s', 'displayName': 'Meera Sharma'},
            'communityName': 'Design Guild',
            'gallery': [
              {'url': 'posts/1.webp', 'width': 800, 'height': 600},
            ],
            'imageCount': 2,
            'videoCount': 1,
            'isPoll': true,
            'pollOptions': ['Option A', 'Option B'],
            'pollOptionCount': 3,
          },
        });
      }
      if (o.path == '/api/users/mention-search') {
        return jsonResponse(200, [
          {'id': 'u1', 'username': 'meera.s', 'displayName': 'Meera Sharma', 'mutualCount': 3},
        ]);
      }
      if (o.path == '/api/reports') {
        return jsonResponse(201, {'id': 'rep-1'});
      }
      return jsonResponse(404, {});
    };

    final pub = await api.share.getPublicPost('p1');
    expect(pub.id, 'p1');
    expect(pub.shownAuthorName, 'Meera Sharma');
    expect(pub.communityName, 'Design Guild');
    expect(pub.gallery.single.url, 'posts/1.webp');
    expect(pub.imageCount, 2);
    expect(pub.videoCount, 1);
    expect(pub.isPoll, isTrue);
    expect(pub.pollOptions, ['Option A', 'Option B']);
    // Public request carries no Authorization header.
    expect(adapter.requests.first.headers['Authorization'], isNull);

    final mentions = await api.users.searchMentions(query: 'mee', communityId: 'c1');
    expect(mentions.single.username, 'meera.s');
    expect(mentions.single.mutualCount, 3);

    await api.reports.createReport(
      targetType: 'POST',
      targetId: 'p1',
      reason: 'SPAM',
      description: 'Duplicate spam',
      metadata: {'reportedFrom': 'feed'},
    );
    expect(adapter.requests.last.path, '/api/reports');
  });
}
