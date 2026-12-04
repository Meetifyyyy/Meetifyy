import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';
import '../../../core/session/signup_in_progress.dart';
import '../../../core/storage/app_directories.dart';
import '../../../shared/validation/email_format.dart';
import '../domain/signup_draft.dart';
import 'signup_resume.dart';

enum SignupInitOutcome { sent, alreadyPending }

class SignupVerificationException implements Exception {
  const SignupVerificationException(this.message);
  final String message;

  @override
  String toString() => message;
}

final signupResumeStoreProvider = Provider<SignupResumeStore>(
  (ref) => FileSignupResumeStore(directory: ref.watch(appSupportDirectoryProvider)),
);

class PendingSignupResumeNotifier extends Notifier<SignupResume?> {
  @override
  SignupResume? build() => null;

  void setResume(SignupResume resume) => state = resume;

  void clear() {
    if (state != null) state = null;
  }
}

final pendingSignupResumeProvider = NotifierProvider<PendingSignupResumeNotifier, SignupResume?>(
  PendingSignupResumeNotifier.new,
);

@immutable
class SignupState {
  const SignupState({
    this.step = 1,
    this.slideDirection = 1,
    this.draft = const SignupDraft(),
    this.finishing = false,
    this.finishingAvatar = '',
    this.pendingEmail = '',
    this.pendingPassword = '',
    this.passwordDraft = '',
    this.confirmPasswordDraft = '',
    this.agreedDraft = false,
  });

  final int step;
  final int slideDirection;
  final SignupDraft draft;
  final bool finishing;
  final String finishingAvatar;
  final String pendingEmail;

  // Kept strictly in memory for the current flow; never serialized.
  final String pendingPassword;
  final String passwordDraft;
  final String confirmPasswordDraft;
  final bool agreedDraft;

  SignupState copyWith({
    int? step,
    int? slideDirection,
    SignupDraft? draft,
    bool? finishing,
    String? finishingAvatar,
    String? pendingEmail,
    String? pendingPassword,
    String? passwordDraft,
    String? confirmPasswordDraft,
    bool? agreedDraft,
  }) =>
      SignupState(
        step: step ?? this.step,
        slideDirection: slideDirection ?? this.slideDirection,
        draft: draft ?? this.draft,
        finishing: finishing ?? this.finishing,
        finishingAvatar: finishingAvatar ?? this.finishingAvatar,
        pendingEmail: pendingEmail ?? this.pendingEmail,
        pendingPassword: pendingPassword ?? this.pendingPassword,
        passwordDraft: passwordDraft ?? this.passwordDraft,
        confirmPasswordDraft: confirmPasswordDraft ?? this.confirmPasswordDraft,
        agreedDraft: agreedDraft ?? this.agreedDraft,
      );
}

class SignupController extends Notifier<SignupState> {
  bool _welcomeSent = false;

  @override
  SignupState build() {
    ref.listen<SessionStatus>(sessionStatusProvider, (_, next) {
      if (next == SessionStatus.signedIn && ref.read(signupInProgressProvider)) {
        unawaited(ref.read(signupResumeStoreProvider).clear());
        if (!state.finishing && state.step < SignupSteps.photo) {
          state = state.copyWith(step: SignupSteps.photo, slideDirection: 1);
        }
      }
    });

    // Mock and debug builds only: a screen picked from the opening screen's
    // preview menu (compiled out of every release build).
    if (AppConfig.localhostAllowed) {
      final preview = ref.read(signupPreviewProvider);
      if (preview != null) {
        unawaited(Future<void>.microtask(() {
          if (ref.mounted) ref.read(signupPreviewProvider.notifier).set(null);
        }));
        return SignupState(
          step: preview.step.clamp(1, SignupSteps.total),
          finishing: preview.finishing,
          draft: _previewDraft,
        );
      }
    }

    final pending = ref.read(pendingSignupResumeProvider);
    if (pending != null) {
      unawaited(
        Future<void>.microtask(() {
          if (ref.mounted) ref.read(pendingSignupResumeProvider.notifier).clear();
        }),
      );
    }

    final signedIn = ref.read(sessionStatusProvider) == SessionStatus.signedIn;
    if (signedIn && ref.read(signupInProgressProvider)) {
      return const SignupState(step: SignupSteps.photo);
    }

    if (pending != null) {
      final maxAllowed = math.min(pending.draft.firstIncompleteStep, SignupSteps.verify);
      final clampedStep = pending.step.clamp(1, maxAllowed);
      return SignupState(
        step: clampedStep,
        draft: pending.draft,
        pendingEmail: pending.pendingEmail,
      );
    }

    return const SignupState();
  }

