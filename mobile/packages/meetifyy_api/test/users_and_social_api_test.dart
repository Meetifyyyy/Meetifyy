import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

class _StubCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;

  @override
  Future<void> save(SessionTokens tokens) async {}

  @override
  Future<void> clear() async {}
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

MeetifyyApi _makeApi(_StubAdapter adapter) => MeetifyyApi(
      ApiClient(
        config: ApiConfig(
          baseUrl: Uri.parse('https://api.example.test'),
          userAgent: 'Meetifyy/test (Android)',
        ),
        credentials: _StubCredentials(),
        onSessionExpired: () {},
        adapter: adapter,
      ),
    );

void main() {
  test('UsersApi.getByUsername parses profile, privacy, affiliation, and stats', () async {
    final adapter = _StubAdapter((options) {
      expect(options.method, 'GET');
      expect(options.path, '/api/users/meera');
      return _json(200, {
        'id': 'u-2',
        'username': 'meera',
        'displayName': 'Meera Nair',
        'avatar': 'avatars/meera.png',
        'cover': 'linear-gradient(135deg, #667eea 0%, #764ba2 100%)',
        'bio': 'Design & campus coffee',
        'isCampusRep': true,
        'collegeId': 'col-1',
        'collegeName': 'IIT Campus',
        // The server's AffiliationView shape (campus-affiliation.util.ts).
        'campusAffiliation': {
          'collegeId': 'col-1',
          'collegeName': 'IIT Campus',
          'logoUrl': null,
          'email': 'a***@iit.ac.in',
          'method': 'EMAIL_OTP',
          'verifiedAt': '2026-11-01T10:00:00.000Z',
          'active': true,
        },
        'course': 'btech',
        'interests': ['Photography', 'Coding & Tech'],
        'settings': {'privateProfile': true, 'showCollegeOnProfile': true},
        'isFollowing': false,
        'followRequested': true,
        'stats': {'posts': 7, 'followers': 124, 'following': 89},
      });
    });

    final api = _makeApi(adapter);
    final profile = await api.users.getByUsername('meera');

    expect(profile.id, 'u-2');
    expect(profile.shownName, 'Meera Nair');
    expect(profile.isCampusRep, isTrue);
    expect(profile.hasVerifiedCollege, isTrue);
    expect(profile.collegeName, 'IIT Campus');
    expect(profile.isPrivate, isTrue);
    expect(profile.isFollowing, isFalse);
    expect(profile.followRequested, isTrue);
    expect(profile.isHiddenFromViewer(isOwnProfile: false), isTrue);
    expect(profile.isHiddenFromViewer(isOwnProfile: true), isFalse);
    expect(profile.stats?.posts, 7);
    expect(profile.stats?.followers, 124);
    expect(profile.stats?.following, 89);
  });

  test('the college tag follows the affiliation\'s `active`, as the server sends it', () {
    Map<String, Object?> body(Object? affiliation) => {
          'id': 'u-1',
          'username': 'me',
          'name': 'Me',
          'collegeId': 'col-1',
          'collegeName': 'IIT Campus',
          'campusAffiliation': affiliation,
        };
    Map<String, Object?> view({required bool active}) => {
          'collegeId': 'col-1',
          'collegeName': 'IIT Campus',
          'logoUrl': null,
          'email': 'a***@iit.ac.in',
          'method': 'EMAIL_OTP',
          'verifiedAt': '2026-11-01T10:00:00.000Z',
          'active': active,
        };
    expect(UserProfile.fromJson(body(view(active: true))).hasVerifiedCollege, isTrue);
    // Revoked, or its college closed: no tag, though collegeId is still set.
    expect(UserProfile.fromJson(body(view(active: false))).hasVerifiedCollege, isFalse);
    // No affiliation at all.
    expect(UserProfile.fromJson(body(null)).hasVerifiedCollege, isFalse);
    // Another user's profile has no affiliation field: collegeId decides.
    expect(UserProfile.fromJson({...body(null)}..remove('campusAffiliation')).hasVerifiedCollege, isTrue);
  });

  test('the profile endpoint\'s college (a string, with collegeId) is the tag, as getCollegeName reads it', () {
    // GET /api/users/:username (users.service.ts) sends this shape.
    final profile = UserProfile.fromJson({
      'id': 'u-2',
      'username': 'priya',
      'college': 'Test College',
      'collegeId': 'col-9',
    });
    expect(profile.collegeName, 'Test College');
    expect(profile.hasAffiliationField, isFalse);
    expect(profile.hasVerifiedCollege, isTrue);
    // getCollegeName's order: college.name, collegeName, college_name, college.
    expect(UserProfile.fromJson({'id': 'u', 'username': 'u', 'college': {'name': 'A'}, 'collegeName': 'B'}).collegeName, 'A');
    expect(UserProfile.fromJson({'id': 'u', 'username': 'u', 'college_name': 'C'}).collegeName, 'C');
    // "College" is the web's placeholder, not a college; no college, no tag.
    expect(UserProfile.fromJson({'id': 'u', 'username': 'u', 'college': 'College'}).collegeName, isNull);
    expect(UserProfile.fromJson({'id': 'u', 'username': 'u', 'college': null, 'collegeId': null}).hasVerifiedCollege, isFalse);
  });

  test('UsersApi.getFollowers & getFollowing preserve tri-state isFollowing and query params', () async {
    final adapter = _StubAdapter((options) {
      return _json(200, [
        {'id': 'u-a', 'username': 'alice', 'displayName': 'Alice', 'isFollowing': true},
        {'id': 'u-b', 'username': 'bob', 'displayName': 'Bob'},
        {'id': 'u-c', 'username': 'cara', 'isFollowing': false, 'followRequested': true},
      ]);
    });

    final api = _makeApi(adapter);
    final followers = await api.users.getFollowers('meera', limit: 20, offset: 20, search: 'al');
    expect(adapter.requests.last.path, '/api/users/meera/followers');
    expect(adapter.requests.last.queryParameters, {'limit': '20', 'offset': '20', 'search': 'al'});
    expect(followers[0].isFollowing, isTrue);
    expect(followers[1].isFollowing, isNull);
    expect(followers[2].isFollowing, isFalse);
    expect(followers[2].followRequested, isTrue);

    await api.users.getFollowing('meera', limit: 20, offset: 0);
    expect(adapter.requests.last.path, '/api/users/meera/following');
  });

  test('UsersApi.follow, unfollow, follow requests, and block endpoints hit expected routes', () async {
    final adapter = _StubAdapter((options) {
      // users.service.ts followUser / unfollowUser: the count is nested in
      // `targetUser`, never at the top level.
      if (options.path.endsWith('/follow')) {
        return _json(200, {
          'success': true,
          'isFollowing': false,
          'requested': true,
          'targetUser': {'id': 'u-meera', 'username': 'meera', 'followersCount': 124, 'followingCount': 89},
          'currentUserStats': {'followingCount': 12},
        });
      }
      if (options.path.endsWith('/unfollow')) {
        return _json(200, {
          'success': true,
          'isFollowing': false,
          'requested': false,
          'targetUser': {'id': 'u-meera', 'username': 'meera', 'followersCount': 123, 'followingCount': 89},
          'currentUserStats': {'followingCount': 11},
        });
      }
      if (options.path == '/api/follow-requests') {
        return _json(200, {
          'requests': [
            {
              'user': {'id': 'u-req', 'username': 'rohan', 'displayName': 'Rohan Verma'},
              'createdAt': '2026-11-22T01:00:00.000Z',
            },
          ],
          'nextCursor': 'cur-2',
          'total': 3,
        });
      }
      if (options.path == '/api/follow-requests/u-req/accept') {
        return _json(200, {'followersCount': 125});
      }
      return _json(200, {'ok': true});
    });

    final api = _makeApi(adapter);

    final followRes = await api.users.follow('meera');
    expect(followRes.requested, isTrue);
    expect(followRes.isFollowing, isFalse);
    expect(followRes.followersCount, 124);

    final unfollowRes = await api.users.unfollow('meera');
    expect(unfollowRes.isFollowing, isFalse);
    expect(unfollowRes.followersCount, 123);

    final reqPage = await api.users.getFollowRequests(limit: 20);
    expect(reqPage.total, 3);
    expect(reqPage.nextCursor, 'cur-2');
    expect(reqPage.requests.single.user.username, 'rohan');

    final accepted = await api.users.acceptFollowRequest('u-req');
    expect(accepted.followersCount, 125);

    await api.users.declineFollowRequest('u-req');
    expect(adapter.requests.last.path, '/api/follow-requests/u-req/decline');

    await api.users.blockUser('u-bad');
    expect(adapter.requests.last.method, 'POST');
    expect(adapter.requests.last.path, '/api/users/block/u-bad');

    await api.users.unblockUser('u-bad');
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.path, '/api/users/block/u-bad');
  });
}
