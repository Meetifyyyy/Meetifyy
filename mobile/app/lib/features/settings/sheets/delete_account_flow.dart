import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../domain/settings_tree.dart';

/// Runs the 3-step account deletion flow (`SettingsRoute.jsx` +
/// `OtpDialog.jsx` + `DeletionScheduledNotice.jsx`):
/// 1. Destructive confirmation modal → requests deletion OTP.
/// 2. 6-digit OTP dialog with expiry & resend cooldown → confirms deletion.
/// 3. Full-screen blocking [DeletionScheduledNotice] with 15 s sign-out countdown.
Future<AccountDeletionStatus?> runDeleteAccountFlow({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  final toasts = ref.read(toastsProvider);
  final accountApi = ref.read(apiProvider).account;

  // Step 1: Warning confirmation modal
  final challenge = await showDragSheet<OtpChallenge>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    semanticLabel: 'Delete Account',
    builder: (sheetCtx) => _DeleteWarningBody(
      requestOtp: accountApi.requestDeletionOtp,
      onError: toasts.error,
    ),
  );
  if (challenge == null || !context.mounted) return null;

  // Step 2: 6-digit OTP verification dialog
  final result = await showDragSheet<AccountDeletionStatus>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    semanticLabel: 'Confirm account deletion',
    builder: (sheetCtx) => _DeleteOtpBody(
      initialChallenge: challenge,
      requestOtp: accountApi.requestDeletionOtp,
      confirmOtp: (otp) async {
        final raw = await accountApi.confirmDeletion(otp: otp);
        return AccountDeletionStatus.fromJson(raw);
      },
    ),
  );

  return result;
}

class _DeleteWarningBody extends StatefulWidget {
  const _DeleteWarningBody({
    required this.requestOtp,
    required this.onError,
  });

  final Future<OtpChallenge> Function() requestOtp;
  final void Function(String message) onError;

  @override
  State<_DeleteWarningBody> createState() => _DeleteWarningBodyState();
}

class _DeleteWarningBodyState extends State<_DeleteWarningBody> {
  bool _sending = false;

