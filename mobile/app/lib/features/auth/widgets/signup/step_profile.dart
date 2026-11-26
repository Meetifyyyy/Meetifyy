import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../core/network/api_provider.dart';
import '../../../../shared/validation/date_of_birth.dart';
import '../../../../shared/validation/gender.dart';
import '../../../../shared/widgets/app_select.dart';
import '../../application/availability_check.dart';
import '../../application/signup_controller.dart';
import '../auth_button.dart';
import '../auth_field.dart';
import '../auth_palette.dart';
import '../auth_parts.dart';
import '../auth_select.dart';
import '../../../../core/network/retry_hint.dart';
import 'signup_mascot_companion.dart';

const List<AppSelectOption> _monthOptions = <AppSelectOption>[
  AppSelectOption(value: '1', label: 'Jan'),
  AppSelectOption(value: '2', label: 'Feb'),
  AppSelectOption(value: '3', label: 'Mar'),
  AppSelectOption(value: '4', label: 'Apr'),
  AppSelectOption(value: '5', label: 'May'),
  AppSelectOption(value: '6', label: 'Jun'),
  AppSelectOption(value: '7', label: 'Jul'),
  AppSelectOption(value: '8', label: 'Aug'),
  AppSelectOption(value: '9', label: 'Sep'),
  AppSelectOption(value: '10', label: 'Oct'),
  AppSelectOption(value: '11', label: 'Nov'),
  AppSelectOption(value: '12', label: 'Dec'),
];

String? validateUsernameFormat(String raw) {
  if (raw.isEmpty) return 'Username is required.';
  if (raw.contains(' ')) return 'Usernames cannot contain spaces.';
  if (RegExp(r'[^a-z0-9_.]').hasMatch(raw)) return 'Use lowercase letters, numbers, _ or .';
  if (raw.length < 3) return 'At least 3 characters.';
  if (raw.length > 30) return 'Username cannot exceed 30 characters.';
  return null;
}

/// Step 2 — username, birthday, and gender (`Step2Profile.jsx`).
class StepProfile extends ConsumerStatefulWidget {
  const StepProfile({super.key, this.actionKey, this.onMascotCue});

  final Key? actionKey;
  final ValueChanged<SignupMascotCue>? onMascotCue;

  @override
  ConsumerState<StepProfile> createState() => _StepProfileState();
}

class _StepProfileState extends ConsumerState<StepProfile> {
  late final TextEditingController _username;
  late final TextEditingController _day;
  late final TextEditingController _year;
  final FocusNode _usernameFocus = FocusNode();
  final FocusNode _dayFocus = FocusNode();
  final FocusNode _yearFocus = FocusNode();
  late final AvailabilityCheck _usernameCheck;

  String _month = '';
  String _gender = '';
  String _activeSection = 'username';
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(signupControllerProvider).draft;
    _username = TextEditingController(text: draft.username);

    final parts = draft.birthday.isNotEmpty ? draft.birthday.split('-') : const <String>[];
    final initYear = parts.isNotEmpty ? parts[0] : '';
    final initMonth = parts.length > 1 ? '${int.tryParse(parts[1]) ?? ''}' : '';
    final initDay = parts.length > 2 ? '${int.tryParse(parts[2]) ?? ''}' : '';
    _month = initMonth == 'null' ? '' : initMonth;
    _day = TextEditingController(text: initDay == 'null' ? '' : initDay);
    _year = TextEditingController(text: initYear);
    _gender = isValidGender(draft.gender) ? draft.gender : '';

    _usernameCheck = AvailabilityCheck(
      (value, cancel) => ref.read(apiProvider).auth.checkUsername(value, cancel: cancel),
    )..addListener(() {
        if (mounted) setState(() {});
      });

