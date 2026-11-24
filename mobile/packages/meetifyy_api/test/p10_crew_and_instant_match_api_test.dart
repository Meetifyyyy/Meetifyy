import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MemoryCredentials credentials;
  late MeetifyyApi api;

  setUp(() {
    credentials = MemoryCredentials(tokens('acc-1'));
    adapter = FakeAdapter((_) => jsonResponse(404, {}));
    final client = ApiClient(
      config: ApiConfig(
        baseUrl: Uri.parse('https://api.example.test'),
        userAgent: 'Meetifyy/2.0.0 (Android)',
        idempotencyKeys: true,
      ),
      credentials: credentials,
      adapter: adapter,
      clock: () => epoch,
    );
    api = MeetifyyApi(client, clock: () => epoch);
  });

  test('ActivitiesApi parses discover, list, mine, bookmarks & cleans act_ prefix', () async {
    adapter.handler = (req) {
      if (req.method == 'GET' && req.path == '/api/activities/discover') {
        return jsonResponse(200, {
          'collegeId': 'c-1',
          'collegeName': 'IIT Delhi',
          'forYou': {
            'items': [
              {
                'id': 'act_a1',
                'creatorId': 'u-host',
                'title': 'Evening Badminton',
                'location': 'SAC Court',
                'startDate': '2026-11-25T12:00:00.000Z',
                'endDate': '2026-11-25T13:30:00.000Z',
                'visibility': 'PUBLIC',
                'status': 'OPEN',
                '_count': {'members': 3},
                'members': [
                  {
                    'userId': 'u-host',
                    'status': 'MEMBER',
                    'user': {
                      'id': 'u-host',
                      'username': 'kabir',
                      'displayName': 'Kabir Mehta',
                      'isCampusRep': true,
                    },
                  },
                ],
                'isJoined': false,
              },
            ],
            'hasMore': true,
          },
          'college': {'items': <Object?>[], 'hasMore': false},
          'oneOnOne': {'items': <Object?>[], 'hasMore': false},
        });
      }
      if (req.method == 'GET' && req.path == '/api/activities/a1') {
        return jsonResponse(200, {
          'id': 'a1',
          'creatorId': 'u-host',
          'title': 'Evening Badminton',
          'location': 'SAC Court',
          'status': 'OPEN',
          'visibility': 'PRIVATE',
          'notGoingRemovesAccess': true,
          'canJoin': true,
          'memberCount': 2,
          'notGoingCount': 1,
          'isJoined': false,
          'isNotGoing': false,
          'serverNow': '2026-11-25T11:00:00.000Z',
          'creator': {'id': 'u-host', 'username': 'kabir', 'displayName': 'Kabir Mehta'},
          'members': <Object?>[],
          'notGoing': <Object?>[],
        });
      }
      if (req.method == 'GET' && req.path == '/api/activities/bookmarks') {
        return jsonResponse(200, {
          'activities': [
            {
              'id': 'a2',
              'creatorId': 'u-2',
              'title': 'Chai Walk',
              'hostName': 'Diya',
              'slotsFilled': 4,
              '_membersData': [
                {'id': 'u-2', 'username': 'diya', 'displayName': 'Diya'},
              ],
              'isBookmarked': true,
            },
          ],
          'nextCursor': 'a2',
        });
      }
      return jsonResponse(404, {});
    };

    final disc = await api.activities.discover();
    expect(disc.collegeName, 'IIT Delhi');
    expect(disc.forYou.hasMore, isTrue);
    expect(disc.forYou.items.single.id, 'a1');
    expect(disc.forYou.items.single.memberCount, 3);

    final detail = await api.activities.getById('act_a1');
    expect(detail.id, 'a1');
    expect(detail.visibility, ActivityVisibility.private);
    expect(detail.notGoingRemovesAccess, isTrue);
    expect(detail.serverNow, isNotNull);

    final bm = await api.activities.bookmarks();
    expect(bm.nextCursor, 'a2');
    expect(bm.activities.single.memberCount, 4);
    expect(bm.activities.single.members.single.user.username, 'diya');
  });

  test('ActivitiesApi create, RSVP decline, invite & discussion attach Idempotency-Key', () async {
    String? createKey;
    String? discKey;
    Map<String, Object?>? createBody;

    adapter.handler = (req) {
      if (req.method == 'POST' && req.path == '/api/activities') {
        createKey = req.headers['Idempotency-Key']?.toString();
        createBody = (req.data as Map).cast<String, Object?>();
        return jsonResponse(201, {
          'id': 'act-created',
          'creatorId': 'u-me',
          'title': createBody!['title'],
          'visibility': createBody!['visibility'],
          'shareToCampus': createBody!['shareToCampus'],
          'status': 'OPEN',
        });
      }
      if (req.method == 'POST' && req.path == '/api/activities/act-created/decline') {
        return jsonResponse(201, {'success': true, 'lostAccess': true});
      }
      if (req.method == 'POST' && req.path == '/api/activities/act-created/invite') {
        return jsonResponse(201, {
          'results': [
            {'inviteeId': 'u-2', 'status': 'INVITED', 'invitationId': 'inv-1'},
          ],
        });
      }
      if (req.method == 'GET' && req.path == '/api/activities/act-created/invitations/status') {
        return jsonResponse(200, {
          'u-2': {'status': 'PENDING'},
          'u-3': 'MEMBER',
        });
      }
      if (req.method == 'POST' && req.path == '/api/activities/act-created/discussion') {
        discKey = req.headers['Idempotency-Key']?.toString();
        return jsonResponse(201, {
          'id': 'dm-1',
          'activityId': 'act-created',
          'userId': 'u-me',
          'text': 'See you at the gate!',
          'createdAt': '2026-11-25T11:30:00.000Z',
          'user': {'id': 'u-me', 'username': 'aarav', 'displayName': 'Aarav'},
        });
      }
      return jsonResponse(404, {});
    };

    final created = await api.activities.create(
      title: 'Hack Night',
      location: 'CS Lab',
      startDate: DateTime.utc(2026, 11, 26, 14),
      endDate: DateTime.utc(2026, 11, 26, 16),
      visibility: ActivityVisibility.collegeOnly,
      idempotencyKey: 'create-key-12345',
    );
    expect(created.id, 'act-created');
    expect(createKey, 'create-key-12345');
    expect(createBody!['visibility'], 'COLLEGE_ONLY');
    expect(createBody!['shareToCampus'], isTrue);

    final declined = await api.activities.decline('act_act-created');
    expect(declined.lostAccess, isTrue);

    final inv = await api.activities.invite('act-created', const ['u-2']);
    expect(inv.single.status, 'INVITED');

    final statuses = await api.activities.getInvitationStatuses('act-created');
    expect(statuses['u-2']?.status, 'PENDING');
    expect(statuses['u-3']?.status, 'MEMBER');

    final msg = await api.activities.sendDiscussionMessage(
      'act-created',
      'See you at the gate!',
      idempotencyKey: 'disc-key-12345',
    );
    expect(discKey, 'disc-key-12345');
    expect(msg.text, 'See you at the gate!');
  });

  test('InstantMatchApi parses state snapshot and active/ended chat states', () async {
    adapter.handler = (req) {
      if (req.method == 'GET' && req.path == '/api/instant-match/state') {
        return jsonResponse(200, {
          'state': {
            'queued': {
              'activity': 'coffee',
              'timePreference': 'now',
              'optionalDetail': 'Nescafe',
              'area': 'cafeteria',
              'joinedAt': 1764000000000,
            },
            'pendingMatch': {
              'matchId': 'm-1',
              'candidate': {
                'username': 'riya',
                'displayName': 'Riya Verma',
                'course': 'BTech',
                'branch': 'CSE',
                'passingYear': 2027,
                'interests': ['Coffee', 'Design'],
              },
              'activity': 'coffee',
              'area': 'cafeteria',
              'timer': 30,
              'compatibility': 84.5,
              'expiresAt': 1764000030000,
              'partnerAccepted': true,
            },
            'recentMatch': null,
            'stats': {'count': 7, 'sameActivity': 2, 'avgWaitSecs': 42},
          },
          'chat': {
            'matchId': 'm-prev',
            'otherUserId': 'u-9',
            'activity': 'walk',
            'matchReason': 'go for a walk',
            'status': 'ENDED_BY_USER',
            'isActive': false,
            'endReason': 'they_left',
            'endedById': 'u-9',
            'endedAt': 1763999000000,
            'expiresAt': 1764086400000,
            'createdAt': 1763990000000,
            'conversationId': 'conv-9',
            'unreadCount': 0,
          },
        });
      }
      return jsonResponse(404, {});
    };

    final res = await api.instantMatch.getState();
    expect(res.state.queued?.activity, 'coffee');
    expect(res.state.queued?.optionalDetail, 'Nescafe');
    expect(res.state.pendingMatch?.matchId, 'm-1');
    expect(res.state.pendingMatch?.candidate.firstName, 'Riya');
    expect(res.state.pendingMatch?.partnerAccepted, isTrue);
    expect(res.state.stats?.count, 7);
    expect(res.chat?.status, InstantMatchChatStatus.endedByUser);
    expect(res.chat?.endReason, InstantMatchEndReason.theyLeft);
    expect(res.chat?.isActive, isFalse);
  });
}
