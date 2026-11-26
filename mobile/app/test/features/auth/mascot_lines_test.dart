import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/auth/widgets/signup/step_password.dart';
import 'package:meetifyy/features/auth/widgets/signup/step_verify.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// The mascot answers each kind of failure in its own voice (owner,
/// 2026-11-26), and never with an em dash.
void main() {
  const network = NetworkFailure('x');
  const limited = HttpFailure(status: 429, message: 'Too many');
  const wrong = HttpFailure(status: 401, message: 'Invalid');
  const expired = HttpFailure(status: 403, code: 'otp_expired', message: 'Token has expired or is invalid');
  const taken = HttpFailure(status: 409, message: 'Exists');

  test('login: a different line for wrong details, no connection, too many tries', () {
    final lines = {
      LoginScreen.mascotLineFor(wrong),
      LoginScreen.mascotLineFor(network),
      LoginScreen.mascotLineFor(limited),
      LoginScreen.mascotLineFor(const HttpFailure(status: 500, message: 'API error 500')),
    };
    expect(lines, hasLength(4));
  });

  test('code step: wrong, expired, offline, too many and a failed resend each differ', () {
    final lines = {
      verifyMascotLine(wrong),
      verifyMascotLine(expired),
      verifyMascotLine(network),
      verifyMascotLine(limited),
      verifyMascotLine(wrong, resend: true),
    };
    expect(lines, hasLength(5));
    expect(verifyMascotLine(expired), contains('resend'));
  });

  test('account creation: offline, too many, email taken, other', () {
    expect({signupMascotLine(network), signupMascotLine(limited), signupMascotLine(taken), signupMascotLine(wrong)}, hasLength(4));
  });

  test('no em dash in any line', () {
    final all = [
      LoginScreen.mascotIdle,
      LoginScreen.mascotLoggingIn,
      LoginScreen.mascotNeedUser,
      LoginScreen.mascotNeedPassword,
      for (final f in [network, limited, wrong, expired, taken]) ...[
        LoginScreen.mascotLineFor(f),
        verifyMascotLine(f),
        verifyMascotLine(f, resend: true),
        signupMascotLine(f),
      ],
    ];
    for (final line in all) {
      expect(line, isNot(contains('—')), reason: line);
    }
  });
}
