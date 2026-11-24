import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/feedback/toasts.dart';
import '../../core/network/api_error_hooks.dart';
import '../../core/network/api_provider.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';

const List<String> _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _formatPurgeDate(DateTime dt) {
  final local = dt.toLocal();
  return '${local.day} ${_months[local.month - 1]} ${local.year}';
}

/// Full-screen notice shown to an account inside its 30-day scheduled deletion
/// window (`shared/components/AccountDeletionGate/AccountDeletionGate.jsx`).
class AccountDeletionGate extends ConsumerStatefulWidget {
  const AccountDeletionGate({super.key});

  @override
  ConsumerState<AccountDeletionGate> createState() => _AccountDeletionGateState();
}

class _AccountDeletionGateState extends ConsumerState<AccountDeletionGate> {
  AccountDeletionStatus? _status;
  bool _checked = false;
  bool _recovering = false;
  bool _confirming = false;
  String? _error;
  OtpChallenge? _challenge;
  String _otp = '';
  int _lastTriggerEpoch = 0;
  String? _lastFetchedKey;

  Future<void> _refreshStatus() async {
    try {
      final res = await ref.read(apiProvider).account.getDeletionStatus();
      if (!mounted) return;
      setState(() {
        _status = res;
        _checked = true;
      });
      if (!res.pendingDeletion) {
        ref.read(accountDeletionGateTriggerProvider.notifier).clear();
        if (ref.read(sessionControllerProvider).user?.accountStatus ==
            'PENDING_DELETION') {
          unawaited(
            ref
                .read(sessionControllerProvider.notifier)
                .patchProfile(const {'accountStatus': 'ACTIVE'}),
          );
        }
      }
    } on Object {
      if (!mounted) return;
      setState(() {
        _status = null;
        _checked = true;
      });
    }
  }