    _username.addListener(_onUsernameChanged);
    _day.addListener(_onDobChanged);
    _year.addListener(_onDobChanged);
    _usernameFocus.addListener(_onFocusChanged);
    _dayFocus.addListener(_onFocusChanged);
    _yearFocus.addListener(_onFocusChanged);
    _triggerUsernameCheck();
  }

  void _onFocusChanged() {
    if (_usernameFocus.hasFocus) {
      _activeSection = 'username';
    } else if (_dayFocus.hasFocus || _yearFocus.hasFocus) {
      _activeSection = 'birthday';
    }
    if (mounted) _publishMascotCue();
  }

  SignupMascotCue _computeMascotCue() {
    final normalized = _username.text.trim().toLowerCase();
    final fmtErr = validateUsernameFormat(_username.text);
    final dob = validateDob(_year.text, _month, _day.text);
    final hasValidDob = dob.error == null && (dob.date?.isNotEmpty ?? false);
    final hasValidGender = isValidGender(_gender);

    if (_usernameCheck.status == AvailabilityStatus.checking) {
      return const SignupMascotCue(
        id: 'step2_user_checking',
        message: "Let's see if that handle's free...",
        expression: MascotExpression.inviting,
        gaze: Offset(0.38, 0.26),
        bodyTiltDeg: -4.0,
        bodyYaw: 0.16,
      );
    }
    if (_attempted && fmtErr != null) {
      // A typing mistake, not someone else's name: the note under the
      // field says which.
      return const SignupMascotCue(
        id: 'step2_user_format',
        message: "That username won't work. Check the note below.",
        expression: MascotExpression.shy,
        gaze: Offset(0.24, 0.40),
        bodyTiltDeg: -4.2,
        bodyYaw: 0.08,
      );
    }
    if (fmtErr == null && _usernameCheck.status == AvailabilityStatus.error) {
      return const SignupMascotCue(
        id: 'step2_user_offline',
        message: "Can't check usernames right now. Is your internet on?",
        expression: MascotExpression.shy,
        gaze: Offset(0.24, 0.40),
        bodyTiltDeg: -4.0,
        bodyYaw: 0.08,
      );
    }
    if (fmtErr == null &&
        (_usernameCheck.status == AvailabilityStatus.rejected ||
            _usernameCheck.status == AvailabilityStatus.invalid)) {
      return const SignupMascotCue(
        id: 'step2_user_error',
        message: "That one's taken. Try adding numbers or dots.",
        expression: MascotExpression.shy,
        gaze: Offset(0.24, 0.28),
        bodyTiltDeg: -4.8,
        bodyYaw: 0.08,
      );
    }
    if (_attempted && dob.error != null) {
      return const SignupMascotCue(
        id: 'step2_dob_error',
        message: 'Check your birthday, something looks off.',
        expression: MascotExpression.inviting,
        gaze: Offset(0.24, 0.44),
        bodyTiltDeg: -4.2,
        bodyYaw: 0.12,
      );
    }
    if (_attempted && !hasValidGender) {
      return const SignupMascotCue(
        id: 'step2_gender_error',
        message: "Pick a gender and you're done here.",
        expression: MascotExpression.inviting,
        gaze: Offset(0.20, 0.56),
        bodyTiltDeg: -3.5,
        bodyYaw: 0.10,
      );
    }
    if (_dayFocus.hasFocus || _yearFocus.hasFocus || (_activeSection == 'birthday' && !hasValidDob)) {
      return const SignupMascotCue(
        id: 'step2_birthday',
        message: "When's your birthday? Month, day and year.",
        expression: MascotExpression.warm,
        gaze: Offset(0.24, 0.44),
        bodyTiltDeg: 3.0,
        bodyYaw: 0.16,
      );
    }
    if (_usernameCheck.status == AvailabilityStatus.available &&
        hasValidDob &&
        hasValidGender &&
        !_usernameFocus.hasFocus) {
      return const SignupMascotCue(
        id: 'step2_ready',
        message: 'Looking great! Tap Continue.',
        expression: MascotExpression.playful,
        gaze: Offset(0.26, 0.56),
        bodyTiltDeg: 4.0,
        bodyYaw: 0.16,
        reaction: SignupMascotReaction.winkAndHop,
      );
    }
    if (hasValidDob && !hasValidGender) {
      return const SignupMascotCue(
        id: 'step2_gender',
        message: 'Last thing: pick your gender below.',
        expression: MascotExpression.warm,
        gaze: Offset(0.22, 0.54),
        bodyTiltDeg: 2.5,
        bodyYaw: 0.12,
      );
    }
    if (_usernameCheck.status == AvailabilityStatus.available && normalized.isNotEmpty) {
      return SignupMascotCue(
        id: 'step2_user_ok',
        message: '@$normalized is all yours! Birthday next.',
        expression: MascotExpression.playful,
        gaze: const Offset(0.26, 0.42),
        bodyTiltDeg: 3.6,
        bodyYaw: 0.16,
        reaction: SignupMascotReaction.wink,
      );
    }
    return const SignupMascotCue(
      id: 'step2_username',
      message: 'Pick a username that feels like you.',
      expression: MascotExpression.inviting,
      gaze: Offset(0.28, 0.24),
      bodyTiltDeg: -3.0,
      bodyYaw: 0.15,
    );
  }

  void _publishMascotCue() {
    widget.onMascotCue?.call(_computeMascotCue());
  }

  void _onUsernameChanged() {
    _triggerUsernameCheck();
    _syncDraft();
    if (mounted) setState(() {});
  }

  void _triggerUsernameCheck() {
    final normalized = _username.text.trim().toLowerCase();
    final err = validateUsernameFormat(_username.text);
    _usernameCheck.update(normalized, enabled: err == null && normalized.length >= 3);
  }

  /// Redraws too, so a birthday error shown after Continue clears (and the
  /// mascot's line updates) as soon as the date is fixed.
  void _onDobChanged() {
    _syncDraft();
    if (mounted) setState(() {});
  }

  void _syncDraft() {
    final dob = validateDob(_year.text, _month, _day.text);
    ref.read(signupControllerProvider.notifier).updateDraft(
          (d) => d.copyWith(
            username: _username.text.trim().toLowerCase(),
            birthday: dob.date ?? '',
            gender: _gender,
          ),
        );
  }

  @override
  void dispose() {
    _username.removeListener(_onUsernameChanged);
    _day.removeListener(_onDobChanged);
    _year.removeListener(_onDobChanged);
    _usernameFocus.removeListener(_onFocusChanged);
    _dayFocus.removeListener(_onFocusChanged);
    _yearFocus.removeListener(_onFocusChanged);
    _username.dispose();
    _day.dispose();
    _year.dispose();
    _usernameFocus.dispose();
    _dayFocus.dispose();
    _yearFocus.dispose();
    _usernameCheck.dispose();
    super.dispose();
  }

  void _submit() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _attempted = true);
    if (_usernameCheck.status == AvailabilityStatus.checking) return;

    final fmtErr = validateUsernameFormat(_username.text);
    final blocked = fmtErr != null ||
        (_usernameCheck.status != null && _usernameCheck.status != AvailabilityStatus.available);
    final dob = validateDob(_year.text, _month, _day.text);
    final genderErr = isValidGender(_gender) ? null : 'Please select your gender.';
    if (blocked || dob.error != null || genderErr != null) return;

    ref.read(signupControllerProvider.notifier).updateDraft(
          (d) => d.copyWith(
            username: _username.text.trim().toLowerCase(),
            birthday: dob.date!,
            gender: _gender,
          ),
        );
    ref.read(signupControllerProvider.notifier).nextStep();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final firstName = ref.watch(signupControllerProvider.select((s) => s.draft.firstName));
    final normalized = _username.text.trim().toLowerCase();
    final fmtErr = validateUsernameFormat(_username.text);

    String? usernameError;
    if (_attempted && fmtErr != null) {
      usernameError = fmtErr;
    } else if (fmtErr == null) {
      switch (_usernameCheck.status) {
        case AvailabilityStatus.rejected:
          usernameError =
              _usernameCheck.reason.isNotEmpty ? _usernameCheck.reason : 'Username not available.';
        case AvailabilityStatus.invalid:
          usernameError = 'Please choose a valid username.';
        case AvailabilityStatus.error:
          usernameError = "We couldn't check that username right now. ${retryHint(_usernameCheck.failure)}";
        case AvailabilityStatus.checking:
        case AvailabilityStatus.available:
        case null:
          usernameError = null;
      }
    }

    final usernameHint = _usernameCheck.status == AvailabilityStatus.available
        ? '@$normalized is available'
        : 'Lowercase letters, numbers, _ and .';

    final dob = validateDob(_year.text, _month, _day.text);
    final dobErr = _attempted ? dob.error : null;
    final genderErr = _attempted && !isValidGender(_gender) ? 'Please select your gender.' : null;
    final checking = _usernameCheck.status == AvailabilityStatus.checking;

    final genderItems = <AppSelectOption>[
      for (final g in genderOptions) AppSelectOption(value: g.value, label: g.label),
    ];
    _publishMascotCue();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthHeading(
          title: firstName.isNotEmpty ? 'Nice to meet you, $firstName' : 'Your profile',
          subtitle:
              'Pick a username and tell us a little about you. Your username is how people find you.',
        ),
        AuthField(
          label: 'Username',
          controller: _username,
          focusNode: _usernameFocus,
          maxLength: 30,
          autofillHints: const [AutofillHints.username],
          inputFormatters: const [_UsernameFormatter()],
          status: _usernameCheck.status,
          hint: usernameHint,
          error: usernameError,
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: 1.6, bottom: 6.4),
          child: Text(
            'Birthday',
            style: MeetifyyFonts.interStyle(
              size: 12.48,
              weight: TypeScale.medium,
              letterSpacingEm: 0.01,
              color: dobErr != null ? palette.messageError : palette.muted,
            ),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AuthSelect(
                value: _month,
                options: _monthOptions,
                placeholder: 'Month',
                searchable: false,
                semanticLabel: 'Birthday month',
                minMenuWidth: 128,
                error: dobErr != null ? '' : null,
                onChanged: (next) {
                  setState(() {
                    _month = next;
                    _activeSection = 'birthday';
                  });
                  _syncDraft();
                },
              ),
            ),
            const SizedBox(width: 9.6),
            Expanded(
              child: AuthField(
                label: 'Day',
                controller: _day,
                focusNode: _dayFocus,
                keyboardType: TextInputType.number,
                maxLength: 2,
                reserveMessage: false,
                invalid: dobErr != null,
                inputFormatters: const [_DayFormatter()],
              ),
            ),
            const SizedBox(width: 9.6),
            Expanded(
              child: AuthField(
                label: 'Year',
                controller: _year,
                focusNode: _yearFocus,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                maxLength: 4,
                reserveMessage: false,
                invalid: dobErr != null,
                inputFormatters: const [_DigitsOnlyMaxLength(4)],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 5.6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 20.8),
            child: dobErr == null
                ? null
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: MeetifyyIcon(
                          MeetifyyIcons.alertCircle,
                          size: 14,
                          color: palette.messageError,
                        ),
                      ),
                      const SizedBox(width: 5.6),
                      Expanded(
                        child: Text(
                          dobErr,
                          style: MeetifyyFonts.interStyle(
                            size: 12.48,
                            height: 1.35,
                            color: palette.messageError,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 6),
        AuthSelect(
          label: 'Gender',
          value: _gender,
          options: genderItems,
          placeholder: 'Select gender',
          searchable: false,
          placement: AppSelectPlacement.top,
          error: genderErr,
          reserveMessage: true,
          onChanged: (next) {
            setState(() {
              _gender = next;
              _activeSection = 'gender';
            });
            _syncDraft();
          },
        ),
        const SizedBox(height: 6),
        AuthButton(
          key: widget.actionKey,
          label: 'Continue',
          loading: checking,
          loadingLabel: 'Checking...',
          icon: MeetifyyIcons.arrowRight,
          onPressed: checking ? null : _submit,
        ),
      ],
    );
  }
}

