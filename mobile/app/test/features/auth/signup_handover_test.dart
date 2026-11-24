import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/features/auth/application/signup_controller.dart';
import 'package:meetifyy/features/auth/application/signup_resume.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Once the emailed code is verified the account exists, so the hand-over
/// (profile with the provider's token, then session/adopt) must finish even
/// when the sign-up screen, and with it the auto-dispose controller, is gone
/// before the provider answers. Before, the first `ref` use after the await
/// threw and left a verified account that was neither profiled nor signed in.
void main() {
  test('the hand-over completes after the sign-up controller is disposed', () async {
    final supabaseAnswer = Completer<void>();
    final api = <RequestOptions>[];
    final store = _MemSessionStore();
    final resume = _MemResumeStore();

    late ProviderContainer c;
    c = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.parse(const {
          'MEETIFYY_ENV': 'development',
          'MEETIFYY_API_URL': 'https://api.example.test',
          'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
          'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
          'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
        })),
        sessionStoreProvider.overrideWithValue(store),
        signupResumeStoreProvider.overrideWithValue(resume),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () => c.read(sessionControllerProvider.notifier).sessionRefused(),
              adapter: _Adapter((o) async {
                api.add(o);
                final user = {'id': 'u1', 'username': 'samlee', 'displayName': 'Sam Lee', 'email': 'sam@example.edu'};
                if (o.uri.path == '/api/auth/session/adopt') {
                  return _json(200, {'accessToken': 'a1', 'refreshToken': 'r1', 'expiresIn': 3600, 'sessionId': 's1', 'user': user});
                }
                return _json(200, user);
              }),
            ),
          ),
        ),
        supabaseAuthProvider.overrideWith(
          (ref) => SupabaseAuthApi(
            baseUrl: Uri.parse('https://supabase.example.test'),
            anonKey: 'anon',
            adapter: _Adapter((o) async {
              await supabaseAnswer.future;
              return _json(200, {
                'access_token': 'sa1',
                'refresh_token': 'sr1',
                'user': {'id': 'u1', 'email': 'sam@example.edu'},
              });
            }),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);

    final screen = c.listen(signupControllerProvider, (_, _) {});
    c.read(signupControllerProvider.notifier).updateDraft(
          (d) => d.copyWith(
            firstName: 'Sam',
            lastName: 'Lee',
            email: 'sam@example.edu',
            username: 'samlee',
            birthday: '2004-05-01',
          ),
        );
    final verifying = c.read(signupControllerProvider.notifier).verifySignupOtp('123456');

    // The person leaves the sign-up screen while the code is being checked.
    screen.close();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(signupControllerProvider.exists), isFalse);

    supabaseAnswer.complete();
    await verifying;

    final patch = api.firstWhere((o) => o.method == 'PATCH' && o.uri.path == '/api/users/me');
    expect(patch.headers['Authorization'], 'Bearer sa1', reason: 'profile first, with the provider token (§9b)');
    final adoptAt = api.indexWhere((o) => o.uri.path == '/api/auth/session/adopt');
    expect(adoptAt, greaterThan(api.indexOf(patch)));
    expect(c.read(sessionStatusProvider), SessionStatus.signedIn);
    expect(resume.clears, 1);
  });
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

class _MemSessionStore implements SessionStore {
  SessionTokens? tokens;
  Map<String, Object?>? profile;

  @override
  Future<SessionTokens?> read() async => tokens;
  @override
  Future<void> save(SessionTokens value) async => tokens = value;
  @override
  Future<void> clear() async => tokens = null;
  @override
  Future<Map<String, Object?>?> readProfile() async => profile;
  @override
  Future<void> saveProfile(Map<String, Object?> value) async => profile = value;
  @override
  Future<void> clearProfile() async => profile = null;
}

class _MemResumeStore implements SignupResumeStore {
  int clears = 0;

  @override
  Future<void> save(SignupResume resume) async {}
  @override
  Future<SignupResume?> take() async => null;
  @override
  Future<void> clear() async => clears++;
}
