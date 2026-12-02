import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/user_avatar.dart';
import '../application/group_details_controller.dart';

/// Picker screen for transferring group ownership (`GroupChangeOwnerPage.jsx`).
class GroupChangeOwnerScreen extends ConsumerStatefulWidget {
  const GroupChangeOwnerScreen({
    super.key,
    required this.groupId,
    required this.details,
    required this.onBack,
  });

  final String groupId;
  final GroupDetails details;
  final VoidCallback onBack;

  @override
  ConsumerState<GroupChangeOwnerScreen> createState() =>
      _GroupChangeOwnerScreenState();
}

class _GroupChangeOwnerScreenState
    extends ConsumerState<GroupChangeOwnerScreen> {
  String? _selectedUserId;

  Future<void> _confirmTransfer(
    GroupDetails details,
    GroupMemberDetail member,
  ) async {
    final notifier =
        ref.read(groupDetailsControllerProvider(widget.groupId).notifier);
    final ok = await showConfirmSheet(
      context: context,
      title: 'Transfer Ownership?',
      description:
          'Make ${member.shownName} (@${member.username}) the new owner of "${details.name}"? You will become an admin.',
      confirmText: 'Transfer',
      destructive: true,
      icon: MeetifyyIcons.shield,
    );
    if (!ok || !mounted) return;
    final transferred = await notifier.transferOwnership(member.userId);
    if (transferred && mounted) widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final details = ref.watch(
          groupDetailsControllerProvider(widget.groupId)
              .select((s) => s.details),
        ) ??
        widget.details;
    final candidates = [
      for (final m in details.memberDetails)
        if (m.userId != details.ownerId) m,
    ];
    final selectedMember = candidates.cast<GroupMemberDetail?>().firstWhere(
          (m) => m?.userId == _selectedUserId,
          orElse: () => null,
        );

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
                  semanticLabel: 'Back to settings',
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
                    'Transfer Ownership',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 17,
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
            child: candidates.isEmpty
                ? const EmptyState(
                    icon: MeetifyyIcons.users,
                    title: 'No other members',
                    message:
                        'Add another member before transferring group ownership.',
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      16 + padding.left,
                      12,
                      16 + padding.right,
                      16,
                    ),
                    itemCount: candidates.length,
                    itemBuilder: (context, index) {
                      final m = candidates[index];
                      final selected = m.userId == _selectedUserId;
                      return Pressable(
                        onTap: () => setState(() => _selectedUserId = m.userId),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: selected ? colors.bgSoft : colors.bgWhite,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected
                                  ? colors.primaryInk
                                  : colors.borderLight,
                              width: selected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              UserAvatar(
                                avatar: m.avatar,
                                size: 42,
                                name: m.shownName,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      m.shownName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.5,
                                        weight: FontWeight.w600,
                                        color: colors.textMain,
                                      ),
                                    ),
                                    Text(
                                      '@${m.username}${m.role == 'ADMIN' ? ' · Admin' : ''}',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.5,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: selected ? colors.primary : null,
                                  border: Border.all(
                                    color: selected
                                        ? colors.primary
                                        : colors.borderDark,
                                    width: 1.5,
                                  ),
                                ),
                                child: selected
                                    ? const Center(
                                        child: MeetifyyIcon(
                                          MeetifyyIcons.check,
                                          size: 12,
                                          color: Color(0xFFFFFFFF),
                                        ),
                                      )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (selectedMember != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                16 + padding.left,
                8,
                16 + padding.right,
                16 + padding.bottom,
              ),
              child: ActionButton(
                label: 'Transfer to ${selectedMember.shownName}',
                tone: ActionButtonTone.danger,
                onPressed: () =>
                    unawaited(_confirmTransfer(details, selectedMember)),
              ),
            ),
        ],
      ),
    );
  }
}