  void updateDraft(SignupDraft Function(SignupDraft current) transform) {
    state = state.copyWith(draft: transform(state.draft));
  }

  void updatePasswordDraft({String? password, String? confirmPassword, bool? agreed}) {
    state = state.copyWith(
      passwordDraft: password,
      confirmPasswordDraft: confirmPassword,
      agreedDraft: agreed,
    );
  }

  void nextStep() {
    goToStep(state.step + 1);
  }

  void prevStep() {
    if (state.finishing || state.step >= SignupSteps.total) return;
    goToStep(state.step - 1);
  }

  void goToStep(int target) {
    final signedIn = ref.read(sessionStatusProvider) == SessionStatus.signedIn;
    final int clamped;
    if (signedIn) {
      clamped = SignupSteps.photo;
    } else {
      final maxPreAuth = math.min(state.draft.firstIncompleteStep, SignupSteps.verify);
      clamped = target.clamp(1, maxPreAuth);
    }
    final dir = clamped > state.step ? 1 : (clamped < state.step ? -1 : 0);
    state = state.copyWith(step: clamped, slideDirection: dir);
  }

  Future<SignupInitOutcome> initiateSignup({required String password}) async {
    final draft = state.draft;
    final email = normalizeEmail(draft.email);
    state = state.copyWith(
      passwordDraft: password,
      agreedDraft: true,
    );

    if (email.isNotEmpty && email == state.pendingEmail && password == state.pendingPassword) {
      nextStep();
      return SignupInitOutcome.sent;
    }

    final body = <String, Object?>{
      'email': email,
      'password': password,
      'displayName': draft.displayName,
      'username': draft.username,
      'birthday': draft.birthday,
      'firstName': draft.firstName,
      'lastName': draft.lastName,
      if (draft.gender.isNotEmpty) 'gender': draft.gender,
    };

    final authApi = ref.read(apiProvider).auth;
    try {
      await authApi.signup(body);
    } on HttpFailure catch (error) {
      if (error.status == 400 && draft.gender.isNotEmpty && RegExp(r'gender', caseSensitive: false).hasMatch(error.message)) {
        final withoutGender = Map<String, Object?>.of(body)..remove('gender');
        try {
          await authApi.signup(withoutGender);
        } on HttpFailure catch (retryError) {
          if (_isAlreadyPending(retryError)) return SignupInitOutcome.alreadyPending;
          rethrow;
        }
      } else if (_isAlreadyPending(error)) {
        return SignupInitOutcome.alreadyPending;
      } else {
        rethrow;
      }
    }

    state = state.copyWith(pendingEmail: email, pendingPassword: password);
    nextStep();
    return SignupInitOutcome.sent;
  }

  bool _isAlreadyPending(HttpFailure error) =>
      error.status == 409 || RegExp(r'already pending', caseSensitive: false).hasMatch(error.message);

  Future<void> resendSignupOtp() async {
    await ref.read(apiProvider).auth.resendSignupCode(normalizeEmail(state.draft.email));
  }

  /// Verifies the emailed code and hands the account over (CLAUDE.md §9b:
  /// profile before session, the provider's token passed explicitly, signed in
  /// only once `session/adopt` succeeded).
  ///
  /// Everything the hand-over needs is read before the first await: once the
  /// code is verified the account exists, so the profile and the session must
  /// be completed even if the sign-up screen (and this auto-dispose
  /// controller) is gone by the time the provider answers. Only this
  /// controller's own state waits for `ref.mounted`.
  Future<void> verifySignupOtp(String code) async {
    final draft = state.draft;
    final password = state.pendingPassword;
    final email = normalizeEmail(draft.email);
    final supabase = ref.read(supabaseAuthProvider);
    final api = ref.read(apiProvider);
    final session = ref.read(sessionControllerProvider.notifier);
    final inProgress = ref.read(signupInProgressProvider.notifier);
    final resumeStore = ref.read(signupResumeStoreProvider);

    final providerSession = await supabase.verifySignup(email: email, token: code);

    inProgress.enter();

    try {
      await api.users.updateMe({
        'firstName': draft.firstName,
        'lastName': draft.lastName,
        'displayName': draft.displayName,
        'username': draft.username,
        'birthday': draft.birthday,
        if (draft.gender.isNotEmpty) 'gender': draft.gender,
        if (draft.course.isNotEmpty) 'course': draft.course,
        if (draft.branch.isNotEmpty) 'branch': draft.branch,
        if (draft.passingYear != null) 'passingYear': draft.passingYear,
      }, bearer: providerSession.accessToken);
    } on Object {
      // Best effort: session/adopt runs syncProfile on the server as well.
    }

    try {
      await session.adoptSignup(
        refreshToken: providerSession.refreshToken,
        bearer: providerSession.accessToken,
        password: password,
      );
    } on Object {
      inProgress.exit();
      throw const SignupVerificationException(
        'Your email is verified, but we could not sign you in. Please sign in with your email and password.',
      );
    }

    await resumeStore.clear();
    if (!ref.mounted) return;
    state = state.copyWith(
      step: SignupSteps.photo,
      slideDirection: 1,
      pendingPassword: '',
      passwordDraft: '',
      confirmPasswordDraft: '',
    );
  }

