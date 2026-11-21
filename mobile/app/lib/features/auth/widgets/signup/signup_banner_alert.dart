import 'package:flutter/widgets.dart';

import '../auth_alert.dart';

@immutable
class SignupBannerAlert {
  const SignupBannerAlert({
    this.title,
    required this.message,
    required this.nonce,
    this.tone = AuthAlertTone.error,
    this.autoHide = const Duration(seconds: 4),
    this.body,
  });

  final String? title;
  final String message;
  final int nonce;
  final AuthAlertTone tone;
  final Duration? autoHide;
  final Widget? body;
}
