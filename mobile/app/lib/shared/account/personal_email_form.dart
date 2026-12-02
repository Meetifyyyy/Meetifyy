import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/api_provider.dart';
import '../../core/session/session_controller.dart';
import '../validation/email_format.dart';
import 'account_errors.dart';
import 'reauth_sheet.dart';

/// Add or change the personal login email (`PersonalEmailForm.jsx`).
class PersonalEmailForm extends ConsumerStatefulWidget {
  const PersonalEmailForm({
    super.key,
    this.onDone,
    this.onCancel,
    this.submitLabel = 'Change email',
    this.cancelLabel = 'Cancel',
    this.alignActionsEnd = false,
    this.reauthFirst = false,
  });

  final ValueChanged<String?>? onDone;
  final VoidCallback? onCancel;
  final String submitLabel;
  final String cancelLabel;
  final bool alignActionsEnd;
  final bool reauthFirst;

  @override
  ConsumerState<PersonalEmailForm> createState() => _PersonalEmailFormState();
}

class _PersonalEmailFormState extends ConsumerState<PersonalEmailForm> {
  final TextEditingController _email = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  final GlobalKey<EditableTextState> _emailEditableKey = GlobalKey<EditableTextState>();
  late final ReauthSession _reauth = ReauthSession(
    purpose: 'personal_email_change',
    description: "For your security, confirm it's you before changing the email you sign in with.",
  );

  OtpChallenge? _challenge;
  String _code = '';
  String? _error;
  bool _sending = false;
  bool _verifying = false;
  int _cooldown = 0;
  Timer? _timer;

  bool get _busy => _sending || _verifying;

