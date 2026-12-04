import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/validation/date_of_birth.dart';
import '../../../shared/validation/gender.dart';
import '../../../shared/widgets/app_select.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

const List<AppSelectOption> _monthOptions = [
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

/// Edit Profile panel (`SettingsRoute.jsx` `panel === 'profile'`).
class EditProfilePanel extends ConsumerStatefulWidget {
  const EditProfilePanel({
    super.key,
    required this.onDirtyChanged,
  });

  final ValueChanged<bool> onDirtyChanged;

  @override
  ConsumerState<EditProfilePanel> createState() => _EditProfilePanelState();
}

class _EditProfilePanelState extends ConsumerState<EditProfilePanel> {
  final TextEditingController _displayName = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _bio = TextEditingController();
  final TextEditingController _dobDay = TextEditingController();
  final TextEditingController _dobYear = TextEditingController();

  final FocusNode _dayFocus = FocusNode();
  final FocusNode _yearFocus = FocusNode();

  String _gender = '';
  String _dobMonth = '';
  String _lastValidDay = '';
  bool _dobAttempted = false;
  bool _saving = false;

  String _baseDisplayName = '';
  String _baseBio = '';
  String _baseGender = '';
  String _baseYear = '';
  String _baseMonth = '';
  String _baseDay = '';

  @override
  void initState() {
    super.initState();
    _seedFromUser(ref.read(sessionControllerProvider).user);
  }

  void _seedFromUser(CurrentUser? user) {
    _baseDisplayName = (user?.displayName ?? '').trim();
    _baseBio = (user?.bio ?? '').trim();
    _baseGender = user?.gender ?? '';
    final dob = parseDobParts(user?.birthday);
    _baseYear = dob.year;
    _baseMonth = dob.month;
    _baseDay = dob.day;

    _displayName.text = _baseDisplayName;
    _username.text = user?.username ?? '';
    _bio.text = _baseBio;
    _gender = _baseGender;
    _dobMonth = _baseMonth;
    _dobDay.text = _baseDay;
    _lastValidDay = _baseDay;
    _dobYear.text = _baseYear;
    _dobAttempted = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emitDirty();
    });
  }

  bool get _isDirty {
    if (_displayName.text.trim() != _baseDisplayName) return true;
    if (_bio.text.trim() != _baseBio) return true;
    if (_gender != _baseGender) return true;
    if (_dobYear.text.trim() != _baseYear) return true;
    final mInt = int.tryParse(_dobMonth.trim());
    final baseMInt = int.tryParse(_baseMonth);
    if (mInt != baseMInt) return true;
    final dInt = int.tryParse(_dobDay.text.trim());
    final baseDInt = int.tryParse(_baseDay);
    if (dInt != baseDInt) return true;
    return false;
  }

  void _emitDirty() {
    widget.onDirtyChanged(_isDirty);
  }

  String? get _inlineDobError {
    if (!_dobAttempted) return null;
    if (_dobYear.text.trim().isEmpty &&
        _dobMonth.trim().isEmpty &&
        _dobDay.text.trim().isEmpty) {
      return null;
    }
    return validateDob(_dobYear.text, _dobMonth, _dobDay.text).error;
  }

  Future<void> _save() async {
    if (_saving) return;
    final toasts = ref.read(toastsProvider);
    final name = _displayName.text.trim();
    final bio = _bio.text.trim();

    if (name.length > 30) {
      toasts.error('Name too long (max 30)');
      return;
    }
    if (bio.length > 200) {
      toasts.error('Bio too long (max 200)');
      return;
    }

    String? finalBirthday;
    final anyDob = _dobYear.text.trim().isNotEmpty ||
        _dobMonth.trim().isNotEmpty ||
        _dobDay.text.trim().isNotEmpty;
    if (anyDob) {
      setState(() => _dobAttempted = true);
      final check = validateDob(_dobYear.text, _dobMonth, _dobDay.text);
      if (check.error != null || check.date == null) {
        toasts.error(check.error ?? 'Invalid date of birth');
        return;
      }
      finalBirthday = check.date;
    }

    setState(() => _saving = true);
    try {
      await ref.read(settingsControllerProvider.notifier).saveProfile(
            displayName: name,
            bio: bio,
            birthday: finalBirthday,
            gender: _gender.isNotEmpty ? _gender : null,
          );
      if (!mounted) return;
      _baseDisplayName = name;
      _baseBio = bio;
      if (_gender.isNotEmpty) _baseGender = _gender;
      if (finalBirthday != null) {
        final norm = parseDobParts(finalBirthday);
        _baseYear = norm.year;
        _baseMonth = norm.month;
        _baseDay = norm.day;
        _dobMonth = norm.month;
        _dobDay.text = norm.day;
        _dobYear.text = norm.year;
      }
      setState(() => _dobAttempted = false);
      _emitDirty();
      toasts.success('Profile updated');
    } on ApiFailure catch (err) {
      if (!mounted) return;
      toasts.error(
        err.message.trim().isNotEmpty ? err.message.trim() : "Couldn't save profile",
      );
    } catch (_) {
      if (mounted) toasts.error("Couldn't save profile");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _displayName.dispose();
    _username.dispose();
    _bio.dispose();
    _dobDay.dispose();
    _dobYear.dispose();
    _dayFocus.dispose();
    _yearFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    ref.listen<CurrentUser?>(
      sessionControllerProvider.select((s) => s.user),
      (prev, next) {
        if (next != null && !_isDirty && !_saving) {
          setState(() => _seedFromUser(next));
        }
      },
    );
    final dobError = _inlineDobError;
    final genderOpts = [
      for (final g in genderOptions) AppSelectOption(value: g.value, label: g.label),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCardGroup(
          children: [
            SettingsTextFieldRow(
              label: 'Display Name',
              controller: _displayName,
              maxLength: 30,
              enabled: !_saving,
              onChanged: (_) => _emitDirty(),
            ),
            const SettingsRowDivider(inset: false),
            SettingsTextFieldRow(
              label: 'Username',
              controller: _username,
              enabled: false,
            ),
            const SettingsRowDivider(inset: false),
            SettingsTextFieldRow(
              label: 'Bio',
              controller: _bio,
              maxLength: 200,
              enabled: !_saving,
              onChanged: (_) => _emitDirty(),
            ),
            const SettingsRowDivider(inset: false),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Gender',
                    style: MeetifyyFonts.interStyle(
                      size: TypeScale.sizeSm,
                      weight: TypeScale.medium,
                      height: TypeScale.leadingSnug,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppSelect(
                    value: _gender,
                    options: genderOpts,
                    placeholder: 'Select gender',
                    enabled: !_saving,
                    searchable: false,
                    reserveMessage: false,
                    onChanged: (next) {
                      setState(() => _gender = next);
                      _emitDirty();
                    },
                  ),
                ],
              ),
            ),
            const SettingsRowDivider(inset: false),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Birthday',
                    style: MeetifyyFonts.interStyle(
                      size: TypeScale.sizeSm,
                      weight: TypeScale.medium,
                      height: TypeScale.leadingSnug,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Row(
                      children: [
                        Expanded(
                          child: AppSelect(
                            value: _dobMonth,
                            options: _monthOptions,
                            placeholder: 'Month',
                            enabled: !_saving,
                            searchable: false,
                            placement: AppSelectPlacement.top,
                            reserveMessage: false,
                            onChanged: (next) {
                              setState(() {
                                _dobMonth = next;
                                _dobAttempted = false;
                              });
                              _emitDirty();
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _DobBox(
                            controller: _dobDay,
                            focusNode: _dayFocus,
                            placeholder: 'Day',
                            maxLength: 2,
                            enabled: !_saving,
                            invalid: dobError != null,
                            onChanged: (raw) {
                              final digits = raw.replaceAll(RegExp(r'\D'), '');
                              final clamped = digits.length > 2 ? digits.substring(0, 2) : digits;
                              final parsed = int.tryParse(clamped);
                              final accepted =
                                  (parsed != null && parsed > 31) ? _lastValidDay : clamped;
                              _lastValidDay = accepted;
                              if (accepted != _dobDay.text) {
                                _dobDay.value = TextEditingValue(
                                  text: accepted,
                                  selection: TextSelection.collapsed(offset: accepted.length),
                                );
                              }
                              setState(() => _dobAttempted = false);
                              _emitDirty();
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _DobBox(
                            controller: _dobYear,
                            focusNode: _yearFocus,
                            placeholder: 'Year',
                            maxLength: 4,
                            enabled: !_saving,
                            invalid: dobError != null,
                            onChanged: (raw) {
                              final digits = raw.replaceAll(RegExp(r'\D'), '');
                              final clamped = digits.length > 4 ? digits.substring(0, 4) : digits;
                              if (clamped != _dobYear.text) {
                                _dobYear.value = TextEditingValue(
                                  text: clamped,
                                  selection: TextSelection.collapsed(offset: clamped.length),
                                );
                              }
                              setState(() => _dobAttempted = false);
                              _emitDirty();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (dobError != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        MeetifyyIcon(MeetifyyIcons.alertCircle, size: 12, color: colors.danger),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            dobError,
                            style: MeetifyyFonts.interStyle(
                              size: 12.2,
                              color: colors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        SettingsPrimaryButton(
          label: _saving ? 'Saving…' : 'Save Changes',
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}

class _DobBox extends StatelessWidget {
  const _DobBox({
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    required this.maxLength,
    required this.enabled,
    required this.invalid,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final int maxLength;
  final bool enabled;
  final bool invalid;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? () => openKeyboard(focusNode) : null,
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, focusNode]),
        builder: (context, _) {
          final focused = focusNode.hasFocus;
          return Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: colors.isDark
                  ? const Color.fromRGBO(255, 255, 255, 0.06)
                  : colors.bgSoft,
              borderRadius: BorderRadius.circular(12),
              border: invalid
                  ? Border.all(color: colors.danger, width: 2)
                  : (focused ? Border.all(color: colors.primaryInk, width: 2) : null),
            ),
            alignment: Alignment.center,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (controller.text.isEmpty)
                  IgnorePointer(
                    child: Text(
                      placeholder,
                      textAlign: TextAlign.center,
                      style: MeetifyyFonts.interStyle(
                        size: 15,
                        weight: TypeScale.medium,
                        color: colors.textLight,
                      ),
                    ),
                  ),
                EditableText(
                  controller: controller,
                  focusNode: focusNode,
                  readOnly: !enabled,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  style: MeetifyyFonts.interStyle(
                    size: 15,
                    weight: TypeScale.medium,
                    color: colors.textMain,
                  ),
                  cursorColor: colors.primaryInk,
                  backgroundCursorColor: colors.textLight,
                  selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                  selectionControls: materialTextSelectionHandleControls,
                  contextMenuBuilder: (ctx, state) =>
                      AdaptiveTextSelectionToolbar.editableText(editableTextState: state),
                  onChanged: onChanged,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
