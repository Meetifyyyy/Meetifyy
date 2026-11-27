import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/account/account_errors.dart';
import '../../communities/communities.dart' show CommunityAvatar, myCommunitiesProvider;
import '../../../shared/account/personal_email_form.dart';
import '../../../shared/account/reauth_sheet.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

/// Account Email panel (`SettingsEmailPanel.jsx`): Sign-in email change with
/// reauth + OTP, cooldown gating, and College email status / change / remove.
class EmailPanel extends ConsumerStatefulWidget {
  const EmailPanel({
    super.key,
    required this.onNavigate,
  });

  final ValueChanged<String> onNavigate;

  @override
  ConsumerState<EmailPanel> createState() => _EmailPanelState();
}

class _EmailPanelState extends ConsumerState<EmailPanel> {
  bool _changingPersonal = false;
  bool _removingCollege = false;

  late final ReauthSession _removeReauth = ReauthSession(
    purpose: 'college_email_remove',
    description:
        "For your security, confirm it's you before removing your college email.",
  );

  DateTime? _activeCooldown(Object? rawIso) {
    if (rawIso is! String || rawIso.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(rawIso.trim());
    if (parsed == null) return null;
    return parsed.isAfter(DateTime.now()) ? parsed : null;
  }

  Future<void> _removeCollegeEmail(int? joinedCount) async {
    if (_removingCollege) return;
    final leaveLine = describeCampusCommunityLeave(joinedCount);
    final parts = <String>[
      'Campus and your college directory close for you straight away.',
      ?leaveLine,
      'Your posts, profile and other communities stay. You can add a college email again after 30 days.',
    ];

    final confirmed = await showConfirmSheet(
      context: context,
      centered: true,
      destructive: true,
      title: 'Remove college email?',
      description: parts.join(' '),
      confirmText: 'Continue',
      cancelText: 'Keep it',
    );
    if (!confirmed || !mounted) return;

    setState(() => _removingCollege = true);
    final toasts = ref.read(toastsProvider);
    try {
      final api = ref.read(apiProvider).campus;
      await withReauth<void>(
        session: _removeReauth,
        context: context,
        request: (token) => api.removeAffiliation(reauthToken: token),
      );
      _removeReauth.invalidate();
      if (!mounted) return;
      await ref.read(sessionControllerProvider.notifier).patchProfile({
        'campusAffiliation': null,
        'collegeEmail': null,
        'collegeId': null,
      });
      ref.invalidate(accountEmailStatusProvider);
      ref.invalidate(campusStandingProvider);
      toasts.success('College email removed');
    } on ReauthCancelledException {
      // Closed cleanly.
    } on HttpFailure catch (err) {
      if (!mounted) return;
      toasts.error(describeCampusOtpError(err));
      if (err.code == 'CAMPUS_COMMUNITY_OWNER') {
        ref.invalidate(campusStandingProvider);
      }
    } catch (err) {
      if (mounted) toasts.error(describeCampusOtpError(err));
    } finally {
      if (mounted) setState(() => _removingCollege = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider).user;
    final statusAsync = ref.watch(accountEmailStatusProvider);
    final standingAsync = ref.watch(campusStandingProvider);

    final statusMap = statusAsync.asData?.value ?? const <String, Object?>{};
    final cooldowns = statusMap['cooldowns'] is Map
        ? Map<String, Object?>.from(statusMap['cooldowns']! as Map)
        : const <String, Object?>{};

    final loginEmail = (statusMap['email'] as String?)?.trim().isNotEmpty == true
        ? (statusMap['email']! as String).trim()
        : (user?.email ?? '');
    final standing = standingAsync.asData?.value;
    final affiliation = standing?.affiliation ??
        (user?.hasActiveCampusAffiliation == true ? user?.campusAffiliation : null);
    final hasActiveAffiliation = affiliation?.isActive == true;
    final collegeEmail = affiliation?.collegeEmail ??
        (statusMap['collegeEmail'] as String?) ??
        user?.collegeEmail;
    final collegeName = affiliation?.collegeName ?? user?.collegeName ?? 'Your college';

    final personalUntil = _activeCooldown(cooldowns['personal']);
    final collegeUntil = _activeCooldown(cooldowns['college']);
    final needsPersonalEmail = statusMap['needsPersonalEmail'] == true ||
        (user?.profileCompletion?.needsPersonalEmail ?? false);
    final sameAsCollege = needsPersonalEmail ||
        (hasActiveAffiliation &&
            loginEmail.isNotEmpty &&
            collegeEmail != null &&
            loginEmail.toLowerCase() == collegeEmail.toLowerCase());

    final ownedCommunities =
        standing?.ownedCommunities ?? const <CampusOwnedCommunity>[];
    final joinedCount = standing?.joinedCommunitiesCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionLabel('Sign-in email', topPadding: 6),
        SettingsCardGroup(
          children: [
            SettingsListRow(
              icon: MeetifyyIcons.mail,
              label: loginEmail.isNotEmpty ? loginEmail : 'Not set',
              // One line instead of a separate note box.
              description: sameAsCollege
                  ? 'Your college email. Add a personal one to keep access after graduating.'
                  : 'Used to sign in',
              showChevron: false,
            ),
            const SettingsRowDivider(inset: false),
            if (_changingPersonal && personalUntil == null)
              Padding(
                padding: const EdgeInsets.all(settingsGutter),
                child: PersonalEmailForm(
                  submitLabel: sameAsCollege ? 'Add personal email' : 'Change email',
                  alignActionsEnd: true,
                  reauthFirst: true,
                  onCancel: () => setState(() => _changingPersonal = false),
                  onDone: (nextEmail) {
                    setState(() => _changingPersonal = false);
                    ref.invalidate(accountEmailStatusProvider);
                    ref.read(toastsProvider).success(
                          nextEmail != null && nextEmail.isNotEmpty
                              ? 'You now sign in with $nextEmail'
                              : 'Email updated',
                        );
                  },
                ),
              )
            else if (personalUntil != null)
              SettingsListRow(
                icon: MeetifyyIcons.clock,
                label: 'Change sign-in email',
                description: 'Available again on ${formatEligibleDate(personalUntil)}',
                showChevron: false,
                disabled: true,
              )
            else
              SettingsListRow(
                icon: sameAsCollege ? MeetifyyIcons.plus : MeetifyyIcons.pencil,
                label: sameAsCollege ? 'Add personal email' : 'Change sign-in email',
                onTap: () => setState(() => _changingPersonal = true),
              ),
          ],
        ),
        const SettingsSectionLabel('College email', topPadding: 10),
        SettingsCardGroup(
          children: [
            if (hasActiveAffiliation) ...[
              SettingsListRow(
                icon: MeetifyyIcons.graduationCap,
                label: (collegeEmail != null && collegeEmail.isNotEmpty)
                    ? collegeEmail
                    : 'Verified',
                description: '$collegeName · Verified',
                showChevron: false,
              ),
              const SettingsRowDivider(),
              if (collegeUntil != null)
                SettingsListRow(
                  icon: MeetifyyIcons.clock,
                  label: 'Change college email',
                  description: 'Available again on ${formatEligibleDate(collegeUntil)}',
                  showChevron: false,
                  disabled: true,
                )
              else if (ownedCommunities.isNotEmpty)
                // The server refuses switching campus for an owner as well;
                // the communities are listed under Remove below.
                const SettingsListRow(
                  icon: MeetifyyIcons.refreshCw,
                  label: 'Change college email',
                  description: 'Transfer ownership of your communities first',
                  showChevron: false,
                  disabled: true,
                )
              else
                SettingsListRow(
                  icon: MeetifyyIcons.refreshCw,
                  label: 'Change college email',
                  onTap: () => widget.onNavigate('${Routes.campus}?verify=change'),
                ),
              const SettingsRowDivider(),
              if (ownedCommunities.isNotEmpty)
                _OwnedCommunityBlocker(
                  owned: ownedCommunities,
                  onNavigate: widget.onNavigate,
                )
              else
                SettingsListRow(
                  icon: MeetifyyIcons.trash2,
                  label: _removingCollege ? 'Removing…' : 'Remove college email',
                  description: 'Closes Campus until you verify again',
                  danger: true,
                  showChevron: false,
                  disabled: _removingCollege,
                  onTap: () => unawaited(_removeCollegeEmail(joinedCount)),
                ),
            ] else if (collegeUntil != null) ...[
              SettingsListRow(
                icon: MeetifyyIcons.clock,
                label: 'Verify your college email',
                description: 'Available again on ${formatEligibleDate(collegeUntil)}',
                showChevron: false,
                disabled: true,
              ),
            ] else ...[
              SettingsListRow(
                icon: MeetifyyIcons.shieldCheck,
                label: 'Verify your college email',
                description: 'Unlocks Campus',
                onTap: () => widget.onNavigate(Routes.campus),
              ),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(settingsGutter + 4, 4, settingsGutter + 4, 8),
          child: Text(
            'Each email can be changed once every 30 days.',
            style: MeetifyyFonts.interStyle(
              size: 12.4,
              height: 1.5,
              color: colors.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}

/// "Remove college email" is blocked while the user owns campus
/// communities: the disabled row says why, then each community follows as a
/// row (avatar, name, "You're the owner") that opens it to transfer ownership.
class _OwnedCommunityBlocker extends ConsumerStatefulWidget {
  const _OwnedCommunityBlocker({required this.owned, required this.onNavigate});

  final List<CampusOwnedCommunity> owned;
  final ValueChanged<String> onNavigate;

  @override
  ConsumerState<_OwnedCommunityBlocker> createState() => _OwnedCommunityBlockerState();
}

class _OwnedCommunityBlockerState extends ConsumerState<_OwnedCommunityBlocker> {
  @override
  void initState() {
    super.initState();
    // The owned list carries only id and name; the avatars come from the
    // user's own communities.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(myCommunitiesProvider.notifier).prime());
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mine = {for (final c in ref.watch(myCommunitiesProvider).communities) c.id: c};
    final n = widget.owned.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsListRow(
          icon: MeetifyyIcons.trash2,
          label: 'Remove college email',
          description: n == 1
              ? 'Transfer ownership of this community first'
              : 'Transfer ownership of these $n communities first',
          showChevron: false,
          disabled: true,
        ),
        for (final comm in widget.owned)
          Pressable(
            onTap: () => widget.onNavigate(Routes.community(comm.id)),
            semanticLabel: '${comm.name}. You are the owner',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(settingsGutter, 8, settingsGutter, 10),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 40,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: mine[comm.id] != null
                          ? CommunityAvatar(community: mine[comm.id]!, size: 40)
                          : ColoredBox(
                              color: colors.bgSoft,
                              child: Center(
                                child: Text(
                                  comm.name.trim().isEmpty ? '?' : comm.name.trim().characters.first.toUpperCase(),
                                  style: MeetifyyFonts.interStyle(size: 16, weight: FontWeight.w700, color: colors.textMain),
                                ),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          comm.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(size: 14.7, weight: TypeScale.medium, color: colors.textMain),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "You're the owner",
                          style: MeetifyyFonts.interStyle(size: 12.4, color: colors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  MeetifyyIcon(MeetifyyIcons.chevronRight, size: 17, color: colors.textMuted),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
