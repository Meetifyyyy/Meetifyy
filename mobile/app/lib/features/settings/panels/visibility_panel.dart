import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/settings_controller.dart';
import '../widgets/settings_primitives.dart';

/// Visibility Settings panel (`SettingsRoute.jsx` `panel === 'privacy'`).
/// All 3 switches save immediately with optimistic toggle + sequenced rollback.
class VisibilityPanel extends ConsumerWidget {
  const VisibilityPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).settings;
    final ctrl = ref.read(settingsControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionLabel('Profile Visibility', topPadding: 6),
        SettingsCardGroup(
          children: [
            SettingsToggleRow(
              label: 'Private Profile',
              description: 'Only approved followers see your posts',
              value: settings.privateProfile,
              onChanged: (next) => unawaited(
                ctrl.saveToggle(
                  key: 'privateProfile',
                  next: next,
                  errorFallback: "Couldn't save privacy settings",
                ),
              ),
            ),
          ],
        ),
        const SettingsSectionLabel('Online Status & Presence', topPadding: 10),
        SettingsCardGroup(
          children: [
            SettingsToggleRow(
              label: 'Show Online Status',
              description: "Allow other users to see when you're online.",
              value: settings.showOnlineStatus,
              onChanged: (next) => unawaited(
                ctrl.saveToggle(
                  key: 'showOnlineStatus',
                  next: next,
                  errorFallback: "Couldn't save privacy settings",
                ),
              ),
            ),
            const SettingsRowDivider(inset: false),
            SettingsToggleRow(
              label: 'Read Receipts',
              description: "Allow others to know when you've read their messages.",
              value: settings.readReceipts,
              onChanged: (next) => unawaited(
                ctrl.saveToggle(
                  key: 'readReceipts',
                  next: next,
                  errorFallback: "Couldn't save privacy settings",
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