class _UsernameFormatter extends TextInputFormatter {
  const _UsernameFormatter();

  static final _invalid = RegExp(r'[^a-z0-9_.]');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final lower = newValue.text.toLowerCase();
    if (lower.isNotEmpty && _invalid.hasMatch(lower)) return oldValue;
    final clamped = lower.length > 30 ? lower.substring(0, 30) : lower;
    final offset = math.min(newValue.selection.extentOffset, clamped.length);
    return newValue.copyWith(
      text: clamped,
      selection: TextSelection.collapsed(offset: math.max(0, offset)),
    );
  }
}

class _DayFormatter extends TextInputFormatter {
  const _DayFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final clean = newValue.text.replaceAll(RegExp(r'\D'), '');
    final clamped = clean.length > 2 ? clean.substring(0, 2) : clean;
    if (clamped.isNotEmpty) {
      final parsed = int.tryParse(clamped);
      if (parsed != null && parsed > 31) return oldValue;
    }
    final offset = math.min(newValue.selection.extentOffset, clamped.length);
    return newValue.copyWith(
      text: clamped,
      selection: TextSelection.collapsed(offset: math.max(0, offset)),
    );
  }
}

class _DigitsOnlyMaxLength extends TextInputFormatter {
  const _DigitsOnlyMaxLength(this.maxLength);

  final int maxLength;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final clean = newValue.text.replaceAll(RegExp(r'\D'), '');
    final clamped = clean.length > maxLength ? clean.substring(0, maxLength) : clean;
    final offset = math.min(newValue.selection.extentOffset, clamped.length);
    return newValue.copyWith(
      text: clamped,
      selection: TextSelection.collapsed(offset: math.max(0, offset)),
    );
  }
}
