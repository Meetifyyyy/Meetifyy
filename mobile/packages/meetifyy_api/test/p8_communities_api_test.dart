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

  test('explore, recommendations, and campus pass expected queries & normalise',
      () async {
    adapter.handler = (o) {
      if (o.path == '/api/communities') {
        return jsonResponse(200, [
          {
            'id': 'c1',
            'name': 'Photography Club',
            'avatarKey': 'community-icons/photo.webp',
            'coverKey': 'community-covers/banner.webp',
            'isPrivate': true,
            'isJoined': false,
            'hasPendingRequest': true,
            'memberCount': 18,
          },
        ]);
      }
      if (o.path == '/api/communities/recommendations') {
        return jsonResponse(200, [
          {
            'id': 'c2',
            'name': 'Designers',
            'isJoined': false,
            'reason': 'friends_joined',
            'friendCount': 3,
            'friendSampleName': 'Priya',
          },
        ]);
      }
      if (o.path == '/api/communities/campus') {
        return jsonResponse(200, [
          {
            'id': 'c3',
            'name': 'IIT Hostel 4',
            'isCampusCommunity': true,
            'isJoined': true,
          },
        ]);
      }
      return jsonResponse(404, {});
    };

    final explore = await api.communities.explore(
      limit: 30,
      offset: 30,
      search: 'photo',
      visibility: 'private',
    );
    expect(adapter.requests.first.queryParameters, {
      'limit': '30',
      'offset': '30',
      'search': 'photo',
      'visibility': 'private',
    });
    expect(explore.single.avatar, 'community-icons/photo.webp');
    expect(explore.single.coverImage, 'community-covers/banner.webp');
    expect(explore.single.isPrivate, isTrue);
    expect(explore.single.isJoined, isFalse);
    expect(explore.single.hasPendingRequest, isTrue);
    expect(explore.single.memberCount, 18);

    final recs = await api.communities.recommendations(limit: 20);
    expect(recs.single.reason, 'friends_joined');
    expect(recs.single.friendCount, 3);
    expect(recs.single.friendSampleName, 'Priya');

    final campus = await api.communities.campus(search: 'hostel');
    expect(campus.single.isCampusCommunity, isTrue);
  });

  test('getById, create with explicit Idempotency-Key, and update mergePatch work',
      () async {
    adapter.handler = (o) {
      if (o.method == 'POST' && o.path == '/api/communities') {
        return jsonResponse(200, {
          'id': 'c-new',
          'name': 'Chess',
          'ownerId': 'u-me',
          'isPrivate': false,
          'members': [
            {
              'userId': 'u-me',
              'communityId': 'c-new',
              'role': 'OWNER',
              'user': {
                'id': 'u-me',
                'username': 'aarav',
                'displayName': 'Aarav',
              },
            },
          ],
          '_count': {'members': 1, 'posts': 0},
        });
      }
      if (o.method == 'GET' && o.path == '/api/communities/c-new') {
        return jsonResponse(200, {
          'id': 'c-new',
          'name': 'Chess',
          'ownerId': 'u-me',
          'isJoined': true,
          'userRole': 'OWNER',
          'canViewPosts': true,
          'members': [
            {
              'userId': 'u-me',
              'communityId': 'c-new',
              'role': 'OWNER',
              'user': {
                'id': 'u-me',
                'username': 'aarav',
                'displayName': 'Aarav',
              },
            },
          ],
          '_count': {'members': 1, 'posts': 3},
        });
      }
      if (o.method == 'PATCH' && o.path == '/api/communities/c-new') {
        return jsonResponse(200, {
          'id': 'c-new',
          'name': 'Chess Club',
          'description': 'Daily blitz',
          'avatarKey': 'community-icons/chess.webp',
          'coverKey': null,
        });
      }
      return jsonResponse(404, {});
    };

    final created = await api.communities.create(
      name: 'Chess',
      description: 'Play chess',
      isPrivate: false,
      privacy: 'public',
      idempotencyKey: 'fixed-key-123',
    );
    expect(
      adapter.requests.last.headers['Idempotency-Key'],
      'fixed-key-123',
    );
    expect(created.id, 'c-new');

    final detail = await api.communities.getById('c-new');
    expect(detail.members.single.role, 'OWNER');
    expect(detail.postsCount, 3);

    final patch = await api.communities.update(
      'c-new',
      name: 'Chess Club',
      description: 'Daily blitz',
      avatarKey: 'community-icons/chess.webp',
      coverKey: '',
    );
    final merged = detail.mergePatch(patch);
    expect(merged.name, 'Chess Club');
    expect(merged.description, 'Daily blitz');
    expect(merged.avatar, 'community-icons/chess.webp');
    expect(merged.coverImage, isNull);
    expect(merged.members.length, 1);
    expect(merged.userRole, 'OWNER');
    expect(merged.postsCount, 3);
  });

  test('join, leave, requests, roles, ownership transfer, mod permissions & ack work',
      () async {
    var joinCall = 0;
    adapter.handler = (o) {
      if (o.path == '/api/communities/c1/join') {
        joinCall++;
        return joinCall == 1
            ? jsonResponse(200, {
                'success': true,
                'status': 'MEMBER',
                'isJoined': true,
              })
            : jsonResponse(200, {
                'success': true,
                'status': 'PENDING',
                'hasPendingRequest': true,
                'message': 'Join request submitted to moderators.',
              });
      }
      if (o.path == '/api/communities/c1/requests') {
        return jsonResponse(200, [
          {
            'id': 'req-1',
            'communityId': 'c1',
            'userId': 'u2',
            'status': 'PENDING',
            'user': {'id': 'u2', 'username': 'priya', 'displayName': 'Priya'},
          },
        ]);
      }
      if (o.path == '/api/communities/moderator-permissions') {
        return jsonResponse(200, {
          'permissions': [
            {
              'id': 'DELETE_MEMBER_CONTENT',
              'label': 'Remove posts and comments',
              'description': 'Delete posts and comments left by members.',
              'limit': "Not the owner's, and not other moderators'.",
            },
          ],
        });
      }
      return jsonResponse(200, {'success': true});
    };

    final pubJoin = await api.communities.join('c1');
    expect(pubJoin.isJoined, isTrue);
    expect(pubJoin.hasPendingRequest, isFalse);

    final privJoin = await api.communities.join('c1');
    expect(privJoin.isJoined, isFalse);
    expect(privJoin.hasPendingRequest, isTrue);
    expect(privJoin.message, 'Join request submitted to moderators.');

    await api.communities.leave('c1');
    final reqs = await api.communities.getPendingRequests('c1');
    expect(reqs.single.id, 'req-1');
    expect(reqs.single.user.username, 'priya');

    await api.communities.acceptJoinRequest('c1', 'req-1');
    await api.communities.declineJoinRequest('c1', 'req-1');
    await api.communities.updateMemberRole('c1', 'u2', 'MODERATOR');
    await api.communities.removeMember('c1', 'u2');
    await api.communities.transferOwnership('c1', 'u2');
    await api.communities.acknowledgeModeratorNotice('c1');
    await api.communities.delete('c1');

    final perms = await api.communities.getModeratorPermissions();
    expect(perms.single.id, 'DELETE_MEMBER_CONTENT');
    expect(perms.single.limit, isNotNull);
  });

  test('CommunitySummary.isJoined defaults false, mine() stamps true, Detail.memberCount falls back to members.length',
      () async {
    final omitted = CommunitySummary.fromJson({'id': 'c-x', 'name': 'Open'});
    expect(omitted.isJoined, isFalse);

    final byMemberFlag = CommunitySummary.fromJson({
      'id': 'c-m',
      'name': 'Member Flag',
      'isMember': true,
    });
    expect(byMemberFlag.isJoined, isTrue);

    final byRole = CommunitySummary.fromJson({
      'id': 'c-r',
      'name': 'Role Inferred',
      'userRole': 'moderator',
    });
    expect(byRole.isJoined, isTrue);

    adapter.handler = (o) {
      if (o.path == '/api/communities/mine') {
        return jsonResponse(200, [
          {'id': 'c-mine-1', 'name': 'My Omitted Flag Club'},
        ]);
      }
      return jsonResponse(404, {});
    };
    final mine = await api.communities.mine();
    expect(mine.single.isJoined, isTrue);

    final detail = CommunityDetail.fromJson({
      'id': 'c-det',
      'name': 'Fallback Count',
      'members': [
        {
          'userId': 'u1',
          'communityId': 'c-det',
          'role': 'OWNER',
          'user': {'id': 'u1', 'username': 'ava', 'displayName': 'Ava'},
        },
        {
          'userId': 'u2',
          'communityId': 'c-det',
          'role': 'MEMBER',
          'user': {'id': 'u2', 'username': 'ben', 'displayName': 'Ben'},
        },
      ],
    });
    expect(detail.memberCount, 2);
  });
}
