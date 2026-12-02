import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/push/push_controller.dart';
import '../../../core/push/push_platform.dart';
import '../application/settings_controller.dart';
import '../widgets/settings_primitives.dart';

const List<({String key, String label, String description})> _pushCategories = [
  (key: 'messages', label: 'Messages', description: 'Direct and group messages'),
  (key: 'likes', label: 'Likes', description: 'Likes on your posts and comments'),
  (key: 'comments', label: 'Comments and replies', description: 'On your posts and comments'),
  (key: 'mentions', label: 'Mentions', description: 'When someone mentions you'),
  (key: 'follows', label: 'New followers', description: 'When someone follows you'),
  (key: 'activities', label: 'Activities', description: 'Invites, and people joining yours'),
  (key: 'communities', label: 'Communities', description: 'People joining or asking to join yours'),
];

/// Notifications Settings panel (`SettingsRoute.jsx` `panel === 'notifications'`
/// + `PushNotificationsSettings.jsx`).
class NotificationsPanel extends ConsumerStatefulWidget {
  const NotificationsPanel({super.key});

  @override
  ConsumerState<NotificationsPanel> createState() => _NotificationsPanelState();
}

class _NotificationsPanelState extends ConsumerState<NotificationsPanel>
    with WidgetsBindingObserver {
  bool _pushBusy = false;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_refreshPush());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_refreshPush());
    }
  }

  Future<void> _refreshPush() async {
    await ref.read(pushControllerProvider.notifier).refreshStatus();
    if (mounted) setState(() => _initialized = true);
  }

  Future<void> _toggleMasterPush(bool next) async {
    if (_pushBusy) return;
    setState(() => _pushBusy = true);
    try {
      final ctrl = ref.read(pushControllerProvider.notifier);
      if (next) {
        await ctrl.enablePush();
      } else {
        await ctrl.disablePush();
      }
    } finally {
      await ref.read(pushControllerProvider.notifier).refreshStatus();
      if (mounted) setState(() => _pushBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final settings = ref.watch(settingsControllerProvider).settings;
    final settingsCtrl = ref.read(settingsControllerProvider.notifier);
    final push = ref.watch(pushControllerProvider);
    final pushCtrl = ref.read(pushControllerProvider.notifier);

    final pushOn = push.available &&
        push.permission == PushPermissionStatus.granted &&
        push.preferences.enabled;

    Widget pushSection;
    if (!_initialized && push.loading) {
      pushSection = const _PushInfoRow(
        label: 'Push Notifications',
        description: 'Checking this device…',
      );
    } else if (!push.available) {
      final msg = switch (push.unavailableReason) {
        PushUnavailableReason.notConfigured => 'Not available in this version of the app.',
        PushUnavailableReason.serverDisabled => "Push notifications aren't available yet.",
        null => 'Not available in this version of the app.',
      };
      pushSection = _PushInfoRow(
        label: 'Push Notifications',
        description: msg,
      );
    } else if (push.permission == PushPermissionStatus.denied) {
      pushSection = Padding(
        padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Push Notifications',
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                weight: TypeScale.medium,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Turned off for Meetifyy in your phone settings.',
              style: MeetifyyFonts.interStyle(
                size: 12.5,
                height: 1.35,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            Pressable(
              onTap: () => unawaited(pushCtrl.openSystemSettings()),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Open settings',
                  style: MeetifyyFonts.interStyle(
                    size: 13.5,
                    weight: TypeScale.semibold,
                    color: colors.primaryInk,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      pushSection = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsToggleRow(
            label: 'Push Notifications',
            description: 'Alerts on this device when the app is closed',
            value: pushOn,
            enabled: !_pushBusy,
            onChanged: (next) => unawaited(_toggleMasterPush(next)),
          ),
          if (pushOn)
            for (final cat in _pushCategories) ...[
              const SettingsRowDivider(inset: false),
              SettingsToggleRow(
                label: cat.label,
                description: cat.description,
                value: push.preferences.categories.byKey(cat.key),
                leftIndent: 12,
                onChanged: (next) => unawaited(pushCtrl.setCategory(cat.key, next)),
              ),
            ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionLabel('Notification Preferences', topPadding: 6),
        SettingsCardGroup(
          children: [
            SettingsToggleRow(
              label: 'Email Notifications',
              description: 'Get emails for important activity',
              value: settings.emailNotifs,
              onChanged: (next) => unawaited(
                settingsCtrl.saveToggle(
                  key: 'emailNotifs',
                  next: next,
                  errorFallback: "Couldn't save notification settings",
                ),
              ),
            ),
            const SettingsRowDivider(inset: false),
            pushSection,
          ],
        ),
        // Their own group, shown whether or not push is on: these switches
        // also decide the in-app alert, which needs no push at all.
        const SettingsSectionLabel('Instant Match Alerts'),
        SettingsCardGroup(
          children: [
            SettingsToggleRow(
              label: 'People you follow',
              description: 'When someone you follow starts looking for a match',
              value: push.preferences.categories.instantMatchFollowing,
              onChanged: (next) =>
                  unawaited(pushCtrl.setCategory('instantMatchFollowing', next)),
            ),
            const SettingsRowDivider(inset: false),
            SettingsToggleRow(
              label: 'Your college',
              description: 'When someone from your college starts looking, without naming them',
              value: push.preferences.categories.instantMatchCollege,
              onChanged: (next) =>
                  unawaited(pushCtrl.setCategory('instantMatchCollege', next)),
            ),
          ],
        ),
      ],
    );
  }
}

class _PushInfoRow extends StatelessWidget {
  const _PushInfoRow({required this.label, required this.description});

  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: MeetifyyFonts.interStyle(
              size: 14.5,
              weight: TypeScale.medium,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            description,
            style: MeetifyyFonts.interStyle(
              size: 12.5,
              height: 1.35,
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