  Future<void> _start() async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final challenge = await widget.requestOtp();
      if (mounted) DragSheet.of(context).close(challenge);
    } on ApiFailure catch (err) {
      if (mounted) {
        widget.onError(
          err.message.trim().isNotEmpty
              ? err.message.trim()
              : "Couldn't start account deletion",
        );
      }
    } catch (_) {
      if (mounted) widget.onError("Couldn't start account deletion");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: colors.danger.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 32, color: colors.danger),
        ),
        const SizedBox(height: 14),
        Text(
          'Delete Account',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Are you sure you want to delete your account?',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 14.2,
            height: 1.5,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: ActionButton(
                label: 'Cancel',
                tone: ActionButtonTone.secondary,
                onPressed: _sending ? null : () => DragSheet.of(context).close(null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ActionButton(
                label: _sending ? 'Sending code…' : 'Delete account',
                tone: ActionButtonTone.danger,
                onPressed: _sending ? null : () => unawaited(_start()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DeleteOtpBody extends StatefulWidget {
  const _DeleteOtpBody({
    required this.initialChallenge,
    required this.requestOtp,
    required this.confirmOtp,
  });

  final OtpChallenge initialChallenge;
  final Future<OtpChallenge> Function() requestOtp;
  final Future<AccountDeletionStatus> Function(String otp) confirmOtp;

  @override
  State<_DeleteOtpBody> createState() => _DeleteOtpBodyState();
}

class _DeleteOtpBodyState extends State<_DeleteOtpBody> {
  late OtpChallenge _challenge = widget.initialChallenge;
  String _code = '';
  String? _error;
  bool _verifying = false;
  bool _resending = false;
  int _cooldown = 0;
  int _expiresInMin = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _syncTimers();
  }

  void _syncTimers() {
    _timer?.cancel();
    void tick() {
      final now = DateTime.now();
      final resend = _challenge.resendAvailableAt == null
          ? 0
          : math.max(0, (_challenge.resendAvailableAt!.difference(now).inMilliseconds / 1000).ceil());
      final exp = _challenge.expiresAt == null
          ? 0
          : math.max(0, (_challenge.expiresAt!.difference(now).inMilliseconds / 60000).ceil());
      if (!mounted) {
        _timer?.cancel();
        return;
      }
      setState(() {
        _cooldown = resend;
        _expiresInMin = exp;
      });
      if (resend <= 0 && exp <= 0) _timer?.cancel();
    }

    tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  Future<void> _resend() async {
    if (_resending || _verifying) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      final next = await widget.requestOtp();
      if (!mounted) return;
      setState(() {
        _challenge = next;
        _code = '';
      });
      _syncTimers();
    } on ApiFailure catch (err) {
      if (mounted) {
        setState(() {
          _error = err.message.trim().isNotEmpty
              ? err.message.trim()
              : "Couldn't resend code.";
        });
      }
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _submit() async {
    if (_verifying || _code.length != 6) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final status = await widget.confirmOtp(_code);
      if (mounted) DragSheet.of(context).close(status);
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _error = err.message.trim().isNotEmpty
            ? err.message.trim()
            : 'That code could not be verified.';
        _code = '';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'That code could not be verified.';
        _code = '';
      });
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final masked = _challenge.emailMasked.isNotEmpty ? _challenge.emailMasked : 'your email';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Confirm account deletion',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(
            style: MeetifyyFonts.interStyle(
              size: 14,
              height: 1.5,
              color: colors.textMuted,
            ),
            children: [
              const TextSpan(
                text:
                    'To continue with the deletion process, you need to verify your email. We sent a 6-digit code to ',
              ),
              TextSpan(
                text: masked,
                style: MeetifyyFonts.interStyle(
                  size: 14,
                  weight: TypeScale.semibold,
                  color: colors.textMain,
                ),
              ),
              const TextSpan(text: '.'),
            ],
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        OtpCodeInput(
          value: _code,
          enabled: !_verifying,
          invalid: _error != null,
          autofocus: true,
          onChanged: (next) => setState(() {
            _code = next;
            if (_error != null) _error = null;
          }),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              MeetifyyIcon(MeetifyyIcons.alertCircle, size: 14, color: colors.danger),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _error!,
                  style: MeetifyyFonts.interStyle(size: 13.2, color: colors.danger),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          children: [
            if (_expiresInMin > 0)
              Text(
                'Code expires in $_expiresInMin min',
                style: MeetifyyFonts.interStyle(size: 12.8, color: colors.textMuted),
              ),
            if (_cooldown > 0)
              Text(
                'Resend in ${_cooldown}s',
                style: MeetifyyFonts.interStyle(size: 12.8, color: colors.textMuted),
              )
            else
              Pressable(
                onTap: (_resending || _verifying) ? null : () => unawaited(_resend()),
                child: Text(
                  _resending ? 'Sending…' : 'Send a new code',
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    weight: TypeScale.semibold,
                    color: colors.primaryInk,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: ActionButton(
                label: 'Cancel',
                tone: ActionButtonTone.secondary,
                onPressed: _verifying ? null : () => DragSheet.of(context).close(null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ActionButton(
                label: _verifying ? 'Verifying…' : 'Delete my account',
                tone: ActionButtonTone.danger,
                onPressed: (_verifying || _code.length != 6)
                    ? null
                    : () => unawaited(_submit()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Full-viewport blocking notice after scheduling account deletion
/// (`DeletionScheduledNotice.jsx`), counting down 15 seconds to automatic sign-out.
class DeletionScheduledNotice extends StatefulWidget {
  const DeletionScheduledNotice({
    super.key,
    required this.status,
    required this.onLogout,
  });

  final AccountDeletionStatus status;
  final VoidCallback onLogout;

  @override
  State<DeletionScheduledNotice> createState() => _DeletionScheduledNoticeState();
}

class _DeletionScheduledNoticeState extends State<DeletionScheduledNotice> {
  static const int _countdownSeconds = 15;
  int _remaining = _countdownSeconds;
  bool _loggedOut = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        _timer?.cancel();
        return;
      }
      if (_remaining <= 1) {
        _timer?.cancel();
        setState(() => _remaining = 0);
        _triggerLogout();
      } else {
        setState(() => _remaining -= 1);
      }
    });
  }

  void _triggerLogout() {
    if (_loggedOut) return;
    _loggedOut = true;
    _timer?.cancel();
    widget.onLogout();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final formattedDate = formatLongStamp(widget.status.scheduledPurgeAt);

    return Container(
      color: const Color.fromRGBO(0, 0, 0, 0.72),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: colors.isDark ? colors.bgAlt : colors.bgWhite,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colors.borderLight),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.danger.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(
                  MeetifyyIcons.calendarClock,
                  size: 26,
                  color: colors.danger,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Your account is scheduled for deletion',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 18,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Your account will be permanently deleted in 30 days. If you change your mind, simply log in again during this period to stop the deletion process.',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 14,
                  height: 1.55,
                  color: colors.textMuted,
                ),
              ),
              if (formattedDate.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Text(
                        'Permanent deletion',
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          weight: TypeScale.semibold,
                          color: colors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formattedDate,
                        textAlign: TextAlign.center,
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          weight: TypeScale.semibold,
                          color: colors.textMain,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  MeetifyySpinner(size: 14, color: colors.textMuted),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Signing you out in $_remaining second${_remaining == 1 ? '' : 's'}…',
                      textAlign: TextAlign.center,
                      style: MeetifyyFonts.interStyle(
                        size: 13.4,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ActionButton(
                  label: 'Sign out now',
                  tone: ActionButtonTone.primary,
                  onPressed: _triggerLogout,
                ),
              ),
            ],
          ),
        )),
      ),
    );
  }
}
