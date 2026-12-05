import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/platform/url_launcher_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';
import '../../../core/updates/patch_updater.dart';
import '../../../core/version/version_gate.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../sheets/support_request_sheet.dart';
import '../widgets/settings_primitives.dart';
import '../../../core/network/retry_hint.dart';

/// Help & Support panel (`SettingsHelpPanel.jsx` + `HelpView.jsx`,
/// `HelpActions.jsx`, `ServiceStatus.jsx`, `MyRequests.jsx`, `SafetyCentre.jsx`,
/// `HelpFooter.jsx`).
class HelpPanel extends ConsumerStatefulWidget {
  const HelpPanel({
    super.key,
    required this.subView,
    required this.onNavigate,
  });

  /// `null` for home, `'requests'` for Your requests, `'safety'` for Safety centre.
  final String? subView;

  /// Navigates to an in-app route (e.g. `/settings/help?view=requests`,
  /// `/settings/verification`, `/help-and-support?q=...`, `/privacy-policy`).
  final ValueChanged<String> onNavigate;

  @override
  ConsumerState<HelpPanel> createState() => _HelpPanelState();
}

class _HelpPanelState extends ConsumerState<HelpPanel> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String? _openFaqSlug;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSupportModal(SupportRequestKind kind) {
    final pageContext = widget.subView != null
        ? '/settings/help?view=${widget.subView}'
        : '/settings/help';
    unawaited(
      showSupportRequestSheet(
        context: context,
        kind: kind,
        pageContext: pageContext,
        onViewRequests: () => widget.onNavigate('/settings/help?view=requests'),
      ),
    );
  }

  void _submitSearch() {
    final q = _search.text.trim();
    final target = q.isNotEmpty
        ? '/help-and-support?q=${Uri.encodeQueryComponent(q)}'
        : '/help-and-support';
    widget.onNavigate(target);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.subView == 'safety') {
      return _SafetyCentreView(
        onOpenProblem: () => _openSupportModal(SupportRequestKind.problem),
        onOpenGuidelines: () => widget.onNavigate('/community-guidelines'),
      );
    }
    if (widget.subView == 'requests') {
      return _MyRequestsView(
        onOpenProblem: () => _openSupportModal(SupportRequestKind.problem),
        onSignIn: () => widget.onNavigate('/login'),
        onNavigate: widget.onNavigate,
      );
    }

    final colors = context.colors;
    final helpAsync = ref.watch(helpCentreProvider);
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;
    final appVersion = ref.watch(appVersionProvider);
    final patch = ref.watch(currentPatchProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Search all help articles (hands off to website with ?q=...)
        Container(
          margin: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 12),
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: colors.isDark ? colors.bgAlt : colors.bgWhite,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.borderLight),
          ),
          child: Row(
            children: [
              MeetifyyIcon(MeetifyyIcons.search, size: 17, color: colors.textMuted),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => openKeyboard(_searchFocus),
                  child: ListenableBuilder(
                    listenable: _search,
                    builder: (context, _) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (_search.text.isEmpty)
                          IgnorePointer(
                            child: Text(
                              'Search all help articles',
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                color: colors.textLight,
                              ),
                            ),
                          ),
                        EditableText(
                          controller: _search,
                          focusNode: _searchFocus,
                          textInputAction: TextInputAction.search,
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            color: colors.textMain,
                          ),
                          cursorColor: colors.primaryInk,
                          backgroundCursorColor: colors.textLight,
                          selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                          selectionControls: materialTextSelectionHandleControls,
                          contextMenuBuilder: (ctx, state) =>
                              AdaptiveTextSelectionToolbar.editableText(
                            editableTextState: state,
                          ),
                          onSubmitted: (_) => _submitSearch(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        // Service Status banner (silent when online & healthy)
        const _ServiceStatusBanner(),
        // Action tiles (2x2 grid on phones)
        Padding(
          padding: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 14),
          child: _HelpActionsGrid(
            signedIn: signedIn,
            onReportProblem: () => _openSupportModal(SupportRequestKind.problem),
            onShareIdea: () => _openSupportModal(SupportRequestKind.idea),
            onOpenRequests: () => widget.onNavigate('/settings/help?view=requests'),
            onOpenSafety: () => widget.onNavigate('/settings/help?view=safety'),
          ),
        ),
        // Curated FAQ Accordion groups
        helpAsync.when(
          loading: () => const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSectionLabel('Common questions', topPadding: 6),
              SettingsCardGroup(
                padding: EdgeInsets.all(16),
                children: [
                  SettingsSkeletonBox(width: 240, height: 16, radius: 6),
                  SizedBox(height: 16),
                  SettingsSkeletonBox(width: 200, height: 16, radius: 6),
                  SizedBox(height: 16),
                  SettingsSkeletonBox(width: 225, height: 16, radius: 6),
                  SizedBox(height: 16),
                  SettingsSkeletonBox(width: 185, height: 16, radius: 6),
                ],
              ),
            ],
          ),
          error: (_, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SettingsSectionLabel('Common questions', topPadding: 6),
              SettingsCardGroup(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      MeetifyyIcon(
                        MeetifyyIcons.alertCircle,
                        size: 18,
                        color: colors.danger,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Unable to load help topics',
                              style: MeetifyyFonts.interStyle(
                                size: 14,
                                weight: TypeScale.semibold,
                                color: colors.danger,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Please check your connection and try again.',
                              style: MeetifyyFonts.interStyle(
                                size: 12.6,
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Pressable(
                        onTap: () => ref.invalidate(helpCentreProvider),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: colors.bgSoft,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: colors.borderLight),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MeetifyyIcon(
                                MeetifyyIcons.refreshCw,
                                size: 12,
                                color: colors.textMain,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Retry',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.5,
                                  weight: TypeScale.semibold,
                                  color: colors.textMain,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          data: (data) {
            final bySlug = data.articlesBySlug;
            final groups = <Widget>[];
            for (final group in curatedFaqGroups) {
              final matched = <(CuratedFaqEntry, HelpArticle)>[];
              for (final entry in group.entries) {
                final article = bySlug[entry.slug];
                if (article != null) matched.add((entry, article));
              }
              if (matched.isEmpty) continue;
              groups.add(SettingsSectionLabel(group.title, topPadding: 8));
              groups.add(
                SettingsCardGroup(
                  children: [
                    for (var i = 0; i < matched.length; i++) ...[
                      if (i > 0) const SettingsRowDivider(inset: false),
                      _FaqAccordionItem(
                        article: matched[i].$2,
                        actionLabel: matched[i].$1.actionLabel,
                        actionRoute: matched[i].$1.actionRoute,
                        expanded: _openFaqSlug == matched[i].$2.slug,
                        onToggle: () => setState(() {
                          _openFaqSlug =
                              _openFaqSlug == matched[i].$2.slug ? null : matched[i].$2.slug;
                        }),
                        onActionTap: (route) => widget.onNavigate(route),
                      ),
                    ],
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: groups,
            );
          },
        ),
        // "Browse all help" card (mobile: "Opens in your browser" + ExternalLink)
        SettingsCardGroup(
          margin: const EdgeInsets.fromLTRB(settingsGutter, 8, settingsGutter, 12),
          children: [
            SettingsListRow(
              icon: MeetifyyIcons.helpCircle,
              label: 'Browse all help',
              description: 'Opens in your browser',
              showChevron: false,
              trailing: MeetifyyIcon(
                MeetifyyIcons.externalLink,
                size: 17,
                color: colors.textMuted,
              ),
              onTap: () => widget.onNavigate('/help-and-support'),
            ),
          ],
        ),
        // Footer (email pill, policy links, app version)
        _HelpFooter(
          appVersionLabel: formatAppVersionLabel(appVersion, patch: patch),
          onOpenPolicy: widget.onNavigate,
          onEmailSupport: () => unawaited(
            ref.read(externalUrlLauncherProvider)(
              Uri(scheme: 'mailto', path: 'support@meetifyy.app'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ),
      ],
    );
  }
}

class _ServiceStatusBanner extends ConsumerWidget {
  const _ServiceStatusBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(onlineProvider);
    final colors = context.colors;

    String? message;
    if (!online) {
      message = 'You are offline. Help articles may not load until you reconnect.';
    } else {
      final health = ref.watch(serviceHealthProvider);
      if (health.hasError) {
        message =
            'Meetifyy is having trouble right now and some things may not work. We are on it, no need to report it.';
      }
    }

    if (message == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.isDark
            ? const Color.fromRGBO(217, 119, 6, 0.12)
            : const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colors.isDark
              ? const Color.fromRGBO(217, 119, 6, 0.3)
              : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: MeetifyyIcon(
              MeetifyyIcons.alertTriangle,
              size: 16,
              color: colors.isDark
                  ? const Color(0xFFFCD34D)
                  : const Color(0xFF92400E),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: MeetifyyFonts.interStyle(
                size: 13.2,
                height: 1.45,
                color: colors.isDark
                    ? const Color(0xFFFCD34D)
                    : const Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpActionsGrid extends StatelessWidget {
  const _HelpActionsGrid({
    required this.signedIn,
    required this.onReportProblem,
    required this.onShareIdea,
    required this.onOpenRequests,
    required this.onOpenSafety,
  });

  final bool signedIn;
  final VoidCallback onReportProblem;
  final VoidCallback onShareIdea;
  final VoidCallback onOpenRequests;
  final VoidCallback onOpenSafety;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final orange = colors.isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C);
    final blue = colors.primaryInk;
    final red = colors.isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
    final amber = colors.isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

    final problemTile = _HelpActionTile(
      icon: MeetifyyIcons.bug,
      tone: orange,
      title: 'Report a problem',
      hint: 'Something is not working',
      onTap: onReportProblem,
    );
    final requestsTile = _HelpActionTile(
      icon: MeetifyyIcons.inbox,
      tone: blue,
      title: 'Your requests',
      hint: 'Follow what you sent us',
      onTap: onOpenRequests,
    );
    final safetyTile = _HelpActionTile(
      icon: MeetifyyIcons.shieldAlert,
      tone: red,
      title: 'Safety centre',
      hint: 'Report, block, helplines',
      onTap: onOpenSafety,
    );
    final ideaTile = _HelpActionTile(
      icon: MeetifyyIcons.lightbulb,
      tone: amber,
      title: 'Share an idea',
      hint: 'Tell us what to build',
      onTap: onShareIdea,
    );

    if (signedIn) {
      return Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: problemTile),
                const SizedBox(width: 10),
                Expanded(child: requestsTile),
              ],
            ),
          ),
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: safetyTile),
                const SizedBox(width: 10),
                Expanded(child: ideaTile),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: problemTile),
              const SizedBox(width: 10),
              Expanded(child: safetyTile),
            ],
          ),
        ),
        const SizedBox(height: 10),
        ideaTile,
      ],
    );
  }
}

