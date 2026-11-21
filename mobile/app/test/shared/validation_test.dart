import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/domain/password_rules.dart';
import 'package:meetifyy/shared/academics/academic_catalog.dart';
import 'package:meetifyy/shared/account/account_errors.dart';
import 'package:meetifyy/shared/users/dicebear.dart';
import 'package:meetifyy/shared/validation/date_of_birth.dart';
import 'package:meetifyy/shared/validation/email_format.dart';
import 'package:meetifyy/shared/validation/gender.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

void main() {
  test('email format validation matches web rules', () {
    expect(checkEmailFormat(''), EmailFormat.required);
    expect(checkEmailFormat('  alice@'), EmailFormat.invalid);
    expect(checkEmailFormat('alice@sub.domain.co'), EmailFormat.valid);
    expect(normalizeEmail('  Alice@Example.EDU '), 'alice@example.edu');
  });

  test('date of birth validation checks leap years and 18th birthday boundary', () {
    final today = DateTime(2026, 6, 15);
    expect(validateDob('2008', '6', '15', today: today).date, '2008-06-15');
    expect(validateDob('2008', '6', '16', today: today).error, 'You must be at least 18 years old.');
    expect(validateDob('2001', '2', '29', today: today).error, 'February has only 28 days in 2001.');
    expect(validateDob('2004', '2', '29', today: today).date, '2004-02-29');
    expect(validateDob('2000', '4', '31', today: today).error, 'April has only 30 days.');
  });

  test('gender options and validity check match server enum', () {
    expect(isValidGender('MALE'), isTrue);
    expect(isValidGender('PREFER_NOT_TO_SAY'), isTrue);
    expect(isValidGender('OTHER'), isFalse);
    expect(genderOptions, hasLength(4));
  });

  test('password rules enforce 8 char minimum and 72 UTF-8 byte maximum', () {
    expect(PasswordRules.validate(''), 'Password is required.');
    expect(PasswordRules.validate('short'), 'Password must be at least 8 characters.');
    expect(PasswordRules.validate('aaaaaaaa'), isNull);
    // 19 four-byte emojis = 76 UTF-8 bytes (> 72), even though length == 19.
    expect(PasswordRules.validate('😀' * 19), "Password can't exceed 72 characters.");
    expect(PasswordRules.validate('😀' * 18), isNull);
  });

  test('academic catalog sanitizes invalid combinations and validates choice', () {
    final courses = Course.listFrom({
      'courses': [
        {
          'id': 'btech',
          'name': 'B.Tech',
          'branches': [
            {'id': 'cse', 'name': 'CSE'},
          ],
        },
      ],
    });
    final sanitized = sanitizeAcademicChoice(
      courses,
      (course: 'btech', branch: 'mech', passingYear: 2028),
      nowYear: 2026,
    );
    expect(sanitized.course, 'btech');
    expect(sanitized.branch, '');
    expect(validateAcademicChoice(courses, sanitized, nowYear: 2026), AcademicErrors.branchRequired);
  });

  test('dicebear utilities produce deterministic urls and expected collections', () {
    final a1 = getDeterministicUserAvatar('user-42');
    final a2 = getDeterministicUserAvatar('user-42');
    expect(a1, a2);
    expect(a1, startsWith('https://api.dicebear.com/10.x/adventurer/svg?'));
    expect(generateRandomAvatarSet(count: 5), hasLength(5));
    expect(generateAvatarCollection(countPerStyle: 4), hasLength(24));
    expect(generateCategoryAvatars('voxel-art', count: 20), hasLength(20));
  });

  test('account error formatters map server error codes clearly', () {
    expect(
      describeReauthError(const HttpFailure(status: 400, message: 'bad', code: 'invalid_password')),
      'That password is incorrect.',
    );
    expect(
      describeAccountEmailError(const HttpFailure(status: 409, message: 'taken', code: 'email_taken')),
      'That email is already used by another account.',
    );
    expect(
      describeAccountEmailError(
        HttpFailure(
          status: 429,
          message: 'cooldown',
          code: 'email_change_cooldown',
          availableAt: DateTime(2026, 12, 1, 14, 30),
        ),
      ),
      startsWith('For account security, you can change this email again on '),
    );
  });
}
