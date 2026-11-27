import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The visible half of signing out (shared/lib/signOutFlow.js): a "Logging
/// out" cover over the page, held until the login screen has painted under it.
///
///   covering    the cover fades in over the page that is still there
///   clearing    the session ends and every cache is emptied, under the cover
///   navigating  the cover's host goes to /login and waits for it to paint
///   revealing   the cover fades out over the login screen
///   idle
///
/// A session refused by the server (sessionRefused) shows no cover, as on the
/// web: only a sign-out the user asked for does.
enum SignOutPhase { idle, covering, clearing, navigating, revealing }

final signOutFlowProvider = NotifierProvider<SignOutFlow, SignOutPhase>(SignOutFlow.new);

class SignOutFlow extends Notifier<SignOutPhase> {
  /// `COVER_FADE_MS` (signOutFlow.js): both the fade in and the fade out.
  static const coverFade = Duration(milliseconds: 160);

  /// `MIN_VISIBLE_MS` (SignOutOverlay.jsx): a fast sign-out does not flash it.
  static const minVisible = Duration(milliseconds: 650);

  /// `SIGN_OUT_WAIT_CAP_MS` (AuthContext.jsx): the longest the cover waits
  /// for the server to confirm. The device is signed out either way.
  static const serverWaitCap = Duration(milliseconds: 2500);

  DateTime _startedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// When the cover went up.
  DateTime get startedAt => _startedAt;

  @override
  SignOutPhase build() => SignOutPhase.idle;

  bool get active => state != SignOutPhase.idle;

  /// Two frames at 60 Hz: the web waits two animation frames before timing
  /// the fade, so the cover is committed and painted first.
  static const _firstPaint = Duration(milliseconds: 34);

  /// Puts the cover up. Completes once it is opaque (first paint plus the
  /// fade), so nothing torn down after this can be seen. Timer-based, not
  /// frame-based, so a sign-out never waits on a frame nobody schedules.
  Future<void> begin() async {
    _startedAt = DateTime.now();
    state = SignOutPhase.covering;
    await Future<void>.delayed(_firstPaint + coverFade);
    if (state == SignOutPhase.covering) state = SignOutPhase.clearing;
  }

  /// The session is gone and the caches are empty: the host navigates.
  void cleared() {
    if (state == SignOutPhase.covering || state == SignOutPhase.clearing) state = SignOutPhase.navigating;
  }

  /// The login screen has painted: fade the cover out.
  void reveal() {
    if (state == SignOutPhase.navigating) state = SignOutPhase.revealing;
  }

  /// The fade out has finished.
  void end() {
    if (state == SignOutPhase.revealing) state = SignOutPhase.idle;
  }
}
