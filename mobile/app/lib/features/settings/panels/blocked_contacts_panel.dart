import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/user_avatar.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

/// Blocked Contacts panel (`BlockedContacts.jsx`, `BlockedContactRow.jsx`,
/// `UnblockConfirmDialog.jsx`).
class BlockedContactsPanel extends ConsumerStatefulWidget {
  const BlockedContactsPanel({super.key});

  @override
  ConsumerState<BlockedContactsPanel> createState() => _BlockedContactsPanelState();
}

class _BlockedContactsPanelState extends ConsumerState<BlockedContactsPanel> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _submittingUnblock = false;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _confirmUnblock(BlockedContact contact) async {
    if (_submittingUnblock) return;
    final name = contact.isDeleted
        ? 'Deleted Account'
        : (contact.displayName.isNotEmpty
            ? contact.displayName
            : (contact.username ?? 'this user'));

    final confirmed = await showConfirmSheet(
      context: context,
      centered: true,
      destructive: false,
      icon: MeetifyyIcons.shieldOff,
      title: 'Unblock $name?',
      description: 'They will be able to see your profile and content again.',
      confirmText: 'Unblock',
      cancelText: 'Cancel',
    );
    if (!confirmed || !mounted) return;

    setState(() => _submittingUnblock = true);
    try {
      await ref.read(blockedContactsControllerProvider.notifier).unblock(contact.id);
    } finally {
      if (mounted) setState(() => _submittingUnblock = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(blockedContactsControllerProvider);
    final ctrl = ref.read(blockedContactsControllerProvider.notifier);

    if (state.loading) {
      return SettingsCardGroup(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SettingsRowDivider(),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
              child: Row(
                children: [
                  SettingsSkeletonBox(width: 44, height: 44, radius: 999),
                  SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SettingsSkeletonBox(width: 120, height: 14, radius: 6),
                      SizedBox(height: 6),
                      SettingsSkeletonBox(width: 70, height: 12, radius: 6),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      );
    }

    final query = _search.text.trim();
    final normalizedQuery = query.toLowerCase();
    final filtered = normalizedQuery.isEmpty
        ? state.contacts
        : [
            for (final c in state.contacts)
              if (c.shownName.toLowerCase().contains(normalizedQuery) ||
                  (c.username?.toLowerCase().contains(normalizedQuery) ?? false))
                c,
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.error != null)
          Container(
            margin: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colors.danger.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.danger.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                MeetifyyIcon(MeetifyyIcons.alertCircle, size: 18, color: colors.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    state.error!,
                    style: MeetifyyFonts.interStyle(
                      size: 13.5,
                      color: colors.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (state.contacts.length > 5)
          Container(
            margin: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 12),
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: colors.isDark ? const Color(0xFF35333F) : const Color(0xFFF4F5F7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colors.isDark
                    ? const Color.fromRGBO(255, 255, 255, 0.08)
                    : const Color.fromRGBO(15, 23, 42, 0.08),
              ),
            ),
            child: Row(
              children: [
                MeetifyyIcon(MeetifyyIcons.search, size: 16, color: colors.textMuted),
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
                                'Search blocked contacts',
                                style: MeetifyyFonts.interStyle(
                                  size: 14,
                                  color: colors.textLight,
                                ),
                              ),
                            ),
                          EditableText(
                            controller: _search,
                            focusNode: _searchFocus,
                            style: MeetifyyFonts.interStyle(
                              size: 14,
                              color: colors.textMain,
                            ),
                            cursorColor: colors.primaryInk,
                            backgroundCursorColor: colors.textLight,
                            selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                            selectionControls: materialTextSelectionHandleControls,
                            contextMenuBuilder: (ctx, editableState) =>
                                AdaptiveTextSelectionToolbar.editableText(
                              editableTextState: editableState,
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (state.contacts.isEmpty && state.error == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
            child: Column(
              children: [
                MeetifyyIcon(MeetifyyIcons.shieldOff, size: 44, color: colors.textLight),
                const SizedBox(height: 12),
                Text(
                  "You haven't blocked anyone.",
                  textAlign: TextAlign.center,
                  style: MeetifyyFonts.interStyle(
                    size: 15,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          )
        else if (filtered.isEmpty && normalizedQuery.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
            child: Text(
              'No contacts match "$query".',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                color: colors.textMuted,
              ),
            ),
          )
        else if (filtered.isNotEmpty)
          SettingsCardGroup(
            children: [
              for (var i = 0; i < filtered.length; i++) ...[
                if (i > 0) const SettingsRowDivider(inset: false),
                _BlockedContactRow(
                  contact: filtered[i],
                  removing: state.removingId == filtered[i].id,
                  busy: _submittingUnblock,
                  onUnblock: () => unawaited(_confirmUnblock(filtered[i])),
                ),
              ],
            ],
          ),
        if (state.hasMore && normalizedQuery.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: Pressable(
                onTap: state.loadingMore ? null : () => unawaited(ctrl.loadMore()),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colors.borderLight),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Opacity(
                        opacity: state.loadingMore ? 0.0 : 1.0,
                        child: Text(
                          'Load more',
                          style: MeetifyyFonts.interStyle(
                            size: 13.5,
                            weight: TypeScale.semibold,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                      if (state.loadingMore)
                        MeetifyySpinner(size: 16, color: colors.textMuted),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _BlockedContactRow extends StatelessWidget {
  const _BlockedContactRow({
    required this.contact,
    required this.removing,
    required this.busy,
    required this.onUnblock,
  });

  final BlockedContact contact;
  final bool removing;
  final bool busy;
  final VoidCallback onUnblock;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dateText = formatBlockedDate(contact.blockedAt);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: removing ? 0.0 : 1.0,
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 200),
        offset: removing ? const Offset(-0.06, 0) : Offset.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
          child: Row(
            children: [
              UserAvatar(
                avatar: contact.isDeleted ? null : contact.avatar,
                name: contact.shownName,
                size: 44,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contact.shownName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.5,
                        weight: TypeScale.semibold,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      contact.isDeleted
                          ? '—'
                          : (contact.username != null && contact.username!.isNotEmpty
                              ? '@${contact.username}'
                              : '—'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.8,
                        color: colors.textMuted,
                      ),
                    ),
                    if (dateText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Blocked on $dateText',
                        style: MeetifyyFonts.interStyle(
                          size: 11.8,
                          color: colors.textLight,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Pressable(
                onTap: (removing || busy) ? null : onUnblock,
                enabled: !(removing || busy),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colors.borderLight),
                  ),
                  child: Text(
                    'Unblock',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: TypeScale.semibold,
                      color: colors.textMain,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
