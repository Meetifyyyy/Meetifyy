import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/verification_state.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

CurrentUser _user(Object? status) => CurrentUser.fromJson({
      'id': 'u1',
      'username': 'sam',
      'verificationStatus': ?status,
    });

void main() {
  group('verificationOfSession: not verified is known, never assumed', () {
    test('verified, fresh or from the saved profile', () {
      expect(verificationOfSession(SessionState.signedIn(_user('VERIFIED'))), VerificationState.verified);
      expect(
        verificationOfSession(SessionState.signedIn(_user('VERIFIED'), fromCache: true)),
        VerificationState.verified,
      );
      expect(verificationOfSession(SessionState.signedIn(_user(' verified '))), VerificationState.verified);
    });

    test('loading and signed out are unknown, never notVerified', () {
      expect(verificationOfSession(SessionState.initializing), VerificationState.unknown);
      expect(verificationOfSession(SessionState.signedOut), VerificationState.unknown);
    });

    test('a missing status field is unknown', () {
      expect(verificationOfSession(SessionState.signedIn(_user(null))), VerificationState.unknown);
      expect(verificationOfSession(SessionState.signedIn(_user(''))), VerificationState.unknown);
    });

    test('a saved "not verified" is unconfirmed until the server answers', () {
      expect(
        verificationOfSession(SessionState.signedIn(_user('UNVERIFIED'), fromCache: true)),
        VerificationState.unknown,
      );
      expect(
        verificationOfSession(SessionState.signedIn(_user('PENDING'), fromCache: true)),
        VerificationState.unknown,
      );
    });

    test('the server saying so is notVerified', () {
      for (final status in ['UNVERIFIED', 'PENDING', 'REJECTED', 'RESUBMISSION_REQUIRED']) {
        expect(
          verificationOfSession(SessionState.signedIn(_user(status))),
          VerificationState.notVerified,
          reason: status,
        );
      }
      expect(VerificationState.notVerified.isKnownNotVerified, isTrue);
      expect(VerificationState.unknown.isKnownNotVerified, isFalse);
    });
  });

  test('the provider follows the session', () {
    final c = ProviderContainer.test(
      overrides: [initialSessionProvider.overrideWithValue(SessionState.initializing)],
    );
    expect(c.read(verificationStateProvider), VerificationState.unknown);
  });
}
