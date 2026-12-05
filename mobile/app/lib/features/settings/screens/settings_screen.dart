import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_error_hooks.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/cache_maintenance.dart';
import '../../../core/system_ui/system_bars.dart';
import '../../../core/updates/patch_updater.dart';
import '../../../core/version/version_gate.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../panels/academic_panel.dart';
import '../panels/blocked_contacts_panel.dart';
import '../panels/change_password_panel.dart';
import '../panels/contact_panel.dart';
import '../panels/devices_panel.dart';
import '../panels/edit_profile_panel.dart';
import '../panels/email_panel.dart';
import '../panels/help_panel.dart';
import '../panels/notifications_panel.dart';
import '../panels/verification_panel.dart';
import '../panels/visibility_panel.dart';
import '../sheets/delete_account_flow.dart';
import '../sheets/storage_privacy_sheet.dart';
import '../widgets/settings_primitives.dart';

/// Unified two-level Settings screen (`/settings` and `/settings/:panel`)
/// matching `SettingsRoute.jsx` and `useSettingsBack.js`.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.panelSlug,
    this.helpView,
  });

  final String? panelSlug;
  final String? helpView;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _dirty = false;
  String? _cacheUsageText;
  bool _clearingCache = false;
  AccountDeletionStatus? _deletionScheduled;
  DeletionCountdownController? _deletionCountdown;

  String? get _canonicalSlug => canonicalSettingsSlug(widget.panelSlug);
  bool get _isCategory =>
      _canonicalSlug != null && settingsCategories.contains(_canonicalSlug);
  bool get _isPanel =>
      _canonicalSlug != null && settingsPanels.contains(_canonicalSlug);
  String? get _activeCategory => _isCategory ? _canonicalSlug : null;
  String? get _activePanel => _isPanel ? _canonicalSlug : null;
  String? get _validHelpView =>
      (_activePanel == 'help' &&
              (widget.helpView == 'safety' || widget.helpView == 'requests'))
          ? widget.helpView
          : null;

  @override
  void initState() {
    super.initState();
    _deletionCountdown = ref.read(deletionCountdownActiveProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _redirectIfNeeded();
      unawaited(ref.read(settingsControllerProvider.notifier).syncOnOpen());
      if (_activeCategory == 'privacy-security') {
        unawaited(_loadCacheUsage());
      }
    });
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.panelSlug != widget.panelSlug ||
        oldWidget.helpView != widget.helpView) {
      _dirty = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _redirectIfNeeded();
        if (_activeCategory == 'privacy-security') {
          unawaited(_loadCacheUsage());
        }
      });
    }
  }

  @override
  void dispose() {
    if (_deletionScheduled != null) {
      _deletionCountdown?.end();
    }
    super.dispose();
  }

  void _redirectIfNeeded() {
    final raw = widget.panelSlug;
    if (raw == null || raw.isEmpty) return;
    final canonical = canonicalSettingsSlug(raw);
    if (canonical == null) {
      GoRouter.of(context).go(Routes.settings);
      return;
    }
    if (canonical != raw) {
      final query = widget.helpView != null ? '?view=${widget.helpView}' : '';
      GoRouter.of(context).go('/settings/$canonical$query');
    }
  }

  Future<void> _loadCacheUsage() async {
    final bytes = await ref.read(cacheMaintenanceProvider).estimateUsageBytes();
    if (!mounted) return;
    setState(() => _cacheUsageText = formatCacheUsage(bytes));
  }

  Future<bool> _confirmLeaveIfDirty() async {
    if (!_dirty) return true;
    final discard = await showConfirmSheet(
      context: context,
      centered: true,
      destructive: true,
      title: 'Discard changes?',
      description:
          "You have unsaved changes. If you leave now, they won't be saved.",
      confirmText: 'Discard',
      cancelText: 'Keep editing',
    );
    if (discard && mounted) {
      setState(() => _dirty = false);
      return true;
    }
    return false;
  }

  Future<void> _handleBack() async {
    if (_deletionScheduled != null) return;
    if (!await _confirmLeaveIfDirty() || !mounted) return;
    final router = GoRouter.of(context);
    final parent = settingsParentRoute(
      activePanel: _activePanel,
      activeCategory: _activeCategory,
      helpSubView: _validHelpView,
    );
    if (router.canPop()) {
      router.pop();
      return;
    }
    router.go(parent ?? Routes.home);
  }

  Future<void> _openTarget(String location) async {
    if (!await _confirmLeaveIfDirty() || !mounted) return;
    // A tab (Campus) is switched to, never pushed: pushing a tab's page over
    // the tabs duplicated the shell's page key (a red-screen assertion).
    if (Routes.tabRoots.contains(Uri.parse(location).path)) {
      context.go(location);
      return;
    }
    unawaited(context.openPage<void>(location));
  }

  Future<void> _handleClearCache() async {
    if (_clearingCache) return;
    final confirmed = await showConfirmSheet(
      context: context,
      centered: true,
      destructive: false,
      icon: MeetifyyIcons.smartphone,
      title: 'Clear cached data?',
      description:
          "Frees space on this device. You stay signed in and nothing you haven't sent is lost.",
      confirmText: 'Clear',
      cancelText: 'Cancel',
    );
    if (!confirmed || !mounted) return;

    setState(() => _clearingCache = true);
    final toasts = ref.read(toastsProvider);
    try {
      final ok = await ref.read(cacheMaintenanceProvider).clearCachedData();
      if (!mounted) return;
      if (ok) {
        toasts.success('Cached data cleared');
      } else {
        toasts.error("Couldn't clear cached data");
      }
      await _loadCacheUsage();
    } catch (_) {
      if (mounted) toasts.error("Couldn't clear cached data");
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  Future<void> _handleDeleteAccount() async {
    final status = await runDeleteAccountFlow(context: context, ref: ref);
    if (status != null && mounted) {
      ref.read(deletionCountdownActiveProvider.notifier).begin();
      setState(() => _deletionScheduled = status);
    }
  }

  String _headerTitle() {
    if (_validHelpView != null) {
      return helpViewTitles[_validHelpView] ?? 'Help & Support';
    }
    if (_activePanel != null) {
      return settingsPanelTitles[_activePanel] ?? 'Settings';
    }
    if (_activeCategory != null) {
      return settingsCategoryTitles[_activeCategory] ?? 'Settings';
    }
    return 'Settings';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final topInset = padding.top;
    final bottomInset = padding.bottom;
    final surface = colors.surfaceScreen(MediaQuery.sizeOf(context).width);

    return PopScope(
      canPop: !_dirty && _deletionScheduled == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: SystemBarsRegion(
        dark: colors.isDark,
        child: Stack(
          children: [
            Container(
              color: surface,
              child: Column(
                children: [
                  // Borderless seamless top bar with glass pill back button & Changa One title
                  Container(
                    height: topInset + 58,
                    padding: EdgeInsets.only(top: topInset, left: 12, right: 12),
                    color: surface,
                    child: Row(
                      children: [
                        SettingsGlassBackButton(
                          onTap: () => unawaited(_handleBack()),
                        ),
                        Expanded(
                          child: Text(
                            _headerTitle(),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.changaOneStyle(
                              size: 20.8,
                              letterSpacingEm: -0.01,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 40),
                      ],
                    ),
                  ),
                  // Body
                  Expanded(
                    child: KeyboardPadding(
                      base: 0,
                      child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(0, 10, 0, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [_buildBody(), KeyboardClearance(base: bottomInset + 12)],
                      ),
                    ),
                    ),
                  ),
                ],
              ),
            ),
            if (_deletionScheduled != null)
              Positioned.fill(
                child: DeletionScheduledNotice(
                  status: _deletionScheduled!,
                  onLogout: () {
                    ref.read(deletionCountdownActiveProvider.notifier).end();
                    unawaited(ref.read(sessionControllerProvider.notifier).logout());
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_activePanel != null) {
      return switch (_activePanel!) {
        'profile' => EditProfilePanel(
            onDirtyChanged: (v) {
              if (_dirty != v) setState(() => _dirty = v);
            },
          ),
        'email' => EmailPanel(
            onNavigate: (loc) => unawaited(_openTarget(loc)),
          ),
        'academic' => AcademicPanel(
            onDirtyChanged: (v) {
              if (_dirty != v) setState(() => _dirty = v);
            },
          ),
        'verification' => const VerificationPanel(),
        'contact' => const ContactPanel(),
        'blocked-contacts' => const BlockedContactsPanel(),
        'security' => ChangePasswordPanel(
            onDirtyChanged: (v) {
              if (_dirty != v) setState(() => _dirty = v);
            },
          ),
        'devices' => const DevicesPanel(),
        'privacy' => const VisibilityPanel(),
        'notifications' => const NotificationsPanel(),
        'help' => HelpPanel(
            subView: _validHelpView,
            onNavigate: (loc) => unawaited(_openTarget(loc)),
          ),
        _ => _buildRoot(),
      };
    }

    if (_activeCategory == 'account') {
      return _buildAccountCategory();
    }
    if (_activeCategory == 'privacy-security') {
      return _buildPrivacySecurityCategory();
    }
    return _buildRoot();
  }

  Widget _buildRoot() {
    final colors = context.colors;
    final online = ref.watch(onlineProvider);
    final user = ref.watch(sessionControllerProvider).user;
    final needsAction = user?.profileCompletion?.anyNeeded ?? false;
    final rawVer = (ref.watch(appVersionProvider) ?? '1.0.0').split('+').first.trim();
    final patch = ref.watch(currentPatchProvider);
    final patchSuffix = patch == null ? '' : ' · patch $patch';
    final versionLabel = (rawVer.isNotEmpty ? 'Meetifyy · v$rawVer' : 'Meetifyy · v1.0.0') + patchSuffix;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Offline: the categories and the footer are not built at all (nothing
        // invisible keeps animating), and the offline state says why, above Log Out.
        if (!online)
          const OfflineState(
            message: 'Settings will load when you are back online.',
            padding: EdgeInsets.fromLTRB(16, 40, 16, 32),
          ),
        if (online)
        ClipRect(
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            heightFactor: online ? 1.0 : 0.0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: online ? 1.0 : 0.0,
              child: ExcludeSemantics(
                excluding: !online,
                child: IgnorePointer(
                  ignoring: !online,
                  child: SettingsCardGroup(
                  children: [
                    for (var i = 0; i < settingsRootNodes.length; i++) ...[
                      if (i > 0) const SettingsRowDivider(),
                      SettingsListRow(
                        icon: settingsRootNodes[i].icon,
                        label: settingsRootNodes[i].label,
                        showActionDot:
                            settingsRootNodes[i].slug == 'account' && needsAction,
                        onTap: () => unawaited(
                          _openTarget('/settings/${settingsRootNodes[i].slug}'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
        // Log Out card (always available, even offline)
        SettingsCardGroup(
          children: [
            SettingsListRow(
              icon: MeetifyyIcons.logOut,
              label: 'Log Out',
              onTap: () =>
                  unawaited(ref.read(sessionControllerProvider.notifier).logout()),
            ),
          ],
        ),
        // Mobile Welcome Footer (uses the real Wordmark); not built offline.
        if (online)
        ClipRect(
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            heightFactor: online ? 1.0 : 0.0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: online ? 1.0 : 0.0,
              child: ExcludeSemantics(
                excluding: !online,
                child: IgnorePointer(
                  ignoring: !online,
                  child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                  child: Column(
                    children: [
                      Opacity(
                        opacity: colors.isDark ? 0.95 : 0.9,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Wordmark(
                            height: 26,
                            tint: colors.isDark ? const Color(0xFFFFFFFF) : null,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          _WelcomeLink('About', () => unawaited(_openTarget(Routes.about))),
                          _WelcomeLink(
                            'Help & Support',
                            () => unawaited(_openTarget('/help-and-support')),
                          ),
                          _WelcomeLink(
                            'Privacy Policy',
                            () => unawaited(_openTarget('/privacy-policy')),
                          ),
                          _WelcomeLink(
                            'Terms of Service',
                            () => unawaited(_openTarget('/terms-and-conditions')),
                          ),
                          _WelcomeLink(
                            'Community Guidelines',
                            () => unawaited(_openTarget('/community-guidelines')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        versionLabel,
                        style: MeetifyyFonts.interStyle(size: 12, color: colors.textLight),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ],
    );
  }

  Widget _buildAccountCategory() {
    final flags = ref.watch(sessionControllerProvider).user?.profileCompletion;
    final needsGender = flags?.needsGender ?? false;
    final needsEmail = flags?.needsPersonalEmail ?? false;

    return SettingsCardGroup(
      children: [
        SettingsListRow(
          icon: MeetifyyIcons.pencil,
          label: 'Edit Profile',
          description: needsGender ? 'Add your gender' : null,
          showActionDot: needsGender,
          onTap: () => unawaited(_openTarget('/settings/profile')),
        ),
        const SettingsRowDivider(),
        SettingsListRow(
          icon: MeetifyyIcons.mail,
          label: 'Email',
          description: needsEmail ? 'Add a personal email' : null,
          showActionDot: needsEmail,
          onTap: () => unawaited(_openTarget('/settings/email')),
        ),
        const SettingsRowDivider(),
        SettingsListRow(
          icon: MeetifyyIcons.graduationCap,
          label: 'Academic Info',
          onTap: () => unawaited(_openTarget('/settings/academic')),
        ),
        const SettingsRowDivider(),
        SettingsListRow(
          icon: MeetifyyIcons.shield,
          label: 'Account Verification',
          onTap: () => unawaited(_openTarget('/settings/verification')),
        ),
      ],
    );
  }

  Widget _buildPrivacySecurityCategory() {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCardGroup(
          children: [
            SettingsListRow(
              icon: MeetifyyIcons.messageCircle,
              label: 'Who can contact me',
              onTap: () => unawaited(_openTarget('/settings/contact')),
            ),
            const SettingsRowDivider(),
            SettingsListRow(
              icon: MeetifyyIcons.ban,
              label: 'Blocked Contacts',
              onTap: () => unawaited(_openTarget('/settings/blocked-contacts')),
            ),
            const SettingsRowDivider(),
            SettingsListRow(
              icon: MeetifyyIcons.lock,
              label: 'Change Password',
              onTap: () => unawaited(_openTarget('/settings/security')),
            ),
            const SettingsRowDivider(),
            SettingsListRow(
              icon: MeetifyyIcons.devices,
              label: 'Devices',
              onTap: () => unawaited(_openTarget('/settings/devices')),
            ),
            const SettingsRowDivider(),
            SettingsListRow(
              icon: MeetifyyIcons.cookie,
              label: 'Storage & Privacy',
              onTap: () => unawaited(showStoragePrivacySheet(context, ref)),
            ),
            const SettingsRowDivider(),
            SettingsListRow(
              icon: MeetifyyIcons.smartphone,
              label: 'Clear cached data',
              description: _clearingCache ? 'Clearing…' : _cacheUsageText,
              disabled: _clearingCache,
              onTap: () => unawaited(_handleClearCache()),
            ),
          ],
        ),
        const SettingsSectionLabel('Danger zone', topPadding: 12),
        SettingsCardGroup(
          borderColor: colors.danger.withValues(alpha: colors.isDark ? 0.35 : 0.28),
          children: [
            SettingsListRow(
              icon: MeetifyyIcons.trash2,
              label: 'Delete Account',
              danger: true,
              onTap: () => unawaited(_handleDeleteAccount()),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: settingsGutter + 4, vertical: 2),
          child: Text(
            'Deleting your account removes your profile, posts and messages. You have 30 days to change your mind before anything is erased.',
            style: MeetifyyFonts.interStyle(
              size: 12.4,
              height: 1.45,
              color: colors.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}

class _WelcomeLink extends StatelessWidget {
  const _WelcomeLink(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      child: Text(
        label,
        style: MeetifyyFonts.interStyle(
          size: 12.8,
          weight: TypeScale.medium,
          color: colors.textMuted,
        ),
      ),
    );
  }
}
