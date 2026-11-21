import 'package:flutter/foundation.dart';

/// The six steps, in the order the backend needs them (SignupContext.jsx):
/// hello (name, email) → profile (username, birthday, gender) → studies
/// (course, branch, year) → password (creates the account and sends the code)
/// → verify (signed in) → photo (optional).
abstract final class SignupSteps {
  static const total = 6;
  static const password = 4;
  static const verify = 5;
  static const photo = 6;

  /// signupSteps.js, for the step rail and screen readers.
  static const titles = ['Say hello', 'Your profile', 'College', 'Password', 'Verify', 'Photo'];
}

/// What the person has answered so far. Never holds the password: that stays
/// in the controller's memory (SignupContext.jsx keeps it out of storage).
@immutable
class SignupDraft {
  const SignupDraft({
    this.firstName = '',
    this.lastName = '',
    this.email = '',
    this.username = '',
    this.birthday = '',
    this.gender = '',
    this.course = '',
    this.branch = '',
    this.passingYear,
    this.avatar = '',
  });

  final String firstName;
  final String lastName;
  final String email;
  final String username;

  /// `YYYY-MM-DD`.
  final String birthday;
  final String gender;
  final String course;
  final String branch;
  final int? passingYear;
  final String avatar;

  String get displayName => '$firstName $lastName'.trim();

  /// The first step whose answers are missing; a resume never lands past it.
  int get firstIncompleteStep {
    if (firstName.isEmpty || email.isEmpty) return 1;
    if (username.isEmpty || birthday.isEmpty || gender.isEmpty) return 2;
    if (course.isEmpty || branch.isEmpty || passingYear == null) return 3;
    return SignupSteps.total;
  }

  SignupDraft copyWith({
    String? firstName,
    String? lastName,
    String? email,
    String? username,
    String? birthday,
    String? gender,
    String? course,
    String? branch,
    int? passingYear,
    bool clearPassingYear = false,
    String? avatar,
  }) =>
      SignupDraft(
        firstName: firstName ?? this.firstName,
        lastName: lastName ?? this.lastName,
        email: email ?? this.email,
        username: username ?? this.username,
        birthday: birthday ?? this.birthday,
        gender: gender ?? this.gender,
        course: course ?? this.course,
        branch: branch ?? this.branch,
        passingYear: clearPassingYear ? null : passingYear ?? this.passingYear,
        avatar: avatar ?? this.avatar,
      );

  Map<String, Object?> toJson() => {
        'firstName': firstName,
        'lastName': lastName,
        'email': email,
        'username': username,
        'birthday': birthday,
        'gender': gender,
        'course': course,
        'branch': branch,
        'passingYear': passingYear,
        'avatar': avatar,
      };

  /// Reads a stored draft; anything sensitive in it is ignored, and a year
  /// stored as text is read as a number (SignupContext.jsx restore).
  factory SignupDraft.fromJson(Map<String, Object?> json) {
    String text(String key) => switch (json[key]) {
          final String value => value,
          _ => '',
        };
    final year = switch (json['passingYear'] ?? json['currentYear']) {
      final int value => value,
      final String value when RegExp(r'^\d+$').hasMatch(value) => int.parse(value),
      _ => null,
    };
    final course = text('course');
    return SignupDraft(
      firstName: text('firstName'),
      lastName: text('lastName'),
      email: text('email'),
      username: text('username'),
      birthday: text('birthday'),
      gender: text('gender'),
      course: course,
      branch: course.isEmpty ? '' : text('branch'),
      passingYear: year,
      avatar: text('avatar'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SignupDraft &&
      other.firstName == firstName &&
      other.lastName == lastName &&
      other.email == email &&
      other.username == username &&
      other.birthday == birthday &&
      other.gender == gender &&
      other.course == course &&
      other.branch == branch &&
      other.passingYear == passingYear &&
      other.avatar == avatar;

  @override
  int get hashCode => Object.hash(firstName, lastName, email, username, birthday, gender, course, branch, passingYear, avatar);
}
