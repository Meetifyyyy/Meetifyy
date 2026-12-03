import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../domain/confession_rules.dart';

enum HandleAvailabilityStatus {
  empty,
  invalid,
  reserved,
  checking,
  available,
  taken,
  limited,
  error,
}

@immutable
class HandleSetupState {
  const HandleSetupState({
    this.handle = '',
    this.availability = HandleAvailabilityStatus.empty,
    this.invalidReason,
    this.submitError,
    this.submitting = false,
    this.suggestions = const <String>[],
  });

  final String handle;
  final HandleAvailabilityStatus availability;
  final HandleValidationReason? invalidReason;
  final String? submitError;
  final bool submitting;
  final List<String> suggestions;

  bool get canSubmit =>
      availability == HandleAvailabilityStatus.available && !submitting;
}

final handleSetupProvider =
    NotifierProvider.autoDispose<HandleSetupController, HandleSetupState>(
  HandleSetupController.new,
);

/// Owns anonymous `@handle` validation, 350 ms debounced availability check,
/// suggestions, and `POST /api/confessions/profile`.
class HandleSetupController extends Notifier<HandleSetupState> {
  Timer? _debounce;
  int _checkToken = 0;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  HandleSetupState build() {
    ref.onDispose(() {
      _debounce?.cancel();
      _debounce = null;
    });
    return HandleSetupState(suggestions: suggestHandles(3));
  }

  void shuffleSuggestions() {
    state = HandleSetupState(
      handle: state.handle,
      availability: state.availability,
      invalidReason: state.invalidReason,
      submitError: state.submitError,
      submitting: state.submitting,
      suggestions: suggestHandles(3),
    );
  }

  void setHandle(String raw) {
    final clean = stripHandleInput(raw);
    _debounce?.cancel();
    _checkToken++;

    if (clean.isEmpty) {
      state = HandleSetupState(
        handle: '',
        availability: HandleAvailabilityStatus.empty,
        suggestions: state.suggestions,
      );
      return;
    }

    final check = validateConfessionHandle(clean);
    if (!check.ok) {
      state = HandleSetupState(
        handle: clean,
        availability: check.reason == HandleValidationReason.reserved
            ? HandleAvailabilityStatus.reserved
            : HandleAvailabilityStatus.invalid,
        invalidReason: check.reason,
        suggestions: state.suggestions,
      );
      return;
    }

    state = HandleSetupState(
      handle: clean,
      availability: HandleAvailabilityStatus.checking,
      suggestions: state.suggestions,
    );
    final token = _checkToken;
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (ref.mounted) unawaited(_runCheck(clean, token));
    });
  }

  Future<void> _runCheck(String handle, int token) async {
    try {
      final res = await _api.confessions.checkHandleAvailability(handle);
      if (!ref.mounted || token != _checkToken) return;
      final HandleAvailabilityStatus nextStatus;
      if (res.available) {
        nextStatus = HandleAvailabilityStatus.available;
      } else {
        nextStatus = switch (res.reason) {
          'reserved' => HandleAvailabilityStatus.reserved,
          'taken' => HandleAvailabilityStatus.taken,
          'invalid' => HandleAvailabilityStatus.invalid,
          _ => HandleAvailabilityStatus.taken,
        };
      }
      state = HandleSetupState(
        handle: state.handle,
        availability: nextStatus,
        submitError: state.submitError,
        submitting: state.submitting,
        suggestions: state.suggestions,
      );
    } on HttpFailure catch (err) {
      if (!ref.mounted || token != _checkToken) return;
      state = HandleSetupState(
        handle: state.handle,
        availability: err.status == 429
            ? HandleAvailabilityStatus.limited
            : HandleAvailabilityStatus.error,
        suggestions: state.suggestions,
      );
    } on Object {
      if (!ref.mounted || token != _checkToken) return;
      state = HandleSetupState(
        handle: state.handle,
        availability: HandleAvailabilityStatus.error,
        suggestions: state.suggestions,
      );
    }
  }

  Future<({ConfessionProfile? profile, bool alreadyExisted, String? toastError})>
      submit() async {
    final handle = state.handle.trim();
    if (!validateConfessionHandle(handle).ok || state.submitting) {
      return (profile: null, alreadyExisted: false, toastError: null);
    }
    state = HandleSetupState(
      handle: state.handle,
      availability: state.availability,
      invalidReason: state.invalidReason,
      submitting: true,
      suggestions: state.suggestions,
    );
    try {
      // Read first: the account could change while the request is out.
      final uid = ref.read(sessionControllerProvider).user?.id;
      final profile = await _api.confessions.createProfile(handle);
      if (uid != null && uid.isNotEmpty) {
        // Store ONLY a boolean presence hint; NEVER persist the handle string.
        unawaited(
          ref.read(localFlagsProvider).writeString(hasProfileFlagKey(uid), '1'),
        );
      }
      if (ref.mounted) {
        state = HandleSetupState(
          handle: state.handle,
          availability: state.availability,
          submitting: false,
          suggestions: state.suggestions,
        );
      }
      return (profile: profile, alreadyExisted: false, toastError: null);
    } on HttpFailure catch (err) {
      if (!ref.mounted) {
        return (profile: null, alreadyExisted: false, toastError: null);
      }
      if (err.code == 'profile_exists') {
        return (profile: null, alreadyExisted: true, toastError: null);
      }
      final String? inlineErr = switch (err.code) {
        'handle_taken' => 'Someone just took that one. Try another.',
        'handle_invalid' => "That name isn't allowed. Try another.",
        'rate_limited' => err.message.isNotEmpty
            ? err.message
            : 'Too many tries. Wait a moment.',
        _ when err.status == 429 => err.message.isNotEmpty
            ? err.message
            : 'Too many tries. Wait a moment.',
        _ => null,
      };
      state = HandleSetupState(
        handle: state.handle,
        availability: state.availability,
        submitError: inlineErr,
        submitting: false,
        suggestions: state.suggestions,
      );
      return (
        profile: null,
        alreadyExisted: false,
        toastError: inlineErr == null
            ? (err.message.isNotEmpty
                ? err.message
                : "Couldn't save your name. Try again.")
            : null,
      );
    } on Object {
      if (ref.mounted) {
        state = HandleSetupState(
          handle: state.handle,
          availability: state.availability,
          submitting: false,
          suggestions: state.suggestions,
        );
      }
      return (
        profile: null,
        alreadyExisted: false,
        toastError: "Couldn't save your name. Try again.",
      );
    }
  }
}
