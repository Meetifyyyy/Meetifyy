import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../session/session_controller.dart';
import '../session/session_status.dart';

/// Backend 403 `code` emitted when an unverified account triggers a gated action
/// (`frontend/src/core/api/verificationRequired.js`).
const String verificationRequiredCode = 'VERIFICATION_REQUIRED';

/// Backend 403 / `account:unavailable` codes for mandatory lifecycle gates.
const String legalAcknowledgementRequiredCode = 'LEGAL_ACKNOWLEDGEMENT_REQUIRED';
const String legalConsentRequiredCode = 'LEGAL_CONSENT_REQUIRED';
const String accountSuspendedCode = 'ACCOUNT_SUSPENDED';
const String accountPendingDeletionCode = 'ACCOUNT_PENDING_DELETION';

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

/// Shared trigger state for blocking account lifecycle gates (legal consent,
/// suspension, scheduled deletion) woken up by HTTP 403 codes or socket
/// `account:unavailable` events.
@immutable
class GateTriggerState {
  const GateTriggerState({this.triggered = false, this.epoch = 0});

  final bool triggered;
  final int epoch;
}

class GateTriggerController extends Notifier<GateTriggerState> {
  @override
  GateTriggerState build() => const GateTriggerState();

  void trigger() {
    state = GateTriggerState(triggered: true, epoch: state.epoch + 1);
  }

  void clear() {
    if (!state.triggered) return;
    state = GateTriggerState(triggered: false, epoch: state.epoch);
  }
}

final legalGateTriggerProvider =
    NotifierProvider<GateTriggerController, GateTriggerState>(
  GateTriggerController.new,
);

final suspensionGateTriggerProvider =
    NotifierProvider<GateTriggerController, GateTriggerState>(
  GateTriggerController.new,
);

final accountDeletionGateTriggerProvider =
    NotifierProvider<GateTriggerController, GateTriggerState>(
  GateTriggerController.new,
);

class DeletionCountdownController extends Notifier<bool> {
  @override
  bool build() => false;

  void begin() => state = true;
  void end() => state = false;
}

/// Suppresses [AccountDeletionGate] while Settings displays its 15 s
/// [DeletionScheduledNotice] countdown (`beginDeletionCountdown`).
final deletionCountdownActiveProvider =
    NotifierProvider<DeletionCountdownController, bool>(
  DeletionCountdownController.new,
);

/// Maps a 403 API error `code` (or socket `account:unavailable` code) to an
/// app-wide gate/prompt where applicable.
bool handleForbiddenCode(Ref ref, String code) {
  switch (code) {
    case verificationRequiredCode:
      ref
          .read(verificationPromptProvider.notifier)
          .open(VerificationPromptState.forbiddenReason);
      return true;
    case legalAcknowledgementRequiredCode:
    case legalConsentRequiredCode:
      ref.read(legalGateTriggerProvider.notifier).trigger();
      return true;
    case accountSuspendedCode:
      ref.read(suspensionGateTriggerProvider.notifier).trigger();
      if (ref.read(sessionControllerProvider).status == SessionStatus.signedIn) {
        unawaited(
          ref
              .read(sessionControllerProvider.notifier)
              .patchProfile(const {'accountStatus': 'SUSPENDED'}),
        );
      }
      return true;
    case accountPendingDeletionCode:
      ref.read(accountDeletionGateTriggerProvider.notifier).trigger();
      if (ref.read(sessionControllerProvider).status == SessionStatus.signedIn) {
        unawaited(
          ref
              .read(sessionControllerProvider.notifier)
              .patchProfile(const {'accountStatus': 'PENDING_DELETION'}),
        );
      }
      return true;
    default:
      return false;
  }
}
