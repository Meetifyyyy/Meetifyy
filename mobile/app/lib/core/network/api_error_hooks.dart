import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Backend 403 `code` emitted when an unverified account triggers a gated action
/// (`frontend/src/core/api/verificationRequired.js`).
const String verificationRequiredCode = 'VERIFICATION_REQUIRED';

@immutable
class VerificationPromptState {
  const VerificationPromptState({
    this.open = false,
    this.reason = defaultReason,
    this.epoch = 0,
  });

  static const String defaultReason = 'Verify your account to continue.';
  static const String forbiddenReason =
      'Verify your account to do this. A quick live selfie is all it takes.';

  final bool open;
  final String reason;
  final int epoch;

  VerificationPromptState copyWith({bool? open, String? reason, int? epoch}) =>
      VerificationPromptState(
        open: open ?? this.open,
        reason: reason ?? this.reason,
        epoch: epoch ?? this.epoch,
      );
}

class VerificationPromptController extends Notifier<VerificationPromptState> {
  @override
  VerificationPromptState build() => const VerificationPromptState();

  void open([String? reason]) {
    final trimmed = reason?.trim();
    final nextReason = (trimmed == null || trimmed.isEmpty)
        ? VerificationPromptState.defaultReason
        : trimmed;
    state = VerificationPromptState(
      open: true,
      reason: nextReason,
      epoch: state.epoch + 1,
    );
  }

  void close() {
    if (!state.open) return;
    state = state.copyWith(open: false);
  }
}

final verificationPromptProvider =
    NotifierProvider<VerificationPromptController, VerificationPromptState>(
  VerificationPromptController.new,
);

/// Maps a 403 API error `code` to an app-wide prompt where applicable.
bool handleForbiddenCode(Ref ref, String code) {
  if (code != verificationRequiredCode) return false;
  ref.read(verificationPromptProvider.notifier).open(VerificationPromptState.forbiddenReason);
  return true;
}
