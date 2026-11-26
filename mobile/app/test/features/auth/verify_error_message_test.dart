import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/application/signup_controller.dart';
import 'package:meetifyy/features/auth/widgets/signup/step_verify.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// A failed code check shows words, never an exception printing itself
/// (it read "HttpFailure(403, otp_expired): Token has expired or is invalid").
void main() {
  test('the server message for a rejected code, not the HttpFailure text', () {
    final msg = verifyErrorMessage(const HttpFailure(status: 403, code: 'otp_expired', message: 'Token has expired or is invalid'));
    expect(msg, 'Token has expired or is invalid');
    expect(msg, isNot(contains('HttpFailure')));
  });

  test('connection failures, our own errors and the rest', () {
    expect(verifyErrorMessage(const NetworkFailure('x')), contains('Check your connection'));
    expect(verifyErrorMessage(const SignupVerificationException('Please sign in again.')), 'Please sign in again.');
    expect(verifyErrorMessage(StateError('boom')), 'Incorrect code. Please try again.');
    expect(verifyErrorMessage(const HttpFailure(status: 500, message: 'API error 500')), 'Incorrect code. Please try again.');
  });
}
