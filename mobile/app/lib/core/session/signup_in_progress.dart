import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Holds whether the signed-in user is still inside Sign-up steps 5-6 (or the
/// finishing hand-off) so route guards keep them on `/signup` until completion.
class SignupInProgressNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void enter() {
    if (!state) state = true;
  }

  void exit() {
    if (state) state = false;
  }
}

final signupInProgressProvider =
    NotifierProvider<SignupInProgressNotifier, bool>(SignupInProgressNotifier.new);