  @override
  void initState() {
    super.initState();
    if (widget.reauthFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_ensureFirst());
      });
    }
  }

  Future<void> _ensureFirst() async {
    try {
      await _reauth.ensure(context);
    } on ReauthCancelledException {
      if (mounted) widget.onCancel?.call();
    } catch (_) {
      // Subsequent send call will re-run ensure if needed.
    }
  }

  void _startCooldown(DateTime? availableAt) {
    _timer?.cancel();
    if (availableAt == null) {
      if (mounted) setState(() => _cooldown = 0);
      return;
    }
    void tick() {
      final secs = math.max(0, (availableAt.difference(DateTime.now()).inMilliseconds / 1000).ceil());
      if (!mounted) {
        _timer?.cancel();
        return;
      }
      setState(() => _cooldown = secs);
      if (secs <= 0) _timer?.cancel();
    }

    tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  Future<void> _send() async {
    final normalized = normalizeEmail(_email.text);
    if (checkEmailFormat(normalized) != EmailFormat.valid) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final api = ref.read(apiProvider).account;
      final res = await withReauth(
        session: _reauth,
        context: context,
        request: (token) => api.sendEmailOtp(email: normalized, reauthToken: token ?? ''),
      );
      if (!mounted) return;
      setState(() {
        _challenge = OtpChallenge(
          emailMasked: res.emailMasked.isNotEmpty ? res.emailMasked : normalized,
          expiresAt: res.expiresAt,
          resendAvailableAt: res.resendAvailableAt,
        );
        _code = '';
      });
      _startCooldown(res.resendAvailableAt);
    } on ReauthCancelledException {
      // Dialog closed cleanly; keep current state.
    } catch (error) {
      if (mounted) setState(() => _error = describeAccountEmailError(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _verify() async {
    if (_busy) return;
    if (!RegExp(r'^\d{6}$').hasMatch(_code)) {
      setState(() => _error = 'Enter the 6-digit code from the email.');
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final api = ref.read(apiProvider).account;
      final nextEmail = await withReauth(
        session: _reauth,
        context: context,
        request: (token) => api.verifyEmail(code: _code, reauthToken: token ?? ''),
      );
      _reauth.invalidate();
      if (!mounted) return;
      final user = ref.read(sessionControllerProvider).user;
      if (nextEmail != null && nextEmail.isNotEmpty && user != null) {
        final flags = user.profileCompletion;
        await ref.read(sessionControllerProvider.notifier).patchProfile({
          'email': nextEmail,
          if (flags != null)
            'profileCompletion': flags.copyWith(needsPersonalEmail: false).toJson(),
        });
      }
      widget.onDone?.call(nextEmail);
    } on ReauthCancelledException {
      // Dialog cancelled.
    } on HttpFailure catch (error) {
      if (!mounted) return;
      setState(() {
        _error = describeAccountEmailError(error);
        if (error.code == 'invalid_code' ||
            error.code == 'expired_code' ||
            error.code == 'too_many_attempts') {
          _code = '';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = describeAccountEmailError(error));
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final challenge = _challenge;
    final noteBg = colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : colors.bgSoft;

    final errorRow = SizedBox(
      height: _error != null ? null : 21,
      child: _error == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 14, color: colors.danger),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _error!,
                      style: MeetifyyFonts.interStyle(size: 13.4, height: 1.4, color: colors.danger),
                    ),
                  ),
                ],
              ),
            ),
    );

    if (challenge == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Personal email',
            style: MeetifyyFonts.interStyle(size: 13.1, weight: TypeScale.semibold, color: colors.textMain),
          ),
          const SizedBox(height: 6.4),
          GestureDetector(
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              if (_busy) return;
              _emailEditableKey.currentState?.renderEditable.handleTapDown(d);
            },
            onTap: () {
              if (_busy) return;
              final editable = _emailEditableKey.currentState;
              if (editable != null) {
                editable.renderEditable.selectPosition(cause: SelectionChangedCause.tap);
                editable.requestKeyboard();
              } else {
                _emailFocus.requestFocus();
              }
            },
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerUp: (_) {
                if (!_busy) _emailEditableKey.currentState?.requestKeyboard();
              },
              child: ListenableBuilder(
                listenable: Listenable.merge([_email, _emailFocus]),
                builder: (context, _) {
                  final focused = _emailFocus.hasFocus;
                  return Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 13.6),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(
                        color: focused
                            ? colors.primaryInk
                            : (colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : colors.border),
                      ),
                    ),
                    alignment: Alignment.centerLeft,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (_email.text.isEmpty)
                          IgnorePointer(
                            child: Text(
                              'you@gmail.com',
                              style: MeetifyyFonts.interStyle(size: 16, color: colors.textLight),
                            ),
                          ),
                        EditableText(
                          key: _emailEditableKey,
                          controller: _email,
                          focusNode: _emailFocus,
                          readOnly: _busy,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          autocorrect: false,
                          enableSuggestions: false,
                          style: MeetifyyFonts.interStyle(size: 16, color: colors.textMain),
                          cursorColor: colors.primaryInk,
                          backgroundCursorColor: colors.textLight,
                          selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                          selectionControls: materialTextSelectionHandleControls,
                          contextMenuBuilder: (ctx, state) => AdaptiveTextSelectionToolbar.editableText(editableTextState: state),
                          onChanged: (_) {
                            if (_error != null) setState(() => _error = null);
                          },
                          onSubmitted: (_) => _send(),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13.6, vertical: 11.2),
            decoration: BoxDecoration(
              color: noteBg,
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: Text(
              'After the change you sign in with this email. Your college email stays on your account for Campus.',
              style: MeetifyyFonts.interStyle(size: 13.1, height: 1.5, color: colors.textLight),
            ),
          ),
          const SizedBox(height: 8),
          errorRow,
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: widget.alignActionsEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              if (widget.onCancel != null) ...[
                ActionButton(
                  label: widget.cancelLabel,
                  tone: ActionButtonTone.secondary,
                  onPressed: _busy ? null : widget.onCancel,
                ),
                const SizedBox(width: 10),
              ],
              ListenableBuilder(
                listenable: _email,
                builder: (context, _) => ActionButton(
                  label: _sending ? 'Sending…' : 'Send code',
                  tone: ActionButtonTone.primary,
                  onPressed: (_busy || _email.text.trim().isEmpty) ? null : _send,
                ),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            style: MeetifyyFonts.interStyle(size: 14, height: 1.55, color: colors.textLight),
            children: [
              const TextSpan(text: 'We sent a 6-digit code to '),
              TextSpan(
                text: challenge.emailMasked,
                style: MeetifyyFonts.interStyle(size: 14, weight: TypeScale.semibold, color: colors.textMain),
              ),
              const TextSpan(text: '. Enter it here to confirm the change.'),
            ],
          ),
        ),
        const SizedBox(height: 12),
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
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _cooldown > 0
                ? Text(
                    'Resend in ${_cooldown}s',
                    style: MeetifyyFonts.interStyle(size: 13.4, color: colors.textLight),
                  )
                : Pressable(
                    onTap: _busy ? null : _send,
                    enabled: !_busy,
                    child: Text(
                      _sending ? 'Sending…' : 'Send a new code',
                      style: MeetifyyFonts.interStyle(
                        size: 13.6,
                        weight: TypeScale.semibold,
                        color: colors.primaryInk,
                      ),
                    ),
                  ),
            Pressable(
              onTap: _busy
                  ? null
                  : () => setState(() {
                        _challenge = null;
                        _code = '';
                        _error = null;
                      }),
              enabled: !_busy,
              child: Text(
                'Use a different email',
                style: MeetifyyFonts.interStyle(
                  size: 13.6,
                  weight: TypeScale.semibold,
                  color: colors.primaryInk,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 13.6, vertical: 11.2),
          decoration: BoxDecoration(
            color: noteBg,
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Text(
            "From now on you sign in with this new email. We'll let your current address know.",
            style: MeetifyyFonts.interStyle(size: 13.1, height: 1.5, color: colors.textLight),
          ),
        ),
        const SizedBox(height: 8),
        errorRow,
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: widget.alignActionsEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            if (widget.onCancel != null) ...[
              ActionButton(
                label: widget.cancelLabel,
                tone: ActionButtonTone.secondary,
                onPressed: _busy ? null : widget.onCancel,
              ),
              const SizedBox(width: 10),
            ],
            ActionButton(
              label: _verifying ? 'Confirming…' : widget.submitLabel,
              tone: ActionButtonTone.primary,
              onPressed: (_busy || _code.length != 6) ? null : _verify,
            ),
          ],
        ),
      ],
    );
  }
}