  Future<void> _startRecovery() async {
    if (_recovering) return;
    setState(() {
      _recovering = true;
      _error = null;
    });
    try {
      final challenge = await ref.read(apiProvider).account.requestRecoveryOtp();
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _otp = '';
        _recovering = false;
      });
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _recovering = false;
        _error = err.message.isNotEmpty
            ? err.message
            : 'We could not start account recovery. Please try again in a moment.';
      });
      unawaited(_refreshStatus());
    } on Object {
      if (!mounted) return;
      setState(() {
        _recovering = false;
        _error =
            'We could not start account recovery. Please try again in a moment.';
      });
    }
  }

  Future<void> _confirmRecovery() async {
    if (_confirming || _otp.length != 6) return;
    setState(() {
      _confirming = true;
      _error = null;
    });
    try {
      await ref.read(apiProvider).account.confirmRecovery(otp: _otp);
      if (!mounted) return;
      ref.read(accountDeletionGateTriggerProvider.notifier).clear();
      await ref
          .read(sessionControllerProvider.notifier)
          .patchProfile(const {'accountStatus': 'ACTIVE'});
      if (!mounted) return;
      setState(() {
        _challenge = null;
        _otp = '';
        _confirming = false;
        _error = null;
      });
      ref.read(toastsProvider).success('Account recovered successfully');
      await _refreshStatus();
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _confirming = false;
        _error = err.message.isNotEmpty
            ? err.message
            : 'Invalid or expired code. Please try again.';
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _confirming = false;
        _error = 'Invalid or expired code. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    final trigger = ref.watch(accountDeletionGateTriggerProvider);
    final countdownActive = ref.watch(deletionCountdownActiveProvider);
    final user = session.user;
    final looksPending = !countdownActive &&
        session.status == SessionStatus.signedIn &&
        user != null &&
        (user.accountStatus == 'PENDING_DELETION' || trigger.triggered);

    if (!looksPending) {
      _lastFetchedKey = null;
      _lastTriggerEpoch = trigger.epoch;
      if (_status != null || _challenge != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _status = null;
              _checked = false;
              _challenge = null;
              _otp = '';
              _error = null;
            });
          }
        });
      }
      return const SizedBox.shrink();
    }

    final fetchKey = '${user.id}:${trigger.epoch}';
    if (_lastFetchedKey != fetchKey || trigger.epoch != _lastTriggerEpoch) {
      _lastFetchedKey = fetchKey;
      _lastTriggerEpoch = trigger.epoch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refreshStatus());
      });
    }

    final status = _status;
    if (!_checked || status == null || !status.pendingDeletion) {
      return const SizedBox.shrink();
    }

    final colors = context.colors;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final purgeDate = status.scheduledPurgeAt != null
        ? _formatPurgeDate(status.scheduledPurgeAt!)
        : null;

    return PopScope(
      canPop: false,
      child: ColoredBox(
        color: colors.bgWhite,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            viewPadding.top + 24,
            24,
            viewPadding.bottom + 24,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: _challenge != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Recover your account',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 20,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _challenge!.emailMasked.isNotEmpty
                                ? "Confirm it's you and we'll cancel the scheduled deletion. Enter the 6-digit code sent to ${_challenge!.emailMasked}."
                                : "Confirm it's you and we'll cancel the scheduled deletion.",
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 14,
                              height: 1.5,
                              color: colors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 18),
                          OtpCodeInput(
                            value: _otp,
                            enabled: !_confirming,
                            invalid: _error != null,
                            onChanged: (val) => setState(() {
                              _otp = val;
                              _error = null;
                            }),
                            onComplete: (_) => unawaited(_confirmRecovery()),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 13,
                                color: colors.danger,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          ActionButton(
                            label: _confirming
                                ? 'Recovering…'
                                : 'Recover my account',
                            tone: ActionButtonTone.primary,
                            onPressed: (_confirming || _otp.length != 6)
                                ? null
                                : () => unawaited(_confirmRecovery()),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: ActionButton(
                                  label: 'Resend code',
                                  tone: ActionButtonTone.secondary,
                                  onPressed: (_recovering || _confirming)
                                      ? null
                                      : () => unawaited(_startRecovery()),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ActionButton(
                                  label: 'Cancel',
                                  tone: ActionButtonTone.secondary,
                                  onPressed: _confirming
                                      ? null
                                      : () => setState(() {
                                            _challenge = null;
                                            _otp = '';
                                            _error = null;
                                          }),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                color: colors.danger.withValues(alpha: 0.12),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: MeetifyyIcon(
                                MeetifyyIcons.trash2,
                                size: 26,
                                color: colors.danger,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Your account is scheduled for deletion',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 21,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            purgeDate != null
                                ? 'Your account will be permanently deleted after $purgeDate. You can recover your account at any time before then.'
                                : 'Your account is scheduled to be permanently deleted. You can recover your account at any time before the scheduled date.',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 14.2,
                              height: 1.5,
                              color: colors.textMuted,
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 14),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.danger.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13,
                                    color: colors.danger,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 22),
                          if (status.recoverable)
                            ActionButton(
                              label: _recovering
                                  ? 'Sending a code…'
                                  : 'Recover my account',
                              icon: MeetifyyIcons.undo2,
                              tone: ActionButtonTone.primary,
                              onPressed: _recovering
                                  ? null
                                  : () => unawaited(_startRecovery()),
                            )
                          else
                            Text(
                              'The recovery window for this account has closed and permanent deletion is already under way.',
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 13.5,
                                height: 1.45,
                                color: colors.textMuted,
                              ),
                            ),
                          const SizedBox(height: 10),
                          ActionButton(
                            label: 'Sign out',
                            icon: MeetifyyIcons.logOut,
                            tone: ActionButtonTone.secondary,
                            onPressed: _recovering
                                ? null
                                : () => unawaited(
                                      ref
                                          .read(
                                              sessionControllerProvider.notifier)
                                          .logout(),
                                    ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
