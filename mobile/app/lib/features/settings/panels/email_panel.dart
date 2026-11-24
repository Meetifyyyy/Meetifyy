import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/account/account_errors.dart';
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
              description: 'You sign in with this address',
              showChevron: false,
            ),
            if (sameAsCollege && !_changingPersonal)
              Container(
                margin: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.isDark ? const Color(0xFF303033) : colors.bgSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'This is your college email. Add a personal email so you keep your account after you graduate.',
                  style: MeetifyyFonts.interStyle(
                    size: 12.8,
                    height: 1.45,
                    color: colors.textMain,
                  ),
                ),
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
                description:
                    'For account security, you can change this again on ${formatEligibleDate(personalUntil)}',
                showChevron: false,
                disabled: true,
              )
            else
              SettingsListRow(
                icon: sameAsCollege ? MeetifyyIcons.plus : MeetifyyIcons.pencil,
                label: sameAsCollege ? 'Add personal email' : 'Change sign-in email',
                description: "We'll send a code to the new address",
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
                description: collegeName,
                showChevron: false,
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(16, 185, 129, 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MeetifyyIcon(
                        MeetifyyIcons.checkCircle2,
                        size: 13,
                        color: Color(0xFF10B981),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Verified',
                        style: MeetifyyFonts.interStyle(
                          size: 11.8,
                          weight: FontWeight.w700,
                          color: const Color(0xFF10B981),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SettingsRowDivider(),
              if (collegeUntil != null)
                SettingsListRow(
                  icon: MeetifyyIcons.clock,
                  label: 'Change college email',
                  description:
                      'For account security, you can change this again on ${formatEligibleDate(collegeUntil)}',
                  showChevron: false,
                  disabled: true,
                )
              else
                SettingsListRow(
                  icon: MeetifyyIcons.refreshCw,
                  label: 'Change college email',
                  description: 'Verify a different address on the Campus page',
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
                description:
                    'For account security, you can add one again on ${formatEligibleDate(collegeUntil)}',
                showChevron: false,
                disabled: true,
              ),
            ] else ...[
              SettingsListRow(
                icon: MeetifyyIcons.shieldCheck,
                label: 'Verify your college email',
                description: 'Opens your college directory, events and communities',
                onTap: () => widget.onNavigate(Routes.campus),
              ),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(settingsGutter + 4, 4, settingsGutter + 4, 8),
          child: Text(
            "Your college email opens Campus. It isn't used to sign in unless it's also your sign-in email. For account security, each email can be changed once every 30 days.",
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

class _OwnedCommunityBlocker extends StatefulWidget {
  const _OwnedCommunityBlocker({
    required this.owned,
    required this.onNavigate,
  });

  final List<CampusOwnedCommunity> owned;
  final ValueChanged<String> onNavigate;

  @override
  State<_OwnedCommunityBlocker> createState() => _OwnedCommunityBlockerState();
}

class _OwnedCommunityBlockerState extends State<_OwnedCommunityBlocker> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void initState() {
    super.initState();
    _rebuildRecognizers();
  }

  @override
  void didUpdateWidget(covariant _OwnedCommunityBlocker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owned != widget.owned || oldWidget.onNavigate != widget.onNavigate) {
      _rebuildRecognizers();
    }
  }

  void _rebuildRecognizers() {
    for (final rec in _recognizers) {
      rec.dispose();
    }
    _recognizers.clear();
    for (final comm in widget.owned) {
      _recognizers.add(
        TapGestureRecognizer()
          ..onTap = () => widget.onNavigate(Routes.community(comm.id)),
      );
    }
  }

  @override
  void dispose() {
    for (final rec in _recognizers) {
      rec.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spans = <InlineSpan>[const TextSpan(text: 'You own ')];
    for (var i = 0; i < widget.owned.length; i++) {
      if (i > 0) {
        spans.add(TextSpan(text: i == widget.owned.length - 1 ? ' and ' : ', '));
      }
      final comm = widget.owned[i];
      spans.add(
        TextSpan(
          text: comm.name,
          recognizer: _recognizers[i],
          style: MeetifyyFonts.interStyle(
            size: 12.2,
            weight: TypeScale.medium,
            color: colors.textMain,
          ).copyWith(decoration: TextDecoration.underline),
        ),
      );
    }
    spans.add(
      const TextSpan(
        text: '. Transfer ownership before removing your college email.',
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: MeetifyyIcon(MeetifyyIcons.trash2, size: 18, color: colors.textLight),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Remove college email',
                  style: MeetifyyFonts.interStyle(
                    size: 14.7,
                    weight: TypeScale.medium,
                    color: colors.textLight,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    style: MeetifyyFonts.interStyle(
                      size: 12.2,
                      height: 1.4,
                      color: colors.textMuted,
                    ),
                    children: spans,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
