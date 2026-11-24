import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

class _CapturedRequest {
  _CapturedRequest(this.method, this.path, this.query, this.data, this.headers);

  final String method;
  final String path;
  final Map<String, dynamic> query;
  final Object? data;
  final Map<String, dynamic> headers;
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<_CapturedRequest> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(
      _CapturedRequest(
        options.method,
        options.path,
        Map<String, dynamic>.of(options.queryParameters),
        options.data,
        Map<String, dynamic>.of(options.headers),
      ),
    );
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _MemoryCreds implements SessionCredentials {
  SessionTokens? tokens = SessionTokens(
    accessToken: 'tok-1',
    refreshToken: 'ref-1',
    sessionId: 'sess-1',
    accessExpiresAt: DateTime.utc(2099),
  );

  @override
  Future<SessionTokens?> read() async => tokens;

  @override
  Future<void> save(SessionTokens value) async => tokens = value;

  @override
  Future<void> clear() async => tokens = null;
}

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

MeetifyyApi _makeApi(_FakeAdapter adapter) => MeetifyyApi(
      ApiClient(
        config: ApiConfig(
          baseUrl: Uri.parse('https://api.example.test'),
          userAgent: 'MeetifyyTest/1.0',
          idempotencyKeys: true,
        ),
        credentials: _MemoryCreds(),
        adapter: adapter,
      ),
    );

void main() {
  group('P11 Settings, Verification & Support API', () {
    test('UsersApi settings get & patch', () async {
      final adapter = _FakeAdapter((opts) {
        if (opts.path == '/api/users/me/settings' && opts.method == 'GET') {
          return _json({
            'id': 's1',
            'userId': 'u1',
            'emailNotifs': true,
            'privateProfile': true,
            'showOnlineStatus': false,
            'readReceipts': true,
            'showCollegeOnProfile': false,
          });
        }
        if (opts.path == '/api/users/me/settings' && opts.method == 'PATCH') {
          return _json({
            'id': 's1',
            'userId': 'u1',
            'emailNotifs': false,
            'privateProfile': true,
            'showOnlineStatus': false,
            'readReceipts': true,
            'showCollegeOnProfile': false,
          });
        }
        return _json({'error': 'unexpected'}, status: 404);
      });
      final api = _makeApi(adapter);

      final loaded = await api.users.getSettings();
      expect(loaded.privateProfile, isTrue);
      expect(loaded.showOnlineStatus, isFalse);
      expect(loaded.showCollegeOnProfile, isFalse);

      final updated = await api.users.updateSettings(const {'emailNotifs': false});
      expect(updated.emailNotifs, isFalse);
      expect(adapter.requests.last.data, {'emailNotifs': false});
    });

    test('UsersApi blocked contacts pagination & unblock', () async {
      final adapter = _FakeAdapter((opts) {
        if (opts.path == '/api/settings/blocked-contacts') {
          return _json({
            'contacts': [
              {
                'id': 'u2',
                'displayName': 'Aarav',
                'username': 'aarav',
                'avatar': null,
                'isDeleted': false,
                'blockedAt': '2026-10-01T10:00:00.000Z',
              },
              {
                'id': 'u3',
                'displayName': 'Deleted Account',
                'username': null,
                'avatar': null,
                'isDeleted': true,
                'blockedAt': '2026-09-20T10:00:00.000Z',
              },
            ],
            'hasMore': true,
            'nextOffset': 20,
          });
        }
        if (opts.path == '/api/blocks/u2' && opts.method == 'DELETE') {
          return _json({'success': true, 'blocked': false});
        }
        return _json({}, status: 404);
      });
      final api = _makeApi(adapter);

      final page = await api.users.getBlockedContacts(limit: 20, offset: 0);
      expect(page.contacts, hasLength(2));
      expect(page.contacts[0].shownName, 'Aarav');
      expect(page.contacts[1].isDeleted, isTrue);
      expect(page.hasMore, isTrue);
      expect(page.nextOffset, 20);

      await api.users.unblockContact('u2');
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.path, '/api/blocks/u2');
    });

    test('AuthApi sync, changePassword, notifyPasswordChanged, and sessions', () async {
      final adapter = _FakeAdapter((opts) {
        switch ('${opts.method} ${opts.path}') {
          case 'POST /api/auth/sync':
            return _json({
              'user': {
                'id': 'u1',
                'username': 'priya',
                'displayName': 'Priya',
                'gender': 'FEMALE',
                'birthday': '2004-05-10',
              },
              'meta': {'synced': true},
            });
          case 'POST /api/auth/change-password':
            return _json({'success': true, 'otherSessionsRevoked': 2});
          case 'POST /api/auth/events/password-changed':
            return _json({'success': true}, status: 201);
          case 'GET /api/auth/sessions':
            return _json([
              {
                'id': 'sess-1',
                'deviceName': 'Pixel 8',
                'os': 'Android',
                'client': 'app',
                'current': true,
                'lastActiveAt': '2026-11-24T12:00:00.000Z',
              },
              {
                'id': 'sess-2',
                'deviceName': 'Chrome on Linux',
                'browser': 'Chrome',
                'os': 'Linux',
                'client': 'web',
                'current': false,
                'lastActiveAt': '2026-11-23T12:00:00.000Z',
              },
            ]);
          case 'DELETE /api/auth/sessions/sess-2':
            return _json({'success': true});
          case 'POST /api/auth/sessions/revoke-all':
            return _json({'success': true, 'revoked': 1, 'scope': 'others'});
          default:
            return _json({}, status: 404);
        }
      });
      final api = _makeApi(adapter);

      final synced = await api.auth.sync();
      expect(synced.user.gender, 'FEMALE');
      expect(synced.user.birthday, '2004-05-10');

      final changed = await api.auth.changePassword(
        currentPassword: 'old-password',
        newPassword: 'new-password-123',
      );
      expect(changed.otherSessionsRevoked, 2);

      await api.auth.notifyPasswordChanged(
        email: 'priya@example.com',
        name: 'Priya',
        timezone: 'Asia/Kolkata',
      );

      final sessions = await api.auth.listSessions();
      expect(sessions, hasLength(2));
      expect(sessions.first.current, isTrue);
      expect(sessions.first.isApp, isTrue);

      await api.auth.revokeSession('sess-2');
      final revoked = await api.auth.revokeAllSessions();
      expect(revoked.revoked, 1);
      expect(revoked.scope, 'others');
    });

    test('VerificationApi status, capture upload, and live request submit', () async {
      final adapter = _FakeAdapter((opts) {
        switch ('${opts.method} ${opts.path}') {
          case 'GET /api/verification/status':
            return _json({
              'status': 'REJECTED',
              'hasPendingRequest': false,
              'request': {
                'id': 'v1',
                'attemptNumber': 1,
                'status': 'REJECTED',
                'method': 'LIVE_SELFIE',
                'rejectionReason': 'Blurry photo',
                'createdAt': '2026-11-20T10:00:00.000Z',
                'reviewedAt': '2026-11-20T12:00:00.000Z',
              },
              'history': [
                {
                  'id': 'v1',
                  'attemptNumber': 1,
                  'status': 'REJECTED',
                  'method': 'LIVE_SELFIE',
                  'rejectionReason': 'Blurry photo',
                  'createdAt': '2026-11-20T10:00:00.000Z',
                  'reviewedAt': '2026-11-20T12:00:00.000Z',
                },
              ],
            });
          case 'POST /api/verification/capture':
            return _json({'mediaId': 'media-123'}, status: 201);
          case 'POST /api/verification/live-request':
            return _json({'id': 'v2', 'attemptNumber': 2}, status: 201);
          default:
            return _json({}, status: 404);
        }
      });
      final api = _makeApi(adapter);

      final status = await api.verification.getStatus();
      expect(status.status, 'REJECTED');
      expect(status.hasPendingRequest, isFalse);
      expect(status.request?.rejectionReason, 'Blurry photo');
      expect(status.history, hasLength(1));

      final mediaId = await api.verification.uploadCapture(
        kind: 'selfie',
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
      );
      expect(mediaId, 'media-123');
      expect(adapter.requests[1].data, isA<FormData>());

      final submitted = await api.verification.submitLiveRequest(
        method: 'LIVE_SELFIE',
        mediaId: mediaId,
      );
      expect(submitted.id, 'v2');
      expect(submitted.attemptNumber, 2);
    });

    test('SupportApi meta, help centre, attachments, requests, detail & health', () async {
      final adapter = _FakeAdapter((opts) {
        switch ('${opts.method} ${opts.path}') {
          case 'GET /api/support/meta':
            return _json({
              'categories': [
                {'value': 'TECHNICAL', 'label': 'Technical Issue'},
                {'value': 'SAFETY_REPORTING', 'label': 'Safety & Reporting'},
              ],
              'attachments': {
                'maxFiles': 5,
                'maxBytesPerFile': 10485760,
                'allowedMimeTypes': ['image/jpeg', 'image/png', 'application/pdf'],
              },
            });
          case 'GET /api/support/help':
            return _json({
              'categories': [
                {
                  'id': 'c1',
                  'slug': 'account',
                  'title': 'Your account',
                  'articles': [
                    {
                      'id': 'a1',
                      'slug': 'how-does-account-verification-work',
                      'question': 'How does account verification work?',
                      'summary': 'Take a live selfie.',
                      'body': '<p>Take a live selfie.</p>',
                      'isFeatured': true,
                    },
                  ],
                },
              ],
              'featured': const <Object>[],
            });
          case 'POST /api/support/attachments':
            return _json({
              'key': 'support/abc.jpg',
              'mediaId': 'm1',
              'filename': 'shot.jpg',
              'mimeType': 'image/jpeg',
              'size': 42,
            }, status: 201);
          case 'POST /api/support/requests/mine':
            return _json({
              'ticketNumber': 'MF-1001',
              'type': 'PROBLEM',
              'status': 'OPEN',
              'createdAt': '2026-11-24T12:00:00.000Z',
              'redactedSensitiveContent': true,
            }, status: 201);
          case 'GET /api/support/requests/mine':
            return _json({
              'requests': [
                {
                  'ticketNumber': 'MF-1001',
                  'type': 'PROBLEM',
                  'subject': 'Upload fails',
                  'category': 'TECHNICAL',
                  'categoryLabel': 'Technical Issue',
                  'status': 'WAITING_FOR_USER',
                  'createdAt': '2026-11-24T12:00:00.000Z',
                },
              ],
            });
          case 'GET /api/support/requests/mine/MF-1001':
            return _json({
              'ticketNumber': 'MF-1001',
              'type': 'PROBLEM',
              'subject': 'Upload fails',
              'category': 'TECHNICAL',
              'categoryLabel': 'Technical Issue',
              'status': 'WAITING_FOR_USER',
              'description': 'Photos stall in chat.',
              'messages': [
                {
                  'id': 'msg-1',
                  'from': 'ADMIN',
                  'body': '<p>Can you share the photo size?</p>',
                  'createdAt': '2026-11-24T13:00:00.000Z',
                },
              ],
            });
          case 'GET /health':
            return _json({
              'status': 'ok',
              'commit': 'abc123',
              'timestamp': '2026-11-24T13:05:00.000Z',
            });
          default:
            return _json({}, status: 404);
        }
      });
      final api = _makeApi(adapter);

      final meta = await api.support.getFormMeta();
      expect(meta.categories, hasLength(2));
      expect(meta.attachments.imageMimeTypes, ['image/jpeg', 'image/png']);

      final help = await api.support.getHelpCentre();
      expect(
        help.articlesBySlug['how-does-account-verification-work']?.question,
        'How does account verification work?',
      );

      final attachment = await api.support.uploadAttachment(
        bytes: Uint8List.fromList([1, 2, 3]),
        filename: 'shot.jpg',
        mimeType: 'image/jpeg',
      );
      expect(attachment.key, 'support/abc.jpg');

      final submitted = await api.support.submitMyRequest(
        const {
          'type': 'PROBLEM',
          'category': 'TECHNICAL',
          'subject': 'Upload fails',
          'description': 'Photos stall in chat whenever I pick one.',
        },
        idempotencyKey: 'idem-1',
      );
      expect(submitted.ticketNumber, 'MF-1001');
      expect(submitted.redactedSensitiveContent, isTrue);

      final mine = await api.support.getMyRequests();
      expect(mine, hasLength(1));
      expect(mine.first.status, 'WAITING_FOR_USER');

      final detail = await api.support.getMyRequest('MF-1001');
      expect(detail.messages.single.from, 'ADMIN');

      final health = await api.support.checkHealth();
      expect(health.isHealthy, isTrue);
    });
  });
}
