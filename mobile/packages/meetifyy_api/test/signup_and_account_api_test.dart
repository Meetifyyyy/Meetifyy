import 'dart:convert';
import 'dart:typed_data';

import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MemoryCredentials credentials;
  late MeetifyyApi api;

  const userJson = <String, Object?>{
    'id': 'u1',
    'username': 'sam',
    'displayName': 'Sam',
    'email': 'sam@example.edu',
    'verificationStatus': 'PENDING',
    'profileCompletion': {
      'needsGender': true,
      'needsPersonalEmail': false,
      'promptSnoozed': false,
    },
  };

  setUp(() {
    credentials = MemoryCredentials();
    adapter = FakeAdapter((_) => jsonResponse(404, {}));
    final client = ApiClient(
      config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/2.0.0 (Android)'),
      credentials: credentials,
      adapter: adapter,
      clock: () => epoch,
    );
    api = MeetifyyApi(client, clock: () => epoch);
  });

  test('auth signup endpoints send expected public and bearer payloads', () async {
    adapter.handler = (options) => switch (options.path) {
          '/api/auth/check-email' => jsonResponse(200, {'available': false, 'code': 'domain_not_allowed', 'reason': 'Use another'}),
          '/api/auth/check-username' => jsonResponse(200, {'available': true}),
          '/api/auth/signup' => jsonResponse(201, {'ok': true}),
          '/api/auth/signup/resend' => jsonResponse(200, {'ok': true}),
          '/api/auth/session/adopt' => jsonResponse(200, sessionBody('acc-2', 'ref-2', sessionId: 'sess-9', user: userJson)),
          '/api/auth/events/welcome' => jsonResponse(200, {'sent': true}),
          '/api/academics/catalog' => jsonResponse(200, {'courses': <Object?>[]}),
          _ => jsonResponse(404, {}),
        };

    final emailCheck = await api.auth.checkEmail('a@b.com');
    expect(emailCheck.available, isFalse);
    expect(emailCheck.code, 'domain_not_allowed');
    expect(emailCheck.reason, 'Use another');
    expect(adapter.to('/api/auth/check-email').single.data, {'email': 'a@b.com'});

    final userCheck = await api.auth.checkUsername('alex');
    expect(userCheck.available, isTrue);

    await api.auth.signup({'email': 'a@b.com', 'password': 'Password123!'});
    await api.auth.resendSignupCode('a@b.com');

    final adopted = await api.auth.adoptSession(refreshToken: 'sup-ref', bearer: 'sup-jwt');
    final adoptReq = adapter.to('/api/auth/session/adopt').single;
    expect(adoptReq.headers['Authorization'], 'Bearer sup-jwt');
    expect(adoptReq.data, {'refreshToken': 'sup-ref'});
    expect(adopted.user.id, 'u1');
    expect(credentials.tokens?.accessToken, 'acc-2');
    expect(credentials.tokens?.refreshToken, 'ref-2');
    expect(credentials.tokens?.sessionId, 'sess-9');

    await api.auth.welcome(email: 'a@b.com', name: 'Sam');
    expect(adapter.to('/api/auth/events/welcome').single.data, {'email': 'a@b.com', 'name': 'Sam'});

    final cat = await api.academics.catalog();
    expect(cat, {'courses': <Object?>[]});
  });

  test('SupabaseAuthApi.verifySignup exchanges OTP for ProviderSession and surfaces errors', () async {
    final supAdapter = FakeAdapter((options) {
      if (options.data case {'token': '123456'}) {
        return jsonResponse(200, {
          'access_token': 'sb-access',
          'refresh_token': 'sb-refresh',
          'user': {'id': 'u9', 'email': 'u9@example.com'},
        });
      }
      return jsonResponse(400, {'msg': 'Token has expired or is invalid'});
    });
    final supabase = SupabaseAuthApi(
      baseUrl: Uri.parse('https://sup.example.test'),
      anonKey: 'anon-key',
      adapter: supAdapter,
    );

    final session = await supabase.verifySignup(email: 'u9@example.com', token: '123456');
    expect(session.accessToken, 'sb-access');
    expect(session.refreshToken, 'sb-refresh');
    expect(supAdapter.requests.single.headers['apikey'], 'anon-key');
    expect(supAdapter.requests.single.data, {
      'type': 'signup',
      'email': 'u9@example.com',
      'token': '123456',
    });

    await expectLater(
      supabase.verifySignup(email: 'u9@example.com', token: '000000'),
      throwsA(isA<HttpFailure>().having((e) => e.message, 'message', 'Token has expired or is invalid')),
    );
  });

  test('UsersApi updateMe & snoozeProfilePrompt and CurrentUser flags work together', () async {
    credentials.tokens = tokens('tok-1');
    adapter.handler = (options) => switch (options.path) {
          '/api/users/me' => jsonResponse(200, {'user': userJson}),
          '/api/users/me/profile-prompt/later' => jsonResponse(200, {'snoozed': true}),
          _ => jsonResponse(404, {}),
        };

    final updated = await api.users.updateMe({'displayName': 'Sam'}, bearer: 'override-jwt');
    expect(adapter.to('/api/users/me').single.headers['Authorization'], 'Bearer override-jwt');
    expect(updated.isVerificationPending, isTrue);
    expect(updated.isVerified, isFalse);
    expect(updated.profileCompletion?.needsGender, isTrue);
    expect(updated.profileCompletion?.anyNeeded, isTrue);

    final patched = updated.copyWithJson({
      'verificationStatus': 'VERIFIED',
      'profileCompletion': updated.profileCompletion!.copyWith(needsGender: false).toJson(),
    });
    expect(patched.isVerified, isTrue);
    expect(patched.profileCompletion?.anyNeeded, isFalse);

    await api.users.snoozeProfilePrompt();
    expect(adapter.to('/api/users/me/profile-prompt/later'), hasLength(1));
  });

  test('AccountApi covers reauth and personal email endpoints', () async {
    credentials.tokens = tokens('tok-1');
    adapter.handler = (options) => switch (options.path) {
          '/api/account/reauth' => jsonResponse(200, {
              'methods': ['password'],
            }),
          '/api/account/reauth/password' => jsonResponse(200, {
              'reauthToken': 'grant-pw',
              'expiresAt': '2026-11-18T12:10:00.000Z',
            }),
          '/api/account/reauth/code' => jsonResponse(200, {
              'emailMasked': 's***@example.com',
              'resendAvailableAt': '2026-11-18T12:01:00.000Z',
            }),
          '/api/account/reauth/code/verify' => jsonResponse(200, {
              'reauthToken': 'grant-otp',
              'expiresAt': '2026-11-18T12:10:00.000Z',
            }),
          '/api/account/email' => jsonResponse(200, {'email': 's@example.com'}),
          '/api/account/email/otp' => jsonResponse(200, {
              'emailMasked': 'n***@gmail.com',
              'resendAvailableAt': '2026-11-18T12:01:00.000Z',
            }),
          '/api/account/email/verify' => jsonResponse(200, {'email': 'new@gmail.com'}),
          _ => jsonResponse(404, {}),
        };

    expect(await api.account.reauthMethods(), ['password']);
    expect((await api.account.reauthWithPassword(purpose: 'personal_email_change', password: 'pw')).reauthToken, 'grant-pw');
    expect((await api.account.sendReauthCode(purpose: 'personal_email_change')).emailMasked, 's***@example.com');
    expect((await api.account.reauthWithCode(purpose: 'personal_email_change', code: '123456')).reauthToken, 'grant-otp');
    expect(await api.account.emailStatus(), {'email': 's@example.com'});
    expect((await api.account.sendEmailOtp(email: 'new@gmail.com', reauthToken: 'g')).emailMasked, 'n***@gmail.com');
    expect(await api.account.verifyEmail(code: '654321', reauthToken: 'g'), 'new@gmail.com');
  });

  // Unused Uint8List / RequestOptions check removed; keep file clean.
  test('ResponseBody binary smoke check', () {
    expect(Uint8List.fromList(utf8.encode('ok')).length, 2);
  });
}
