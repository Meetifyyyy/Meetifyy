import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

/// Change Password panel (`SettingsRoute.jsx` `panel === 'security'`).
class ChangePasswordPanel extends ConsumerStatefulWidget {
  const ChangePasswordPanel({
    super.key,
    required this.onDirtyChanged,
  });

  final ValueChanged<bool> onDirtyChanged;

  @override
  ConsumerState<ChangePasswordPanel> createState() => _ChangePasswordPanelState();
}

class _ChangePasswordPanelState extends ConsumerState<ChangePasswordPanel> {
  final TextEditingController _current = TextEditingController();
  final TextEditingController _next = TextEditingController();
  final TextEditingController _confirm = TextEditingController();

  bool _showCurrent = false;
  bool _showNext = false;
  bool _showConfirm = false;
  bool _saving = false;
  Map<String, String> _errors = const <String, String>{};

  void _emitDirty() {
    widget.onDirtyChanged(
      _current.text.isNotEmpty || _next.text.isNotEmpty || _confirm.text.isNotEmpty,
    );
  }

  void _clearError(String key) {
    if (_errors.containsKey(key)) {
      setState(() {
        final copy = Map<String, String>.of(_errors)..remove(key);
        _errors = copy;
      });
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    final validation = validatePasswordChange(
      currentPassword: _current.text,
      newPassword: _next.text,
      confirmPassword: _confirm.text,
    );
    if (validation.isNotEmpty) {
      setState(() => _errors = validation);
      return;
    }

    setState(() {
      _saving = true;
      _errors = const <String, String>{};
    });

    final toasts = ref.read(toastsProvider);
    try {
      await ref.read(settingsControllerProvider.notifier).changePassword(
            currentPassword: _current.text,
            newPassword: _next.text,
          );
      if (!mounted) return;
      _current.clear();
      _next.clear();
      _confirm.clear();
      setState(() {
        _showCurrent = false;
        _showNext = false;
        _showConfirm = false;
        _errors = const <String, String>{};
      });
      _emitDirty();
      toasts.success('Password changed');
    } on HttpFailure catch (err) {
      if (!mounted) return;
      final lowerMsg = err.message.toLowerCase();
      if (err.code == 'WRONG_CURRENT_PASSWORD' ||
          err.status == 401 ||
          lowerMsg.contains('incorrect')) {
        setState(() => _errors = const {'current': 'Current password is incorrect'});
      } else if (err.code == 'PASSWORD_REUSE') {
        setState(() => _errors = const {'new': 'Must differ from your current password'});
      } else {
        toasts.error(
          err.message.trim().isNotEmpty ? err.message.trim() : "Couldn't change password",
        );
      }
    } on ApiFailure catch (err) {
      if (!mounted) return;
      toasts.error(
        err.message.trim().isNotEmpty ? err.message.trim() : "Couldn't change password",
      );
    } catch (_) {
      if (mounted) toasts.error("Couldn't change password");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    Widget eyeToggle({
      required bool shown,
      required String showLabel,
      required String hideLabel,
      required VoidCallback onToggle,
    }) =>
        Semantics(
          button: true,
          label: shown ? hideLabel : showLabel,
          child: Pressable(
            onTap: _saving ? null : onToggle,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: MeetifyyIcon(
                shown ? MeetifyyIcons.eyeOff : MeetifyyIcons.eye,
                size: 18,
                color: colors.textMuted,
              ),
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCardGroup(
          children: [
            SettingsTextFieldRow(
              label: 'Current Password',
              controller: _current,
              obscureText: !_showCurrent,
              enabled: !_saving,
              error: _errors['current'],
              onChanged: (_) {
                _clearError('current');
                _emitDirty();
              },
              onSubmitted: (_) => _submit(),
              trailing: eyeToggle(
                shown: _showCurrent,
                showLabel: 'Show current password',
                hideLabel: 'Hide current password',
                onToggle: () => setState(() => _showCurrent = !_showCurrent),
              ),
            ),
            const SettingsRowDivider(inset: false),
            SettingsTextFieldRow(
              label: 'New Password',
              controller: _next,
              obscureText: !_showNext,
              enabled: !_saving,
              error: _errors['new'],
              onChanged: (_) {
                _clearError('new');
                _emitDirty();
              },
              onSubmitted: (_) => _submit(),
              trailing: eyeToggle(
                shown: _showNext,
                showLabel: 'Show new password',
                hideLabel: 'Hide new password',
                onToggle: () => setState(() => _showNext = !_showNext),
              ),
            ),
            const SettingsRowDivider(inset: false),
            SettingsTextFieldRow(
              label: 'Confirm New Password',
              controller: _confirm,
              obscureText: !_showConfirm,
              enabled: !_saving,
              error: _errors['confirm'],
              onChanged: (_) {
                _clearError('confirm');
                _emitDirty();
              },
              onSubmitted: (_) => _submit(),
              trailing: eyeToggle(
                shown: _showConfirm,
                showLabel: 'Show confirm password',
                hideLabel: 'Hide confirm password',
                onToggle: () => setState(() => _showConfirm = !_showConfirm),
              ),
            ),
          ],
        ),
        SettingsPrimaryButton(
          label: _saving ? 'Updating…' : 'Change Password',
          loading: _saving,
          onPressed: _saving ? null : _submit,
        ),
      ],
    );
  }
}
