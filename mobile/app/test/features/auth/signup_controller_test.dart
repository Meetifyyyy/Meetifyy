import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/session/signup_in_progress.dart';
import 'package:meetifyy/features/auth/application/signup_controller.dart';
import 'package:meetifyy/features/auth/application/signup_resume.dart';
import 'package:meetifyy/features/auth/domain/signup_draft.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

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
  SignupResume? saved;
  int clearCalls = 0;

  @override
  Future<void> save(SignupResume resume) async => saved = resume;
  @override
  Future<SignupResume?> take() async {
    final v = saved;
    saved = null;
    return v;
  }

  @override
  Future<void> clear() async {
    clearCalls++;
    saved = null;
  }
}

class _ApiAdapter implements HttpClientAdapter {
  ResponseBody Function(RequestOptions options) handler = (o) => ResponseBody.fromString('{}', 200);
  final List<({String method, String path, Object? body, Map<String, Object?> headers})> calls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add((method: options.method, path: options.uri.path, body: options.data, headers: options.headers));
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

const _completeDraft = SignupDraft(
  firstName: 'Sam',
  lastName: 'Lee',
  email: 'sam@example.edu',
  username: 'samlee',
  birthday: '2003-04-10',
  gender: 'MALE',
  course: 'btech',
  branch: 'cse',
  passingYear: 2028,
);

void main() {
  late _MemSessionStore sessionStore;
  late _MemResumeStore resumeStore;
  late _ApiAdapter apiAdapter;
  late _ApiAdapter supaAdapter;
  late ProviderContainer container;

  ProviderContainer makeContainer() {
    late ProviderContainer c;
    c = ProviderContainer(
      overrides: [
        sessionStoreProvider.overrideWithValue(sessionStore),
        signupResumeStoreProvider.overrideWithValue(resumeStore),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: sessionStore,
              onSessionExpired: () => c.read(sessionControllerProvider.notifier).sessionRefused(),
              adapter: apiAdapter,
            ),
          ),
        ),
        supabaseAuthProvider.overrideWith(
          (ref) => SupabaseAuthApi(
            baseUrl: Uri.parse('https://supabase.example.test'),
            anonKey: 'anon-key',
            adapter: supaAdapter,
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    sessionStore = _MemSessionStore();
    resumeStore = _MemResumeStore();
    apiAdapter = _ApiAdapter();
    supaAdapter = _ApiAdapter();
    container = makeContainer();
  });

  test('initiateSignup skips duplicate call when email and password are unchanged', () async {
    apiAdapter.handler = (_) => _json(200, {'ok': true});
    final sub = container.listen(signupControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final ctrl = container.read(signupControllerProvider.notifier);

    ctrl.updateDraft((_) => _completeDraft);
    ctrl.goToStep(SignupSteps.password);
    expect(container.read(signupControllerProvider).step, SignupSteps.password);

    final first = await ctrl.initiateSignup(password: 'secret123');
    expect(first, SignupInitOutcome.sent);
    expect(container.read(signupControllerProvider).step, SignupSteps.verify);
    expect(apiAdapter.calls.where((c) => c.path == '/api/auth/signup'), hasLength(1));

    ctrl.goToStep(SignupSteps.password);
    final second = await ctrl.initiateSignup(password: 'secret123');
    expect(second, SignupInitOutcome.sent);
    expect(container.read(signupControllerProvider).step, SignupSteps.verify);
    expect(apiAdapter.calls.where((c) => c.path == '/api/auth/signup'), hasLength(1));
  });

  test('initiateSignup retries without gender on 400 gender error and returns alreadyPending on 409', () async {
    var signupCalls = 0;
    apiAdapter.handler = (o) {
      if (o.uri.path == '/api/auth/signup') {
        signupCalls++;
        if (signupCalls == 1) return _json(400, {'message': 'Invalid gender value'});
        if (signupCalls == 2) return _json(200, {'ok': true});
        return _json(409, {'message': 'Account already pending verification'});
      }
      return _json(200, {});
    };
    final sub = container.listen(signupControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final ctrl = container.read(signupControllerProvider.notifier);
    ctrl.updateDraft((_) => _completeDraft);
    ctrl.goToStep(SignupSteps.password);

    final outcome = await ctrl.initiateSignup(password: 'secret123');
    expect(outcome, SignupInitOutcome.sent);
    expect(signupCalls, 2);
    final secondBody = apiAdapter.calls[1].body! as Map;
    expect(secondBody.containsKey('gender'), isFalse);

    // Changing email triggers a fresh request -> 409 alreadyPending stays on step 4.
    ctrl.updateDraft((d) => d.copyWith(email: 'other@example.edu'));
    ctrl.goToStep(SignupSteps.password);
    final conflict = await ctrl.initiateSignup(password: 'secret123');
    expect(conflict, SignupInitOutcome.alreadyPending);
    expect(container.read(signupControllerProvider).step, SignupSteps.password);
  });

  test('verifySignupOtp enters signupInProgress, updates profile, adopts session, clears secrets, advances to Step 6',
      () async {
    supaAdapter.handler = (_) => _json(200, {
          'access_token': 'supa-access',
          'refresh_token': 'supa-refresh',
          'user': {'id': 'u1', 'email': 'sam@example.edu'},
        });
    apiAdapter.handler = (o) {
      if (o.uri.path == '/api/users/me') {
        return _json(200, {'id': 'u1', 'username': 'samlee', 'displayName': 'Sam Lee'});
      }
      if (o.uri.path == '/api/auth/session/adopt') {
        return _json(200, {
          'accessToken': 'app-access',
          'refreshToken': 'app-refresh',
          'expiresIn': 3600,
          'sessionId': 'sess-1',
          'user': {'id': 'u1', 'username': 'samlee', 'displayName': 'Sam Lee'},
        });
      }
      return _json(200, {});
    };

    final sub = container.listen(signupControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final ctrl = container.read(signupControllerProvider.notifier);
    ctrl.updateDraft((_) => _completeDraft);
    ctrl.goToStep(SignupSteps.verify);

    await ctrl.verifySignupOtp('123456');

    expect(container.read(sessionStatusProvider), SessionStatus.signedIn);
    expect(container.read(signupInProgressProvider), isTrue);
    expect(container.read(signupControllerProvider).step, SignupSteps.photo);
    expect(container.read(signupControllerProvider).pendingPassword, isEmpty);
    expect(resumeStore.clearCalls, greaterThanOrEqualTo(1));
    expect(apiAdapter.calls.map((c) => c.path).toList(), ['/api/users/me', '/api/auth/session/adopt']);
  });

  test('verifySignupOtp exits signupInProgress and throws when adoptSession fails', () async {
    supaAdapter.handler = (_) => _json(200, {
          'access_token': 'supa-access',
          'refresh_token': 'supa-refresh',
          'user': {'id': 'u1', 'email': 'sam@example.edu'},
        });
    apiAdapter.handler = (o) {
      if (o.uri.path == '/api/auth/session/adopt') return _json(500, {'message': 'Adopt failed'});
      return _json(200, {'id': 'u1', 'username': 'samlee'});
    };

    final sub = container.listen(signupControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final ctrl = container.read(signupControllerProvider.notifier);
    ctrl.updateDraft((_) => _completeDraft);
    ctrl.goToStep(SignupSteps.verify);

    await expectLater(ctrl.verifySignupOtp('123456'), throwsA(isA<SignupVerificationException>()));
    expect(container.read(signupInProgressProvider), isFalse);
    expect(container.read(sessionStatusProvider), SessionStatus.signedOut);
    expect(container.read(signupControllerProvider).step, SignupSteps.verify);
  });

  test('completeSignup updates profile and sends welcome once', () async {
    supaAdapter.handler = (_) => _json(200, {
          'access_token': 'supa-access',
          'refresh_token': 'supa-refresh',
          'user': {'id': 'u1', 'email': 'sam@example.edu'},
        });
    apiAdapter.handler = (o) {
      if (o.uri.path == '/api/auth/session/adopt') {
        return _json(200, {
          'accessToken': 'app-access',
          'refreshToken': 'app-refresh',
          'expiresIn': 3600,
          'sessionId': 'sess-1',
          'user': {'id': 'u1', 'username': 'samlee', 'displayName': 'Sam Lee', 'email': 'sam@example.edu'},
        });
      }
      if (o.uri.path == '/api/users/me') {
        return _json(200, {'id': 'u1', 'username': 'samlee', 'displayName': 'Sam Lee', 'email': 'sam@example.edu'});
      }
      return _json(200, {});
    };

    final sub = container.listen(signupControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final ctrl = container.read(signupControllerProvider.notifier);
    ctrl.updateDraft((_) => _completeDraft);
    ctrl.goToStep(SignupSteps.verify);
    await ctrl.verifySignupOtp('123456');

    apiAdapter.calls.clear();
    await ctrl.completeSignup('https://api.dicebear.com/10.x/adventurer/svg?seed=Sam');
    await ctrl.completeSignup('https://api.dicebear.com/10.x/adventurer/svg?seed=Sam');
    await Future<void>.delayed(Duration.zero);

    expect(apiAdapter.calls.where((c) => c.path == '/api/users/me'), hasLength(2));
    expect(apiAdapter.calls.where((c) => c.path == '/api/auth/events/welcome'), hasLength(1));
  });

  test('saveResumeIfNeeded persists draft without password and skips when signed in', () async {
    final sub = container.listen(signupControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final ctrl = container.read(signupControllerProvider.notifier);

    // Empty name -> nothing saved.
    await ctrl.saveResumeIfNeeded();
    expect(resumeStore.saved, isNull);

    ctrl.updateDraft((_) => _completeDraft);
    ctrl.updatePasswordDraft(password: 'top-secret', confirmPassword: 'top-secret');
    ctrl.goToStep(2);

    await ctrl.saveResumeIfNeeded();
    expect(resumeStore.saved, isNotNull);
    expect(resumeStore.saved!.step, 2);
    expect(resumeStore.saved!.draft.username, 'samlee');
    expect(encodeSignupResume(resumeStore.saved!, DateTime(2026, 11, 21)), isNot(contains('top-secret')));
  });
}
