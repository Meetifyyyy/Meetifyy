import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/app_select.dart';
import '../application/settings_controller.dart';
import '../widgets/settings_primitives.dart';

/// Same wording and order as the website (`ContactSettingsPanel.jsx`).
const _settings = [
  (key: 'whoCanAddToGroups', label: 'Add me to groups', desc: 'Who can add or invite you'),
  (key: 'whoCanInviteToActivities', label: 'Invite me to activities', desc: 'Who can send you invites'),
  (key: 'whoCanMention', label: 'Mention me', desc: 'Who can notify you with @'),
];

const _options = [
  AppSelectOption(value: 'everyone', label: 'Everyone'),
  AppSelectOption(value: 'following', label: 'People I follow'),
  AppSelectOption(value: 'nobody', label: 'No one'),
];

/// Settings > Privacy & Security > Who can contact me.
class ContactPanel extends ConsumerWidget {
  const ContactPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).settings;
    final ctrl = ref.read(settingsControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        SettingsCardGroup(
          children: [
            for (final (i, s) in _settings.indexed) ...[
              if (i > 0) const SettingsRowDivider(),
              SettingsChoiceRow(
                label: s.label,
                description: s.desc,
                value: settings.contactChoice(s.key),
                options: _options,
                onChanged: (value) => unawaited(ctrl.chooseContact(s.key, value)),
              ),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: settingsGutter + 4, vertical: 2),
          child: Text(
            'Groups and activities you’re already in stay as they are. '
            'Messages from people you don’t follow wait in Requests.',
            style: MeetifyyFonts.interStyle(size: 12, height: 1.4, color: context.colors.textMuted),
          ),
        ),
      ],
    );
  }
}
