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
      ),
      credentials: credentials,
      adapter: adapter,
      clock: () => epoch,
    );
    api = MeetifyyApi(client, clock: () => epoch);
  });

  test('CurrentUser affiliation getters handle new and legacy payloads', () {
    final active = CurrentUser.fromJson(const {
      'id': 'u1',
      'username': 'maya',
      'displayName': 'Maya Rao',
      'verificationStatus': 'PENDING',
      'campusAffiliation': {
        'collegeId': 'c1',
        'collegeName': 'IIT Delhi',
        'email': 'ma***@iitd.ac.in',
        'active': true,
      },
      'course': 'BTech',
      'branch': 'CSE',
      'passingYear': 2027,
    });
    expect(active.hasActiveCampusAffiliation, isTrue);
    expect(active.collegeId, 'c1');
    expect(active.collegeName, 'IIT Delhi');
    expect(active.branch, 'CSE');
    expect(active.passingYear, 2027);

    final revoked = CurrentUser.fromJson(const {
      'id': 'u2',
      'username': 'raju',
      'verificationStatus': 'VERIFIED',
      'collegeId': 'c1',
      'campusAffiliation': null,
    });
    expect(revoked.hasCampusAffiliationField, isTrue);
    expect(revoked.hasActiveCampusAffiliation, isFalse);

    final legacy = CurrentUser.fromJson(const {
      'id': 'u3',
      'username': 'old',
      'verificationStatus': 'VERIFIED',
      'collegeId': 'c1',
    });
    expect(legacy.hasCampusAffiliationField, isFalse);
    expect(legacy.hasActiveCampusAffiliation, isTrue);

    final inactive = CurrentUser.fromJson(const {
      'id': 'u4',
      'username': 'nisha',
      'verificationStatus': 'VERIFIED',
      'campusAffiliation': {
        'collegeId': 'c1',
        'collegeName': 'IIT Delhi',
        'active': false,
      },
    });
    expect(inactive.hasActiveCampusAffiliation, isFalse);
    expect(inactive.collegeName, 'IIT Delhi');
  });

  test('an affiliation without `active` does not unlock campus features', () {
    // AffiliationView always sends `active` and has no `status`; a payload
    // missing it must not read as an active affiliation.
    final user = CurrentUser.fromJson(const {
      'id': 'u5',
      'username': 'kabir',
      'verificationStatus': 'VERIFIED',
      'campusAffiliation': {
        'collegeId': 'c1',
        'collegeName': 'IIT Delhi',
        'status': 'ACTIVE',
      },
    });
    expect(user.hasCampusAffiliationField, isTrue);
    expect(user.hasActiveCampusAffiliation, isFalse);
    expect(user.collegeId, 'c1');
  });

  test('CampusApi parses affiliation, colleges, request-college and directory blocked rows', () async {
    adapter.handler = (options) => switch (options.path) {
          '/api/campus/affiliation' => jsonResponse(200, {
              'affiliation': {
                'collegeId': 'c1',
                'collegeName': 'NIT Trichy',
                'logoUrl': '/api/media/colleges/nitt.png',
                'email': 'st***@nitt.edu',
                'active': true,
              },
              'campusCommunities': {
                'joinedCount': 3,
                'owned': [
                  {'id': 'cm1', 'name': 'Robotics'},
                ],
              },
              'pending': null,
            }),
          '/api/academics/colleges' => jsonResponse(200, {
              'colleges': [
                {
                  'id': 'c1',
                  'name': 'NIT Trichy',
                  'shortName': 'NITT',
                  'domains': ['nitt.edu'],
                  'logoUrl': '/api/media/colleges/nitt.png',
                },
              ],
            }),
          '/api/auth/request-college' => jsonResponse(201, {'success': true}),
          '/api/campus/affiliation/otp' => jsonResponse(200, {
              'sent': true,
              'emailMasked': 'st***@nitt.edu',
              'resendAvailableAt': '2026-11-24T12:01:00.000Z',
            }),
          '/api/campus/affiliation/verify' => jsonResponse(200, {
              'affiliation': {
                'collegeId': 'c1',
                'collegeName': 'NIT Trichy',
                'email': 'st***@nitt.edu',
                'active': true,
              },
            }),
          '/api/users/directory' => jsonResponse(200, {
              'users': [
                {
                  'id': 'u10',
                  'username': 'aarav',
                  'displayName': 'Aarav',
                  'course': 'BTech',
                  'passingYear': 2027,
                  'isCampusRep': true,
                  'blocked': false,
                },
                {
                  'id': 'u11',
                  'username': 'secret',
                  'displayName': 'Blocked User',
                  'avatar': 'avatars/b.png',
                  'blocked': true,
                },
              ],
              'nextCursor': 'Blocked User|u11',
            }),
          _ => jsonResponse(404, {}),
        };

    final status = await api.campus.getAffiliation();
    expect(status.affiliation?.collegeName, 'NIT Trichy');
    expect(status.joinedCommunitiesCount, 3);
    expect(status.ownedCommunities.single.name, 'Robotics');

    final colleges = await api.campus.getColleges();
    expect(colleges.single.primaryDomain, 'nitt.edu');

    await api.campus.requestCollege(
      name: 'Sam',
      collegeName: 'Demo Tech',
      collegeEmail: 'sam@demo.edu',
      personalEmail: 'sam@gmail.com',
    );
    expect(adapter.to('/api/auth/request-college').single.data, {
      'name': 'Sam',
      'collegeName': 'Demo Tech',
      'collegeEmail': 'sam@demo.edu',
      'personalEmail': 'sam@gmail.com',
    });

    final otp = await api.campus.sendAffiliationOtp(
      collegeId: 'c1',
      email: 'sam@nitt.edu',
      reauthToken: 'rt-1',
    );
    expect(otp.emailMasked, 'st***@nitt.edu');

    final verified = await api.campus.verifyAffiliationOtp(code: '123456');
    expect(verified.isActive, isTrue);

    final dir = await api.campus.getDirectory(course: 'BTech', year: 2027);
    expect(dir.users, hasLength(2));
    expect(dir.users.first.isCampusRep, isTrue);
    expect(dir.users.last.blocked, isTrue);
    expect(dir.users.last.username, isNull);
    expect(dir.users.last.avatar, isNull);
    expect(dir.nextCursor, 'Blocked User|u11');
  });

  test('campus event status follows the Prisma enum, EXPIRED included', () {
    // schema.prisma `enum CampusEventStatus { DRAFT PUBLISHED EXPIRED }`.
    expect(
      CampusEventStatus.values.map((s) => s.wireValue),
      ['DRAFT', 'PUBLISHED', 'EXPIRED'],
    );
    final ended = CampusEvent.fromJson(const {
      'id': 'ev-old',
      'title': 'Orientation',
      'startTime': '2026-08-01T10:00:00.000Z',
      'endTime': '2026-08-01T12:00:00.000Z',
      'status': 'EXPIRED',
    });
    expect(ended.status, CampusEventStatus.expired);
    expect(CampusEventStatus.parse('DRAFT'), CampusEventStatus.draft);
    expect(CampusEventStatus.parse('PUBLISHED'), CampusEventStatus.published);
  });

  test('CampusEventsApi sends bare posterKey and idempotencyKey in body', () async {
    adapter.handler = (options) => switch (options.path) {
          '/api/campus-events' => options.method == 'POST'
              ? jsonResponse(201, {
                  'event': {
                    'id': 'ev1',
                    'title': 'Hackathon',
                    'hostedBy': 'ACM',
                    'venue': 'Auditorium',
                    'posterUrl': 'events/poster.png',
                    'startTime': '2026-12-01T10:00:00.000Z',
                    'endTime': '2026-12-01T18:00:00.000Z',
                    'status': 'PUBLISHED',
                  },
                })
              : jsonResponse(200, {
                  'events': [
                    {
                      'id': 'ev1',
                      'title': 'Hackathon',
                      'hostedBy': 'ACM',
                      'venue': 'Auditorium',
                      'posterUrl': 'events/poster.png',
                      'startTime': '2026-12-01T10:00:00.000Z',
                      'endTime': '2026-12-01T18:00:00.000Z',
                      'status': 'PUBLISHED',
                    },
                  ],
                  'nextCursor': 'cur-2',
                }),
          _ => jsonResponse(404, {}),
        };

    final page = await api.campusEvents.list(scope: CampusEventScope.upcoming);
    expect(page.events.single.posterThumbRef, 'events/poster_thumb.webp');
    expect(page.nextCursor, 'cur-2');

    final created = await api.campusEvents.create(
      title: 'Hackathon',
      startTime: DateTime.utc(2026, 12, 1, 10),
      endTime: DateTime.utc(2026, 12, 1, 18),
      hostedBy: 'ACM',
      venue: 'Auditorium',
      posterKey: 'events/poster.png',
      publish: true,
      idempotencyKey: '11111111-1111-4111-8111-111111111111',
    );
    expect(created.id, 'ev1');
    final postReq = adapter
        .to('/api/campus-events')
        .where((r) => r.method == 'POST')
        .single;
    expect(postReq.data, containsPair('posterUrl', 'events/poster.png'));
    expect(postReq.data, containsPair('publish', true));
    expect(
      postReq.data,
      containsPair('idempotencyKey', '11111111-1111-4111-8111-111111111111'),
    );
  });

  test('ConfessionsApi handles profile 404, sync, and reactions', () async {
    adapter.handler = (options) => switch (options.path) {
          '/api/confessions/me' => jsonResponse(200, {'profile': null}),
          '/api/confessions/handle-availability' =>
            jsonResponse(200, {'handle': 'quiet_owl', 'available': true, 'reason': null}),
          '/api/confessions/profile' => jsonResponse(201, {
              'profile': {'handle': 'quiet_owl', 'createdAt': '2026-11-24T10:00:00.000Z'},
            }),
          '/api/confessions/sync' => jsonResponse(200, {
              'newer': [
                {
                  'id': 'cf2',
                  'handle': 'night_fox',
                  'content': 'Library coffee hits different at 2am.',
                  'createdAt': '2026-11-24T11:00:00.000Z',
                  'isMine': false,
                  'reactions': {'love': 2, 'funny': 1, 'sad': 0, 'surprised': 0, 'relatable': 4},
                  'myReaction': 'relatable',
                },
              ],
              'hasMoreNewer': false,
              'states': {
                'cf1': {
                  'reactions': {'love': 5, 'funny': 0, 'sad': 0, 'surprised': 0, 'relatable': 1},
                  'reactionCount': 6,
                  'myReaction': 'love',
                },
              },
              'gone': ['cf-gone'],
            }),
          '/api/confessions/cf2/reaction' => jsonResponse(200, {
              'reactions': {'love': 3, 'funny': 1, 'sad': 0, 'surprised': 0, 'relatable': 4},
              'reactionCount': 8,
              'myReaction': 'love',
            }),
          _ => jsonResponse(404, {}),
        };

    expect(await api.confessions.getProfile(), isNull);
    final avail = await api.confessions.checkHandleAvailability('quiet_owl');
    expect(avail.available, isTrue);

    final prof = await api.confessions.createProfile('quiet_owl');
    expect(prof.handle, 'quiet_owl');

    final synced = await api.confessions.sync(after: 'cur', ids: const ['cf1', 'cf-gone']);
    expect(synced.newer.single.handle, 'night_fox');
    expect(synced.newer.single.reactions.total, 7);
    expect(synced.states['cf1']?.myReaction, ConfessionReactionKey.love);
    expect(synced.gone, ['cf-gone']);

    final reacted = await api.confessions.setReaction('cf2', ConfessionReactionKey.love);
    expect(reacted.myReaction, ConfessionReactionKey.love);
    expect(reacted.reactionCount, 8);
  });
}