class _HelpActionTile extends StatelessWidget {
  const _HelpActionTile({
    required this.icon,
    required this.tone,
    required this.title,
    required this.hint,
    required this.onTap,
  });

  final IconPathData icon;
  final Color tone;
  final String title;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 118),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.isDark ? colors.bgAlt : colors.bgWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.borderLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(icon, size: 20, color: tone),
            ),
            const SizedBox(height: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: MeetifyyFonts.interStyle(
                    size: 14.2,
                    weight: TypeScale.semibold,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hint,
                  style: MeetifyyFonts.interStyle(
                    size: 12.2,
                    height: 1.35,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FaqAccordionItem extends ConsumerWidget {
  const _FaqAccordionItem({
    required this.article,
    required this.expanded,
    required this.onToggle,
    required this.onActionTap,
    this.actionLabel,
    this.actionRoute,
  });

  final HelpArticle article;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<String> onActionTap;
  final String? actionLabel;
  final String? actionRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final answerHtml = article.body.trim().isNotEmpty
        ? article.body.trim()
        : article.summary.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    article.question,
                    style: MeetifyyFonts.interStyle(
                      size: 14.2,
                      weight: TypeScale.medium,
                      height: 1.4,
                      color: colors.textMain,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                AnimatedRotation(
                  turns: expanded ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: MeetifyyIcon(
                    MeetifyyIcons.chevronDown,
                    size: 16,
                    color: expanded ? colors.primaryInk : colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (answerHtml.isNotEmpty)
                  SimpleHtmlText(
                    html: answerHtml,
                    linkColor: colors.primaryInk,
                    style: MeetifyyFonts.interStyle(
                      size: 13.4,
                      height: 1.55,
                      color: colors.textMuted,
                    ),
                    onTapLink: (href) => _handleSupportHtmlLink(
                      ref: ref,
                      href: href,
                      onNavigate: onActionTap,
                    ),
                  ),
                if (actionLabel != null && actionRoute != null) ...[
                  const SizedBox(height: 10),
                  Pressable(
                    onTap: () => onActionTap(actionRoute!),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            actionLabel!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.4,
                              weight: TypeScale.semibold,
                              color: colors.primaryInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        MeetifyyIcon(
                          MeetifyyIcons.chevronRight,
                          size: 14,
                          color: colors.primaryInk,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _HelpFooter extends StatelessWidget {
  const _HelpFooter({
    required this.appVersionLabel,
    required this.onOpenPolicy,
    required this.onEmailSupport,
  });

  final String appVersionLabel;
  final ValueChanged<String> onOpenPolicy;
  final VoidCallback onEmailSupport;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(settingsGutter, 8, settingsGutter, 0),
      padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.borderLight)),
      ),
      child: Column(
        children: [
          Pressable(
            onTap: onEmailSupport,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.borderLight),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MeetifyyIcon(MeetifyyIcons.mail, size: 15, color: colors.textMuted),
                  const SizedBox(width: 7),
                  Text(
                    'support@meetifyy.app',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: TypeScale.medium,
                      color: colors.textMain,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _FooterLink(
                label: 'Community guidelines',
                onTap: () => onOpenPolicy('/community-guidelines'),
              ),
              Text('·', style: MeetifyyFonts.interStyle(size: 12.5, color: colors.textLight)),
              _FooterLink(
                label: 'Privacy',
                onTap: () => onOpenPolicy('/privacy-policy'),
              ),
              Text('·', style: MeetifyyFonts.interStyle(size: 12.5, color: colors.textLight)),
              _FooterLink(
                label: 'Terms',
                onTap: () => onOpenPolicy('/terms-and-conditions'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            appVersionLabel,
            style: MeetifyyFonts.interStyle(size: 12, color: colors.textLight),
          ),
        ],
      ),
    );
  }
}

class _FooterLink extends StatelessWidget {
  const _FooterLink({required this.label, required this.onTap});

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
          size: 12.5,
          weight: TypeScale.medium,
          color: colors.textMuted,
        ),
      ),
    );
  }
}

/// Safety Centre sub-view (`SafetyCentre.jsx`).
class _SafetyCentreView extends ConsumerWidget {
  const _SafetyCentreView({
    required this.onOpenProblem,
    required this.onOpenGuidelines,
  });

  final VoidCallback onOpenProblem;
  final VoidCallback onOpenGuidelines;

  void _dial(WidgetRef ref, String number) {
    unawaited(
      ref.read(externalUrlLauncherProvider)(
        Uri(scheme: 'tel', path: number),
        mode: LaunchMode.externalApplication,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final emergencyBg = colors.isDark
        ? const Color.fromRGBO(220, 38, 38, 0.12)
        : const Color(0xFFFEF2F2);
    final emergencyBorder = colors.isDark
        ? const Color.fromRGBO(220, 38, 38, 0.32)
        : const Color(0xFFFECACA);
    final emergencyText =
        colors.isDark ? const Color(0xFFFECACA) : const Color(0xFF7F1D1D);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 14),
          child: Pressable(
            onTap: () => _dial(ref, '112'),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: emergencyBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: emergencyBorder),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDC2626),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: const MeetifyyIcon(
                      MeetifyyIcons.shieldAlert,
                      size: 20,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'In immediate danger?',
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            weight: FontWeight.w700,
                            color: emergencyText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Call 112 for police, fire or ambulance.',
                          style: MeetifyyFonts.interStyle(
                            size: 12.6,
                            height: 1.35,
                            color: emergencyText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDC2626),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Call 112',
                      style: MeetifyyFonts.interStyle(
                        size: 12.6,
                        weight: FontWeight.w700,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SettingsSectionLabel('Talk to someone', topPadding: 4),
        Padding(
          padding: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 10),
          child: Text(
            'Free and confidential. You do not need to give your name.',
            style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted),
          ),
        ),
        SettingsCardGroup(
          children: [
            for (var i = 0; i < safetyHelplines.length; i++) ...[
              if (i > 0) const SettingsRowDivider(),
              Pressable(
                onTap: () => _dial(ref, safetyHelplines[i].number),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: settingsGutter,
                    vertical: 12,
                  ),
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
                        child: MeetifyyIcon(
                          MeetifyyIcons.phone,
                          size: 18,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              safetyHelplines[i].name,
                              style: MeetifyyFonts.interStyle(
                                size: 14.2,
                                weight: TypeScale.semibold,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              safetyHelplines[i].detail,
                              style: MeetifyyFonts.interStyle(
                                size: 12.5,
                                height: 1.4,
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        constraints: const BoxConstraints(minWidth: 76),
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          color: colors.primarySoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          safetyHelplines[i].number,
                          style: MeetifyyFonts.interStyle(
                            size: 12.4,
                            weight: TypeScale.semibold,
                            color: colors.primaryInk,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SettingsSectionLabel('Staying safe on Meetifyy', topPadding: 6),
        const SettingsCardGroup(
          children: [
            _SafetyTipRow(
              icon: MeetifyyIcons.flag,
              title: 'Report a person, post or message',
              body:
                  'Open the ⋯ menu on it and choose Report. Reports are confidential: the person is never told who reported them.',
            ),
            SettingsRowDivider(),
            _SafetyTipRow(
              icon: MeetifyyIcons.ban,
              title: 'Block someone',
              body:
                  'They can no longer message you, see your posts or find your profile. You can unblock from Settings at any time.',
            ),
            SettingsRowDivider(),
            _SafetyTipRow(
              icon: MeetifyyIcons.lock,
              title: 'Meetifyy will never ask for your password',
              body:
                  'Not by message, email or call. Anyone who does is not us: block and report them.',
            ),
          ],
        ),
        SettingsCardGroup(
          children: [
            SettingsListRow(
              label: 'Tell our safety team',
              description:
                  'For anything you cannot report from a menu. Choose Safety & Reporting as the area.',
              showChevron: true,
              onTap: onOpenProblem,
            ),
            const SettingsRowDivider(),
            SettingsListRow(
              label: 'Community guidelines',
              showChevron: true,
              onTap: onOpenGuidelines,
            ),
          ],
        ),
      ],
    );
  }
}

class _SafetyTipRow extends StatelessWidget {
  const _SafetyTipRow({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconPathData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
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
            child: MeetifyyIcon(icon, size: 18, color: colors.textMain),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: MeetifyyFonts.interStyle(
                    size: 14.2,
                    weight: TypeScale.semibold,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: MeetifyyFonts.interStyle(
                    size: 12.6,
                    height: 1.45,
                    color: colors.textMuted,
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

/// My Requests sub-view + Request Detail sheet (`MyRequests.jsx`).
class _MyRequestsView extends ConsumerWidget {
  const _MyRequestsView({
    required this.onOpenProblem,
    required this.onSignIn,
    required this.onNavigate,
  });

  final VoidCallback onOpenProblem;
  final VoidCallback onSignIn;
  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;

    if (!signedIn) {
      return SettingsCardGroup(
        padding: const EdgeInsets.all(24),
        children: [
          Center(child: MeetifyyIcon(MeetifyyIcons.inbox, size: 28, color: colors.textMuted)),
          const SizedBox(height: 10),
          Text(
            'Sign in to see your requests',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 15.5,
              weight: TypeScale.semibold,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Requests sent while signed out are answered by email. Your Request ID is in the confirmation we sent you.',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: 13.4, height: 1.5, color: colors.textMuted),
          ),
          const SizedBox(height: 16),
          Center(
            child: ActionButton(
              label: 'Sign in',
              tone: ActionButtonTone.primary,
              onPressed: onSignIn,
            ),
          ),
        ],
      );
    }

    final reqsAsync = ref.watch(mySupportRequestsProvider);

    return reqsAsync.when(
      loading: () => const SettingsCardGroup(
        padding: EdgeInsets.all(14),
        children: [
          SettingsSkeletonBox(height: 62, radius: 12),
          SizedBox(height: 10),
          SettingsSkeletonBox(height: 62, radius: 12),
          SizedBox(height: 10),
          SettingsSkeletonBox(height: 62, radius: 12),
        ],
      ),
      error: (error, _) => SettingsCardGroup(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 26, color: colors.textMuted),
          ),
          const SizedBox(height: 10),
          Text(
            'We could not load your requests',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 15.5,
              weight: TypeScale.semibold,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            retryHint(error),
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: 13.2, color: colors.textMuted),
          ),
          const SizedBox(height: 14),
          Center(
            child: ActionButton(
              label: 'Try again',
              tone: ActionButtonTone.secondary,
              onPressed: () => ref.invalidate(mySupportRequestsProvider),
            ),
          ),
        ],
      ),
      data: (requests) {
        if (requests.isEmpty) {
          return SettingsCardGroup(
            padding: const EdgeInsets.all(24),
            children: [
              Center(child: MeetifyyIcon(MeetifyyIcons.inbox, size: 28, color: colors.textMuted)),
              const SizedBox(height: 10),
              Text(
                'No requests yet',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 15.5,
                  weight: TypeScale.semibold,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Problems you report and ideas you share from this account show up here.',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.4,
                  height: 1.5,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 16),
              Center(
                child: ActionButton(
                  label: 'Report a problem',
                  tone: ActionButtonTone.primary,
                  onPressed: onOpenProblem,
                ),
              ),
            ],
          );
        }

        final isRefreshing = reqsAsync.isRefreshing;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(settingsGutter, 2, settingsGutter, 10),
              child: Row(
                children: [
                  Text(
                    '${requests.length} ${requests.length == 1 ? 'request' : 'requests'}',
                    style: MeetifyyFonts.interStyle(
                      size: 13.2,
                      weight: TypeScale.semibold,
                      color: colors.textMuted,
                    ),
                  ),
                  const Spacer(),
                  Pressable(
                    onTap: () => ref.invalidate(mySupportRequestsProvider),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: colors.borderLight),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MeetifyyIcon(
                            MeetifyyIcons.refreshCw,
                            size: 13,
                            color: colors.textMain,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isRefreshing ? 'Refreshing' : 'Refresh',
                            style: MeetifyyFonts.interStyle(
                              size: 12.5,
                              weight: TypeScale.semibold,
                              color: colors.textMain,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SettingsCardGroup(
              children: [
                for (var i = 0; i < requests.length; i++) ...[
                  if (i > 0) const SettingsRowDivider(inset: false),
                  _SupportRequestRow(
                    request: requests[i],
                    onTap: () => unawaited(
                      showDragSheet<void>(
                        context: context,
                        semanticLabel: 'Request ${requests[i].ticketNumber}',
                        scrollable: false,
                        style: const DragSheetStyle(
                          padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
                          bottomPadding: 18,
                        ),
                        builder: (_) => _RequestDetailSheetBody(
                          ticketNumber: requests[i].ticketNumber,
                          onNavigate: onNavigate,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 4),
              child: Text(
                'Replies also come to your email. “Waiting for you” means the team has asked you something.',
                style: MeetifyyFonts.interStyle(
                  size: 12.5,
                  height: 1.45,
                  color: colors.textMuted,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SupportRequestRow extends StatelessWidget {
  const _SupportRequestRow({required this.request, required this.onTap});

  final SupportRequestSummary request;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final date = formatShortDayMonthYear(request.createdAt);

    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (request.type == 'IDEA') ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(217, 119, 6, 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Idea',
                            style: MeetifyyFonts.interStyle(
                              size: 11,
                              weight: TypeScale.semibold,
                              color: colors.isDark
                                  ? const Color(0xFFFBBF24)
                                  : const Color(0xFFD97706),
                            ),
                          ),
                        ),
                      ],
                      Expanded(
                        child: Text(
                          request.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            weight: TypeScale.semibold,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${request.ticketNumber} · ${request.categoryLabel}${date.isNotEmpty ? ' · $date' : ''}',
                    style: MeetifyyFonts.interStyle(
                      size: 12.4,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _RequestStatusPill(status: request.status),
                ],
              ),
            ),
            const SizedBox(width: 8),
            MeetifyyIcon(MeetifyyIcons.chevronRight, size: 16, color: colors.textLight),
          ],
        ),
      ),
    );
  }
}

class _RequestStatusPill extends StatelessWidget {
  const _RequestStatusPill({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final meta = supportRequestStatusMeta[status] ?? (label: status, tone: 'neutral');
    final (bg, fg) = switch (meta.tone) {
      'active' => (
          colors.primarySoft,
          colors.primaryInk,
        ),
      'attention' => (
          const Color.fromRGBO(217, 119, 6, 0.14),
          colors.isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
        ),
      'done' => (
          const Color.fromRGBO(22, 163, 74, 0.12),
          colors.isDark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A),
        ),
      'muted' => (colors.bgSoft, colors.textLight),
      _ => (colors.bgSoft, colors.textMuted),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        meta.label,
        style: MeetifyyFonts.interStyle(
          size: 11.6,
          weight: TypeScale.semibold,
          color: fg,
        ),
      ),
    );
  }
}

class _RequestDetailSheetBody extends ConsumerWidget {
  const _RequestDetailSheetBody({
    required this.ticketNumber,
    required this.onNavigate,
  });

  final String ticketNumber;
  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final detailAsync = ref.watch(supportRequestDetailProvider(ticketNumber));
    final detailData = detailAsync.asData?.value;
    final title = detailData?.subject ?? ticketNumber;
    final maxSheetHeight = (MediaQuery.sizeOf(context).height * 0.82).clamp(320.0, 720.0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Clean cross-free header
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: MeetifyyFonts.interStyle(
                    size: 18,
                    weight: FontWeight.w700,
                    height: 1.3,
                    color: colors.textMain,
                  ),
                ),
                if (detailData != null) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _RequestStatusPill(status: detailData.status),
                      Text(
                        '${detailData.type == 'IDEA' ? 'Idea' : 'Problem'} · ${detailData.categoryLabel}',
                        style: MeetifyyFonts.interStyle(size: 12.6, color: colors.textMuted),
                      ),
                      Text(
                        detailData.ticketNumber,
                        style: MeetifyyFonts.interStyle(
                          size: 12.6,
                          weight: TypeScale.medium,
                          color: colors.textMuted,
                        ),
                      ),
                      if (formatShortDayTime(detailData.createdAt).isNotEmpty)
                        Text(
                          'Sent ${formatShortDayTime(detailData.createdAt)}',
                          style: MeetifyyFonts.interStyle(size: 12.6, color: colors.textMuted),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Container(height: 1, color: colors.borderLight),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: detailAsync.when(
                loading: () => const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsSkeletonBox(height: 20, width: 160, radius: 8),
                    SizedBox(height: 12),
                    SettingsSkeletonBox(height: 96, radius: 14),
                    SizedBox(height: 16),
                    SettingsSkeletonBox(height: 72, radius: 14),
                  ],
                ),
                error: (_, _) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    children: [
                      MeetifyyIcon(MeetifyyIcons.alertCircle, size: 24, color: colors.danger),
                      const SizedBox(height: 10),
                      Text(
                        'This request could not be loaded.',
                        textAlign: TextAlign.center,
                        style: MeetifyyFonts.interStyle(size: 14, color: colors.textMuted),
                      ),
                      const SizedBox(height: 14),
                      ActionButton(
                        label: 'Try again',
                        tone: ActionButtonTone.secondary,
                        onPressed: () =>
                            ref.invalidate(supportRequestDetailProvider(ticketNumber)),
                      ),
                    ],
                  ),
                ),
                data: (detail) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'What you sent',
                      style: MeetifyyFonts.interStyle(
                        size: 13,
                        weight: TypeScale.semibold,
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.borderLight),
                      ),
                      child: Text(
                        detail.description,
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          height: 1.55,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Replies',
                      style: MeetifyyFonts.interStyle(
                        size: 13,
                        weight: TypeScale.semibold,
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (detail.messages.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          'No replies yet. The team replies by email, and replies also appear here.',
                          style: MeetifyyFonts.interStyle(
                            size: 13.4,
                            height: 1.5,
                            color: colors.textMuted,
                          ),
                        ),
                      )
                    else
                      for (final m in detail.messages)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: colors.bgSoft,
                            borderRadius: BorderRadius.circular(14),
                            border: m.from == 'ADMIN'
                                ? Border(left: BorderSide(color: colors.primaryInk, width: 3))
                                : Border.all(color: colors.borderLight),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${switch (m.from) {
                                  'USER' => 'You',
                                  'ADMIN' => 'Meetifyy support',
                                  'SYSTEM' => 'Update',
                                  _ => 'Meetifyy',
                                }}${m.createdAt != null ? ' · ${formatShortDayTime(m.createdAt)}' : ''}',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.2,
                                  weight: TypeScale.semibold,
                                  color: m.from == 'ADMIN' ? colors.primaryInk : colors.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              if (m.from == 'ADMIN')
                                SimpleHtmlText(
                                  html: m.body,
                                  linkColor: colors.primaryInk,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.8,
                                    height: 1.55,
                                    color: colors.textMain,
                                  ),
                                  onTapLink: (href) async {
                                    if (href.startsWith('/')) {
                                      DragSheet.of(context).close(null);
                                      onNavigate(href);
                                      return;
                                    }
                                    await _handleSupportHtmlLink(
                                      ref: ref,
                                      href: href,
                                      onNavigate: onNavigate,
                                    );
                                  },
                                )
                              else
                                Text(
                                  m.body,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.8,
                                    height: 1.55,
                                    color: colors.textMain,
                                  ),
                                ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _handleSupportHtmlLink({
  required WidgetRef ref,
  required String href,
  required ValueChanged<String> onNavigate,
}) async {
  final trimmed = href.trim();
  if (trimmed.isEmpty) return;
  if (trimmed.startsWith('/')) {
    onNavigate(trimmed);
    return;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return;
  await ref.read(externalUrlLauncherProvider)(
    uri,
    mode: LaunchMode.externalApplication,
  );
}

/// Keeps `openPage` extension linked cleanly when navigating out of Help.
Future<void> openHelpRoute(BuildContext context, String location) =>
    context.openPage<void>(location);