  void startFinishing(String chosenAvatar) {
    if (state.finishing) return;
    final clean = chosenAvatar.trim().isEmpty ? '' : MediaRefs.normalizeDicebear(chosenAvatar.trim());
    state = state.copyWith(
      finishing: true,
      finishingAvatar: clean,
      slideDirection: 0,
    );
  }

  Future<void> completeSignup(String avatar) async {
    // Read before awaiting, for the same reason as verifySignupOtp: the
    // local profile must learn profileCompleted even if this controller is
    // disposed while the server answers, or the completion gate would return.
    final api = ref.read(apiProvider);
    final session = ref.read(sessionControllerProvider.notifier);
    final draftEmail = state.draft.email;
    try {
      final clean = avatar.trim().isEmpty ? '' : MediaRefs.normalizeDicebear(avatar.trim());
      final updated = await api.users.updateMe({
        if (clean.isNotEmpty) 'avatar': clean,
        'profileCompleted': true,
      });

      final prev = session.state.user;
      final merged = prev != null
          ? prev.copyWithJson({...updated.json, 'profileCompleted': true})
          : updated.copyWithJson({'profileCompleted': true});
      await session.profileUpdated(merged);

      if (!_welcomeSent) {
        _welcomeSent = true;
        final email = merged.email ?? draftEmail;
        final name = merged.displayName ?? merged.username;
        if (email.isNotEmpty && name.isNotEmpty) {
          unawaited(api.auth.welcome(email: email, name: name).catchError((Object _) {}));
        }
      }
    } on Object {
      // Account exists once verified; finishing touches never trap the user here.
    }
  }

  Future<void> saveResumeIfNeeded() async {
    final signedIn = ref.read(sessionStatusProvider) == SessionStatus.signedIn;
    if (signedIn || state.finishing || state.draft.firstName.trim().isEmpty) return;
    await ref.read(signupResumeStoreProvider).save(
          SignupResume(
            step: state.step,
            draft: state.draft,
            pendingEmail: state.pendingEmail,
          ),
        );
  }

  Future<void> clearSignupData() async {
    await ref.read(signupResumeStoreProvider).clear();
    ref.read(signupInProgressProvider.notifier).exit();
    if (ref.mounted) {
      state = const SignupState();
    }
  }
}

final signupControllerProvider =
    NotifierProvider.autoDispose<SignupController, SignupState>(SignupController.new);

/// Mock and debug builds only ([AppConfig.localhostAllowed], a compile-time
/// constant, so every release build drops it): the sign-up screen the
/// opening screen's preview menu asked for. Kept alive across the route
/// change, because [signupControllerProvider] is auto-disposed and would
/// forget it; the controller reads it once when it starts and clears it.
final signupPreviewProvider =
    NotifierProvider<SignupPreviewNotifier, ({int step, bool finishing})?>(SignupPreviewNotifier.new);

class SignupPreviewNotifier extends Notifier<({int step, bool finishing})?> {
  @override
  ({int step, bool finishing})? build() => null;

  void set(({int step, bool finishing})? value) {
    if (!AppConfig.localhostAllowed) return;
    state = value;
  }
}

/// A sample answer for every step before the one being previewed.
const _previewDraft = SignupDraft(
  firstName: 'Ananya',
  lastName: 'Sharma',
  email: 'ananya@example.com',
  username: 'ananya',
  birthday: '2005-03-14',
  gender: 'female',
  course: 'B.Tech',
  branch: 'Computer Science',
  passingYear: 2027,
);
