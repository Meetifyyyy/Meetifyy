import 'dart:convert';

/// The password rules the server applies (auth/shared/passwordRules.js):
/// at least 8 characters and at most 72 bytes of UTF-8 (bcrypt's limit,
/// counted in bytes so an emoji password is not cut silently).
abstract final class PasswordRules {
  static const minLength = 8;
  static const maxBytes = 72;

  /// The message for [password], or null when it is acceptable.
  static String? validate(String password) {
    if (password.isEmpty) return 'Password is required.';
    if (password.length < minLength) return 'Password must be at least $minLength characters.';
    if (utf8.encode(password).length > maxBytes) return "Password can't exceed $maxBytes characters.";
    return null;
  }
}
