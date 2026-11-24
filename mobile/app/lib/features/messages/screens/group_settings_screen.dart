import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/conversations_controller.dart';
import '../application/group_details_controller.dart';
import '../domain/group_settings.dart';
import '../sheets/mute_alerts_sheet.dart';
import 'group_change_owner_screen.dart';
import 'group_edit_screen.dart';

/// Group settings page (`GroupSettingsPage.jsx` + `GroupSettingsPage.module.css`):
/// Grouped section cards ("Notifications", "Group", "Ownership") with a
/// toggle switch for "Mute alerts", two-option sliding segmented controls for
/// "Who can join" and "Who can edit group info", "Reset invite links", and
/// "Transfer ownership".
class GroupSettingsScreen extends ConsumerStatefulWidget {
  const GroupSettingsScreen({
    super.key,
    required this.groupId,
    required this.conversation,
    required this.onBack,
    this.onOpenEdit,
    this.onOpenChangeOwner,
  });

  final String groupId;
  final ConversationSummary? conversation;
  final VoidCallback onBack;
  final VoidCallback? onOpenEdit;
  final VoidCallback? onOpenChangeOwner;

  @override
  ConsumerState<GroupSettingsScreen> createState() =>
      _GroupSettingsScreenState();
}

class _GroupSettingsScreenState extends ConsumerState<GroupSettingsScreen> {
  bool _showEdit = false;
  bool _showTransferOwner = false;
  String? _busyKey;
  String _statusText = '';
  Timer? _statusTimer;

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  Future<void> _saveSetting(
    String key,
    Future<bool> Function() action,
  ) async {
    if (_busyKey != null) return;
    _statusTimer?.cancel();
    setState(() {
      _busyKey = key;
      _statusText = 'Saving…';
    });
    var ok = false;
    try {
      ok = await action();
    } finally {
      if (mounted) {
        setState(() {
          _busyKey = null;
          _statusText = ok ? 'Saved' : 'Not saved';
        });
        _statusTimer = Timer(const Duration(milliseconds: 1800), () {
          if (mounted) setState(() => _statusText = '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final state = ref.watch(groupDetailsControllerProvider(widget.groupId));
    final controller =
        ref.read(groupDetailsControllerProvider(widget.groupId).notifier);
    final details = state.details;
    final conv = widget.conversation ??
        ref.read(conversationsProvider.notifier).findById(widget.groupId);

    if (_showEdit && details != null) {
      return GroupEditScreen(
        groupId: widget.groupId,
        details: details,
        onBack: () => setState(() => _showEdit = false),
      );
    }

    if (_showTransferOwner && details != null) {
      return GroupChangeOwnerScreen(
        groupId: widget.groupId,
        details: details,
        onBack: () => setState(() => _showTransferOwner = false),
      );
    }

    final isMuted = conv?.muted ?? false;
    final whoCanJoin =
        GroupWhoCanJoin.normalize(details?.whoCanJoin ?? conv?.whoCanJoin);
    final editPerm = GroupEditPermission.normalize(
      details?.editGroupPermission ?? conv?.editGroupPermission,
    );
    final isAdmin = details?.isAdmin ?? false;
    final isOwner = details?.isOwner ?? false;
    final isMember = conv?.isMember ?? true;
    final isClosed = (details?.isClosed ?? false) ||
        (conv?.status.toLowerCase() == 'closed');
    final canEditInfo =
        !isClosed && isMember && (editPerm == GroupEditPermission.everyone || isAdmin);

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Column(
        children: [
          Container(
            color: colors.surfaceScreenCompact,
            padding: EdgeInsets.fromLTRB(
              10 + padding.left,
              padding.top + 8,
              10 + padding.right,
              10,
            ),
            child: Row(
              children: [
                Pressable(
                  onTap: widget.onBack,
                  semanticLabel: 'Back to details',
                  pressedScale: 0.94,
                  child: SizedBox.square(
                    dimension: 36,
                    child: GlassSurface(
                      shape: GlassShape.circle,
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 20,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Group settings',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 18,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                ),
                const SizedBox.square(dimension: 42),
              ],
            ),
          ),
          Expanded(
            child: state.loading && details == null
                ? const Center(child: MeetifyySpinner(size: 28))
                : (isClosed || !isMember)
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 32,
                          ),
                          child: Text(
                            isClosed
                                ? 'This group has ended. Its settings can no longer be changed.'
                                : 'You’re no longer in this group.',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 15.2,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      )
                    : ListView(
                        padding: EdgeInsets.fromLTRB(
                          16 + padding.left,
                          16,
                          16 + padding.right,
                          32 + padding.bottom,
                        ),
                        children: [
                          // 1. Notifications section
                          const _SectionHeader(title: 'Notifications'),
                          const SizedBox(height: 8),
                          _SettingsGroupCard(
                            children: [
                              Pressable(
                                onTap: () {
                                  unawaited(() async {
                                    final convNotifier =
                                        ref.read(conversationsProvider.notifier);
                                    final ok = await showMuteAlertsSheet(
                                      context,
                                      currentlyMuted: isMuted,
                                      chatName: details?.name ??
                                          conv?.displayTitle ??
                                          'Group',
                                    );
                                    if (!ok || !mounted) return;
                                    await convNotifier.toggleMute(
                                      widget.groupId,
                                      muted: !isMuted,
                                    );
                                  }());
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Mute alerts',
                                              style: MeetifyyFonts.interStyle(
                                                size: 15.2,
                                                weight: FontWeight.w500,
                                                color: colors.textMain,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              'No notifications or unread count for this group.',
                                              style: MeetifyyFonts.interStyle(
                                                size: 12.8,
                                                height: 1.35,
                                                color: colors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      _SettingsSwitch(value: isMuted),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 20),

                          // 2. Group section
                          _SectionHeader(
                            title: 'Group',
                            statusText: _statusText,
                            isError: _statusText == 'Not saved',
                          ),
                          const SizedBox(height: 8),
                          _SettingsGroupCard(
                            children: [
                              if (canEditInfo)
                                _NavSettingRow(
                                  label: 'Group info',
                                  hint: 'Name, photo and description',
                                  onTap: () {
                                    if (widget.onOpenEdit != null) {
                                      widget.onOpenEdit!();
                                    } else {
                                      setState(() => _showEdit = true);
                                    }
                                  },
                                ),
                              _SegmentedChoiceRow(
                                label: 'Who can join',
                                editable: isAdmin,
                                busy: _busyKey == 'join',
                                selectedIndex:
                                    whoCanJoin == GroupWhoCanJoin.approval
                                        ? 1
                                        : 0,
                                options: const [
                                  (
                                    value: GroupWhoCanJoin.anyone,
                                    label: 'Anyone',
                                    hint:
                                        'People with the link or an invite join straight away.',
                                  ),
                                  (
                                    value: GroupWhoCanJoin.approval,
                                    label: 'Approval required',
                                    hint:
                                        'Admins review each request before anyone joins.',
                                  ),
                                ],
                                onChanged: (val) => unawaited(
                                  _saveSetting(
                                    'join',
                                    () => controller.updateSettings(
                                      whoCanJoin: val,
                                    ),
                                  ),
                                ),
                              ),
                              _SegmentedChoiceRow(
                                label: 'Who can edit group info',
                                editable: isAdmin,
                                busy: _busyKey == 'edit',
                                selectedIndex:
                                    editPerm == GroupEditPermission.everyone
                                        ? 1
                                        : 0,
                                options: const [
                                  (
                                    value: GroupEditPermission.admin,
                                    label: 'Admins',
                                    hint:
                                        'Only the owner and admins can change the name, photo and description.',
                                  ),
                                  (
                                    value: GroupEditPermission.everyone,
                                    label: 'Everyone',
                                    hint:
                                        'Any member can change the name, photo and description.',
                                  ),
                                ],
                                onChanged: (val) => unawaited(
                                  _saveSetting(
                                    'edit',
                                    () => controller.updateSettings(
                                      editGroupPermission: val,
                                    ),
                                  ),
                                ),
                              ),
                              if (isAdmin)
                                _ActionSettingRow(
                                  label: 'Reset invite links',
                                  hint:
                                      'Every link shared so far stops working.',
                                  busy: _busyKey == 'links',
                                  onTap: () {
                                    unawaited(() async {
                                      final ok = await showConfirmSheet(
                                        context: context,
                                        title: 'Reset invite links?',
                                        description:
                                            'Links already shared stop working, inside Meetifyy and out. Invites sent in chats are not affected. Anyone can be sent a new link.',
                                        confirmText: 'Reset links',
                                        destructive: true,
                                        icon: MeetifyyIcons.link2,
                                      );
                                      if (!ok || !mounted) return;
                                      await _saveSetting(
                                        'links',
                                        controller.resetInviteLinks,
                                      );
                                    }());
                                  },
                                ),
                            ],
                          ),
                          if (!isAdmin) ...[
                            const SizedBox(height: 8),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: Text(
                                'Only admins can change these.',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.8,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ],

                          // 3. Ownership section
                          if (isOwner) ...[
                            const SizedBox(height: 20),
                            const _SectionHeader(title: 'Ownership'),
                            const SizedBox(height: 8),
                            _SettingsGroupCard(
                              children: [
                                _NavSettingRow(
                                  label: 'Transfer ownership',
                                  hint:
                                      'Make another member the owner. You stay as an admin.',
                                  onTap: () {
                                    if (widget.onOpenChangeOwner != null) {
                                      widget.onOpenChangeOwner!();
                                    } else {
                                      setState(
                                        () => _showTransferOwner = true,
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.statusText = '',
    this.isError = false,
  });

  final String title;
  final String statusText;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: MeetifyyFonts.interStyle(
              size: 13.1,
              weight: FontWeight.w600,
              color: colors.textMuted,
            ),
          ),
          if (statusText.isNotEmpty)
            Text(
              statusText,
              style: MeetifyyFonts.interStyle(
                size: 12.5,
                color: isError ? colors.danger : colors.textMuted,
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  const _SettingsGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Container(
                height: 1,
                color: colors.borderLight,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _NavSettingRow extends StatelessWidget {
  const _NavSettingRow({
    required this.label,
    required this.hint,
    required this.onTap,
  });

  final String label;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedOpacity: 0.85,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: MeetifyyFonts.interStyle(
                      size: 15.2,
                      weight: FontWeight.w500,
                      color: colors.textMain,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    hint,
                    style: MeetifyyFonts.interStyle(
                      size: 12.8,
                      height: 1.35,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            MeetifyyIcon(
              MeetifyyIcons.chevronRight,
              size: 18,
              color: colors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionSettingRow extends StatelessWidget {
  const _ActionSettingRow({
    required this.label,
    required this.hint,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final String hint;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: busy ? null : onTap,
      pressedOpacity: 0.85,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 15.2,
                weight: FontWeight.w500,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              hint,
              style: MeetifyyFonts.interStyle(
                size: 12.8,
                height: 1.35,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedChoiceRow extends StatelessWidget {
  const _SegmentedChoiceRow({
    required this.label,
    required this.editable,
    required this.busy,
    required this.selectedIndex,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final bool editable;
  final bool busy;
  final int selectedIndex;
  final List<({String value, String label, String hint})> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final current = options[selectedIndex.clamp(0, options.length - 1)];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: MeetifyyFonts.interStyle(
                        size: 15.2,
                        weight: FontWeight.w500,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 3),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 34),
                      child: Text(
                        current.hint,
                        style: MeetifyyFonts.interStyle(
                          size: 12.8,
                          height: 1.35,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!editable) ...[
                const SizedBox(width: 12),
                Text(
                  current.label,
                  style: MeetifyyFonts.interStyle(
                    size: 14.4,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ],
          ),
          if (editable) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: colors.surfaceScreenCompact,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.borderLight),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < options.length; i++)
                    Expanded(
                      child: Pressable(
                        onTap: (!busy && i != selectedIndex)
                            ? () => onChanged(options[i].value)
                            : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: const Cubic(0.2, 0, 0, 1),
                          constraints: const BoxConstraints(minHeight: 34),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: i == selectedIndex
                                ? colors.primary
                                : const Color(0x00000000),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            options[i].label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.6,
                              weight: FontWeight.w500,
                              color: i == selectedIndex
                                  ? const Color(0xFFFFFFFF)
                                  : colors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingsSwitch extends StatelessWidget {
  const _SettingsSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      width: 46,
      height: 28,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: value ? colors.primary : colors.borderLight,
        borderRadius: BorderRadius.circular(999),
      ),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        width: 22,
        height: 22,
        decoration: const BoxDecoration(
          color: Color(0xFFFFFFFF),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 2,
              offset: Offset(0, 1),
            ),
          ],
        ),
      ),
    );
  }
}
