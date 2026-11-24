import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

/// Devices / active sessions panel (`DevicesPanel.jsx`).
class DevicesPanel extends ConsumerStatefulWidget {
  const DevicesPanel({super.key});

  @override
  ConsumerState<DevicesPanel> createState() => _DevicesPanelState();
}

class _DevicesPanelState extends ConsumerState<DevicesPanel>
    with WidgetsBindingObserver {
  String? _revokingId;
  bool _confirmingOthers = false;
  bool _revokingOthers = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      ref.invalidate(activeSessionsProvider);
    }
  }

  Future<void> _revokeOne(AuthSessionInfo session) async {
    if (_revokingId != null || _revokingOthers) return;
    setState(() => _revokingId = session.id);
    final toasts = ref.read(toastsProvider);
    try {
      await ref.read(apiProvider).auth.revokeSession(session.id);
      if (!mounted) return;
      toasts.success('Signed out of that device');
    } on ApiFailure catch (err) {
      if (!mounted) return;
      toasts.error(
        err.message.trim().isNotEmpty
            ? err.message.trim()
            : "Couldn't sign out that device",
      );
    } catch (_) {
      if (mounted) toasts.error("Couldn't sign out that device");
    } finally {
      ref.invalidate(activeSessionsProvider);
      if (mounted) setState(() => _revokingId = null);
    }
  }

  Future<void> _revokeOthers() async {
    if (_revokingOthers) return;
    setState(() => _revokingOthers = true);
    final toasts = ref.read(toastsProvider);
    try {
      final res = await ref.read(apiProvider).auth.revokeAllSessions(scope: 'others');
      if (!mounted) return;
      setState(() => _confirmingOthers = false);
      if (res.revoked > 0) {
        toasts.success(
          'Signed out of ${res.revoked} other device${res.revoked == 1 ? '' : 's'}',
        );
      } else {
        toasts.success('No other devices were signed in');
      }
    } on ApiFailure catch (err) {
      if (!mounted) return;
      toasts.error(
        err.message.trim().isNotEmpty
            ? err.message.trim()
            : "Couldn't sign out the other devices",
      );
    } catch (_) {
      if (mounted) toasts.error("Couldn't sign out the other devices");
    } finally {
      ref.invalidate(activeSessionsProvider);
      if (mounted) setState(() => _revokingOthers = false);
    }
  }

  String _describeRow(AuthSessionInfo session) {
    final where = session.isApp ? 'Meetifyy app' : 'Website';
    if (session.current) return '$where · Active now';
    final rel = formatDeviceLastActive(session.lastActiveAt);
    return rel.isEmpty ? where : '$where · Last active $rel';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sessionsAsync = ref.watch(activeSessionsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(settingsGutter, 2, settingsGutter, 14),
          child: Text(
            "You're signed in on these devices. If you don't recognise one, sign it out. It stops working straight away.",
            style: MeetifyyFonts.interStyle(
              size: 13.5,
              height: 1.5,
              color: colors.textMuted,
            ),
          ),
        ),
        sessionsAsync.when(
          loading: () => SettingsCardGroup(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SettingsRowDivider(),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
                  child: Row(
                    children: [
                      SettingsSkeletonBox(width: 36, height: 36, radius: 10),
                      SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SettingsSkeletonBox(width: 140, height: 14, radius: 6),
                          SizedBox(height: 6),
                          SettingsSkeletonBox(width: 100, height: 12, radius: 6),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          error: (_, _) => SettingsCardGroup(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                "Couldn't load your devices.",
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 14.5, color: colors.textMuted),
              ),
              const SizedBox(height: 12),
              Center(
                child: ActionButton(
                  label: 'Try again',
                  tone: ActionButtonTone.secondary,
                  onPressed: () => ref.invalidate(activeSessionsProvider),
                ),
              ),
            ],
          ),
          data: (sessions) {
            if (sessions.isEmpty) {
              return SettingsCardGroup(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    'No signed-in devices found.',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(size: 14.5, color: colors.textMuted),
                  ),
                ],
              );
            }

            final others = [for (final s in sessions) if (!s.current) s];
            final surfaceColor = colors.isDark ? colors.bgAlt : colors.bgWhite;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsCardGroup(
                  children: [
                    for (var i = 0; i < sessions.length; i++) ...[
                      if (i > 0) const SettingsRowDivider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: settingsGutter,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: colors.bgSoft,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  alignment: Alignment.center,
                                  child: MeetifyyIcon(
                                    sessions[i].isApp
                                        ? MeetifyyIcons.smartphone
                                        : MeetifyyIcons.devices,
                                    size: 20,
                                    color: colors.textMain,
                                  ),
                                ),
                                if (sessions[i].current)
                                  Positioned(
                                    right: -2,
                                    bottom: -2,
                                    child: Container(
                                      width: 11,
                                      height: 11,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF10B981),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: surfaceColor,
                                          width: 2.2,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    sessions[i].deviceName.isNotEmpty
                                        ? sessions[i].deviceName
                                        : 'Unknown device',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeetifyyFonts.interStyle(
                                      size: 14.5,
                                      weight: TypeScale.semibold,
                                      color: colors.textMain,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _describeRow(sessions[i]),
                                    style: MeetifyyFonts.interStyle(
                                      size: 12.4,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!sessions[i].current) ...[
                              const SizedBox(width: 10),
                              Semantics(
                                button: true,
                                label:
                                    'Sign out ${sessions[i].deviceName.isNotEmpty ? sessions[i].deviceName : 'this device'}',
                                child: Pressable(
                                  onTap: _revokingId != null
                                      ? null
                                      : () => unawaited(_revokeOne(sessions[i])),
                                  enabled: _revokingId == null,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.bgSoft,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: colors.borderLight),
                                    ),
                                    child: Text(
                                      _revokingId == sessions[i].id
                                          ? 'Signing out…'
                                          : 'Sign out',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.8,
                                        weight: TypeScale.semibold,
                                        color: colors.textMain,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                if (others.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(settingsGutter, 4, settingsGutter, 12),
                    child: !_confirmingOthers
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Pressable(
                              onTap: () => setState(() => _confirmingOthers = true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                decoration: BoxDecoration(
                                  color: colors.isDark ? colors.bgAlt : colors.bgWhite,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: colors.danger.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    MeetifyyIcon(
                                      MeetifyyIcons.logOut,
                                      size: 15,
                                      color: colors.danger,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Sign out of all other devices',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeetifyyFonts.interStyle(
                                          size: 13.8,
                                          weight: TypeScale.semibold,
                                          color: colors.danger,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colors.bgSoft,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: colors.borderLight),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Sign out of ${others.length} other device${others.length == 1 ? '' : 's'}? This device stays signed in.',
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.5,
                                    height: 1.45,
                                    color: colors.textMain,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  alignment: WrapAlignment.start,
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    ActionButton(
                                      label: _revokingOthers ? 'Signing out…' : 'Sign them out',
                                      tone: ActionButtonTone.danger,
                                      onPressed: _revokingOthers
                                          ? null
                                          : () => unawaited(_revokeOthers()),
                                    ),
                                    ActionButton(
                                      label: 'Cancel',
                                      tone: ActionButtonTone.secondary,
                                      onPressed: _revokingOthers
                                          ? null
                                          : () => setState(() => _confirmingOthers = false),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
