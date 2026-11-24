import 'package:meetifyy_api/meetifyy_api.dart';

/// User-facing copy for reauthentication and personal-email change errors
/// (`frontend/src/shared/lib/campusAccess.js`).
String describeReauthError(Object error) {
  if (error is HttpFailure) {
    final msg = _nonEmpty(error.message);
    return switch (error.code) {
      'invalid_password' => 'That password is incorrect.',
      'password_not_set' => "This account doesn't use a password. Confirm by email instead.",
      'use_password' => 'Confirm with your password.',
      'no_reauth_method' => "We can't confirm it's you from here. Contact support to make this change.",
      'invalid_code' => "That code isn't right. Check the email and try again.",
      'expired_code' => 'That code has expired. Send a new one.',
      'too_many_attempts' => 'Too many wrong codes. Send a new one and try again.',
      'rate_limited' || 'OTP_COOLDOWN' || 'OTP_RATE_LIMITED' => msg ?? _describeRateLimit(error),
      _ when error.status == 429 => msg ?? 'Too many attempts. Wait a few minutes and try again.',
      _ => msg ?? 'Something went wrong. Please try again.',
    };
  }
  if (error is NetworkFailure || error is TimeoutFailure) {
    return "We couldn't reach Meetifyy. Check your connection and try again.";
  }
  if (error is ApiFailure && error.message.isNotEmpty) return error.message;
  return "We couldn't reach Meetifyy. Check your connection and try again.";
}

String describeAccountEmailError(Object error) {
  if (error is HttpFailure) {
    final security = _describeEmailSecurityError(error);
    if (security != null) return security;
    final msg = _nonEmpty(error.message);
    return switch (error.code) {
      'email_taken' => 'That email is already used by another account.',
      'same_email' => 'That is already your login email.',
      'invalid_code' => "That code isn't right. Check the email and try again.",
      'expired_code' => 'That code has expired. Send a new one.',
      'too_many_attempts' => 'Too many wrong codes. Send a new one and try again.',
      'invalid_password' => 'Your current password is incorrect.',
      'invalid_email' => "That doesn't look like a valid email address.",
      'rate_limited' || 'OTP_COOLDOWN' || 'OTP_RATE_LIMITED' => _describeRateLimit(error),
      _ when error.status == 429 => 'Too many requests. Wait a moment and try again.',
      _ => msg ?? 'Something went wrong. Please try again.',
    };
  }
  if (error is NetworkFailure || error is TimeoutFailure) {
    return "We couldn't reach Meetifyy. Check your connection and try again.";
  }
  if (error is ApiFailure && error.message.isNotEmpty) return error.message;
  return "We couldn't reach Meetifyy. Check your connection and try again.";
}

String formatEligibleDate(DateTime? date) {
  if (date == null) return '';
  final local = date.toLocal();
  const months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final hour24 = local.hour;
  final period = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final min = local.minute.toString().padLeft(2, '0');
  return '${months[local.month - 1]} ${local.day}, ${local.year}, $hour12:$min $period';
}

String? _describeEmailSecurityError(HttpFailure error) {
  final msg = _nonEmpty(error.message);
  switch (error.code) {
    case 'email_change_cooldown':
      final when = formatEligibleDate(error.availableAt);
      return when.isNotEmpty
          ? 'For account security, you can change this email again on $when.'
          : msg ?? 'For account security, you can change this email only once every 30 days.';
    case 'reauth_required':
      return "For your security, confirm it's you again to continue.";
    case 'email_change_in_progress':
      return 'An email change is already in progress. Try again in a minute.';
    default:
      return null;
  }
}

String _describeRateLimit(HttpFailure error) {
  final retry = error.retryAfter;
  if (retry != null && retry.inSeconds > 0) {
    return 'Too many requests. Try again in ${retry.inSeconds}s.';
  }
  return 'Too many requests. Wait a moment and try again.';
}

/// User-facing copy for college-email OTP & affiliation errors (`describeCampusOtpError`).
String describeCampusOtpError(Object error) {
  if (error is HttpFailure) {
    final security = _describeEmailSecurityError(error);
    if (security != null) return security;
    final msg = _nonEmpty(error.message);
    return switch (error.code) {
      'invalid_college' =>
        'That college is not available for verification any more. Pick it again from the list.',
      'domain_mismatch' =>
        "That address isn't on this college's email domain. Use the email your college gave you.",
      'college_email_unavailable' =>
        "This college email can't be used. If it's yours, contact support.",
      'already_affiliated' =>
        'This college email is already verified on your account.',
      'invalid_code' =>
        "That code isn't right. Check the email and try again.",
      'expired_code' => 'That code has expired. Send a new one.',
      'too_many_attempts' =>
        'Too many wrong codes. Send a new one and try again.',
      'rate_limited' || 'OTP_COOLDOWN' || 'OTP_RATE_LIMITED' => _describeRateLimit(error),
      'CAMPUS_COMMUNITY_OWNER' =>
        msg ?? 'Transfer ownership of your campus communities before changing your campus.',
      'affiliation_revoked' =>
        'Your college verification was revoked by Meetifyy. Contact support if you think this is a mistake.',
      'invalid_email' => "That doesn't look like a valid email address.",
      'invalid_password' => 'Your current password is incorrect.',
      _ when error.status == 429 => 'Too many requests. Wait a moment and try again.',
      _ => msg ?? 'Something went wrong. Please try again.',
    };
  }
  if (error is NetworkFailure || error is TimeoutFailure) {
    return "We couldn't reach Meetifyy. Check your connection and try again.";
  }
  if (error is ApiFailure && error.message.isNotEmpty) return error.message;
  return "We couldn't reach Meetifyy. Check your connection and try again.";
}

/// User-facing error copy for `POST /api/auth/request-college`.
String requestCollegeErrorMessage(Object error) {
  if (error is HttpFailure) {
    if (error.status == 429) {
      return "You've already sent a few requests today. We'll be in touch, or try again tomorrow.";
    }
    final msg = _nonEmpty(error.message);
    if (error.status == 400 && msg != null && !msg.startsWith('API error')) {
      return msg;
    }
  }
  return "Couldn't send your request. Please try again.";
}

String? _nonEmpty(String value) => value.trim().isEmpty ? null : value.trim();
