import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/system_ui/system_bars.dart';
import '../../../shared/account/account_errors.dart';
import '../../../shared/account/reauth_sheet.dart';
import '../application/affiliation_controller.dart';
import 'college_logo.dart';

final RegExp _collegeEmailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Step two of joining Campus: prove the college email (`CollegeEmailVerify.jsx`).
class CollegeEmailVerify extends ConsumerStatefulWidget {
  const CollegeEmailVerify({
    super.key,
    required this.college,
    this.initialChallenge,
    this.animateEntry = true,
    required this.onBack,
    required this.onVerified,
  });

  final CollegeOption college;
  final PendingCampusAffiliation? initialChallenge;
  final bool animateEntry;
  final VoidCallback onBack;
  final ValueChanged<CampusAffiliationView> onVerified;

  @override
  ConsumerState<CollegeEmailVerify> createState() => _CollegeEmailVerifyState();
}

class _CollegeEmailVerifyState extends ConsumerState<CollegeEmailVerify>
    with SingleTickerProviderStateMixin {
  final TextEditingController _emailCtrl = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  late final ReauthSession _reauth = ReauthSession(
    purpose: 'college_email_change',
    description:
        "For your security, confirm it's you before changing your college email.",
  );

  late final AnimationController _slideCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: widget.animateEntry ? 0.0 : 1.0,
  );

  String? _challengeEmailMasked;
  String _code = '';
  String? _error;
  bool _sending = false;
  bool _verifying = false;
  int _cooldown = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialChallenge;
    if (initial != null) {
      _challengeEmailMasked = initial.emailMasked;
      _startCooldown(initial.resendAvailableAt);
    }
    if (widget.animateEntry) {
      unawaited(_slideCtrl.forward());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _slideCtrl.dispose();
    _emailCtrl.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  void _startCooldown(DateTime? availableAt) {
    _timer?.cancel();
    if (availableAt == null) {
      if (mounted) setState(() => _cooldown = 0);
      return;
    }
    void tick() {
      final secs = math.max(
        0,
        (availableAt.difference(DateTime.now()).inMilliseconds / 1000).ceil(),
      );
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

  String _emailPlaceholder(CollegeOption c) {
    final domain = c.primaryDomain;
    return domain != null && domain.isNotEmpty
        ? 'you@$domain'
        : 'you@college.edu';
  }

  Future<void> _sendCode(String rawEmail) async {
    if (_sending || _verifying) return;
    final normalized = rawEmail.trim().toLowerCase();
    if (!_collegeEmailRe.hasMatch(normalized)) {
      setState(() => _error = 'Enter your full college email address.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final challenge = await withReauth(
        session: _reauth,
        context: context,
        optional: true,
        request: (token) => ref.read(apiProvider).campus.sendAffiliationOtp(
              collegeId: widget.college.id,
              email: normalized,
              reauthToken: token,
            ),
      );
      if (!mounted) return;
      setState(() {
        _challengeEmailMasked = challenge.emailMasked.isNotEmpty
            ? challenge.emailMasked
            : normalized;
        _code = '';
      });
      _startCooldown(challenge.resendAvailableAt);
    } on ReauthCancelledException {
      // User dismissed reauth modal cleanly.
    } on Object catch (err) {
      if (mounted) setState(() => _error = describeCampusOtpError(err));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _verify(String value) async {
    if (_verifying || !RegExp(r'^\d{6}$').hasMatch(value)) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final aff = await withReauth(
        session: _reauth,
        context: context,
        optional: true,
        request: (token) => ref.read(apiProvider).campus.verifyAffiliationOtp(
              code: value,
              reauthToken: token,
            ),
      );
      _reauth.invalidate();
      await ref.read(campusAffiliationProvider.notifier).applyVerified(aff);
      ref.read(toastsProvider).success('Welcome to campus!');
      if (mounted) widget.onVerified(aff);
    } on ReauthCancelledException {
      if (mounted) {
        setState(() {
          _code = '';
          _verifying = false;
        });
      }
    } on Object catch (err) {
      if (mounted) {
        setState(() {
          _error = describeCampusOtpError(err);
          _code = '';
          _verifying = false;
        });
      }
    }
  }

  Future<void> _handleBack() async {
    if (_sending || _verifying) return;
    await _slideCtrl.reverse();
    if (mounted) widget.onBack();
  }

  void _editEmail() {
    setState(() {
      _challengeEmailMasked = null;
      _code = '';
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final busy = _sending || _verifying;
    final surface =
        colors.isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final primaryDomain = widget.college.primaryDomain;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) unawaited(_handleBack());
      },
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: _slideCtrl,
            curve: const Cubic(0.2, 0, 0, 1),
          ),
        ),
        child: SystemBarsRegion(
          dark: colors.isDark,
          child: ColoredBox(
            color: surface,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                padding.top + 8,
                20,
                math.max(padding.bottom, kbBottom) + 20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Pressable(
                      onTap: busy ? null : () => unawaited(_handleBack()),
                      enabled: !busy,
                      semanticLabel: 'Back to colleges',
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: colors.isDark
                              ? const Color.fromRGBO(255, 255, 255, 0.08)
                              : colors.bgSoft,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 24,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Column(
                                children: [
                                  CollegeLogo(
                                    name: widget.college.name,
                                    logoUrl: widget.college.logoUrl,
                                    size: 104,
                                    radius: 26,
                                  ),
                                  const SizedBox(height: 13.6),
                                  Text(
                                    widget.college.name,
                                    textAlign: TextAlign.center,
                                    style: MeetifyyFonts.interStyle(
                                      size: 20.8,
                                      weight: FontWeight.w700,
                                      height: 1.25,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 28),
                              if (_challengeEmailMasked == null) ...[
                                Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Text(
                                    'College email',
                                    style: MeetifyyFonts.interStyle(
                                      size: 12.8,
                                      weight: FontWeight.w600,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                ListenableBuilder(
                                  listenable: _emailFocus,
                                  builder: (context, child) => Container(
                                    height: 58,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 20,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.bgSoft,
                                      borderRadius: BorderRadius.circular(29),
                                      border: Border.all(
                                        color: _emailFocus.hasFocus
                                            ? colors.primaryInk
                                            : (colors.isDark
                                                ? const Color.fromRGBO(
                                                    255, 255, 255, 0.12)
                                                : colors.border),
                                      ),
                                    ),
                                    alignment: Alignment.centerLeft,
                                    child: child,
                                  ),
                                  child: Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      ListenableBuilder(
                                        listenable: _emailCtrl,
                                        builder: (context, _) =>
                                            _emailCtrl.text.isEmpty
                                                ? Text(
                                                    _emailPlaceholder(
                                                        widget.college),
                                                    style: MeetifyyFonts
                                                        .interStyle(
                                                      size: 16,
                                                      color: colors.textMuted,
                                                    ),
                                                  )
                                                : const SizedBox.shrink(),
                                      ),
                                      EditableText(
                                        controller: _emailCtrl,
                                        focusNode: _emailFocus,
                                        keyboardType:
                                            TextInputType.emailAddress,
                                        maxLines: 1,
                                        readOnly: busy,
                                        style: MeetifyyFonts.interStyle(
                                          size: 16,
                                          color: colors.textMain,
                                        ),
                                        cursorColor: colors.primaryInk,
                                        backgroundCursorColor: colors.textLight,
                                        selectionColor: colors.primaryInk
                                            .withValues(alpha: 0.25),
                                        selectionControls:
                                            materialTextSelectionHandleControls,
                                        contextMenuBuilder: (ctx, state) =>
                                            AdaptiveTextSelectionToolbar
                                                .editableText(
                                          editableTextState: state,
                                        ),
                                        onChanged: (_) {
                                          if (_error != null) {
                                            setState(() => _error = null);
                                          }
                                        },
                                        onSubmitted: _sendCode,
                                      ),
                                    ],
                                  ),
                                ),
                                if (primaryDomain != null &&
                                    primaryDomain.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 20),
                                    child: Text(
                                      'Use your @$primaryDomain address.',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.5,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ),
                                ],
                                if (_error != null) _errorRow(colors, _error!),
                                const SizedBox(height: 20),
                                ListenableBuilder(
                                  listenable: _emailCtrl,
                                  builder: (context, _) => _PillPrimaryButton(
                                    label: _sending ? 'Sending…' : 'Send code',
                                    busy: _sending,
                                    enabled:
                                        !busy && _emailCtrl.text.trim().isNotEmpty,
                                    onTap: () => unawaited(
                                      _sendCode(_emailCtrl.text),
                                    ),
                                  ),
                                ),
                              ] else ...[
                                Text(
                                  'Enter the code',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 16.8,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text.rich(
                                  TextSpan(
                                    style: MeetifyyFonts.interStyle(
                                      size: 14.4,
                                      height: 1.5,
                                      color: colors.textLight,
                                    ),
                                    children: [
                                      const TextSpan(
                                        text: 'We sent a 6-digit code to ',
                                      ),
                                      TextSpan(
                                        text: _challengeEmailMasked!.isNotEmpty
                                            ? _challengeEmailMasked!
                                            : 'your college email',
                                        style: MeetifyyFonts.interStyle(
                                          size: 14.4,
                                          weight: FontWeight.w600,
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
                                  onComplete: _verify,
                                ),
                                if (_error != null) _errorRow(colors, _error!),
                                const SizedBox(height: 12),
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  runAlignment: WrapAlignment.center,
                                  spacing: 12,
                                  runSpacing: 8,
                                  children: [
                                    if (_cooldown > 0)
                                      Text(
                                        'Resend in ${_cooldown}s',
                                        style: MeetifyyFonts.interStyle(
                                          size: 13.4,
                                          color: colors.textLight,
                                        ),
                                      )
                                    else
                                      Pressable(
                                        onTap: busy
                                            ? null
                                            : () {
                                                if (_emailCtrl.text
                                                    .trim()
                                                    .isNotEmpty) {
                                                  unawaited(
                                                    _sendCode(_emailCtrl.text),
                                                  );
                                                } else {
                                                  _editEmail();
                                                }
                                              },
                                        enabled: !busy,
                                        child: Text(
                                          _sending
                                              ? 'Sending…'
                                              : 'Send a new code',
                                          style: MeetifyyFonts.interStyle(
                                            size: 13.6,
                                            weight: FontWeight.w600,
                                            color: colors.primaryInk,
                                          ),
                                        ),
                                      ),
                                    Pressable(
                                      onTap: busy ? null : _editEmail,
                                      enabled: !busy,
                                      child: Text(
                                        'Use a different email',
                                        style: MeetifyyFonts.interStyle(
                                          size: 13.6,
                                          weight: FontWeight.w600,
                                          color: colors.primaryInk,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 20),
                                _PillPrimaryButton(
                                  label: _verifying ? 'Verifying…' : 'Verify',
                                  busy: _verifying,
                                  enabled: !busy && _code.length == 6,
                                  onTap: () => unawaited(_verify(_code)),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _errorRow(MeetifyyColors colors, String message) => Padding(
        padding: const EdgeInsets.only(top: 8, left: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: MeetifyyIcon(
                MeetifyyIcons.alertCircle,
                size: 14,
                color: colors.danger,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                message,
                style: MeetifyyFonts.interStyle(
                  size: 13.4,
                  height: 1.4,
                  color: colors.danger,
                ),
              ),
            ),
          ],
        ),
      );
}

class _PillPrimaryButton extends StatelessWidget {
  const _PillPrimaryButton({
    required this.label,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      semanticLabel: label,
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          color: enabled
              ? colors.primary
              : colors.primary.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(28),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) ...[
              const MeetifyySpinner(size: 16, color: Color(0xFFFFFFFF)),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 16,
                weight: FontWeight.w700,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
