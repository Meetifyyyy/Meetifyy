import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/community_detail_controller.dart';

/// Shows the one-time welcome dialog when a newly promoted moderator opens a
/// community (`ModeratorWelcomeModal.jsx`).
Future<void> showModeratorWelcomeSheet(
  BuildContext context, {
  String? communityName,
  required List<ModeratorPermission> permissions,
  required VoidCallback onAcknowledge,
}) async {
  await showDragSheet<void>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    dismissible: true,
    semanticLabel: 'Moderator promotion notice',
    style: const DragSheetStyle(
      dialogWidth: 440,
      dialogPadding: EdgeInsets.all(32),
    ),
    builder: (sheetCtx) => _ModeratorWelcomeBody(
      communityName: communityName,
      permissions: permissions,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
  onAcknowledge();
}

/// Shows the owner confirmation dialog listing moderator powers before
/// promoting a member (`PromoteModeratorModal.jsx`). Returns true if confirmed.
Future<bool> showPromoteModeratorSheet(
  BuildContext context, {
  required String memberName,
  required Future<bool> Function() onConfirm,
}) async {
  final res = await showDragSheet<bool>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    dismissible: true,
    semanticLabel: 'Promote moderator confirmation',
    style: const DragSheetStyle(
      dialogWidth: 440,
      dialogPadding: EdgeInsets.all(32),
    ),
    builder: (sheetCtx) => _PromoteModeratorBody(
      memberName: memberName,
      onConfirm: onConfirm,
      onCancel: () => Navigator.of(sheetCtx).pop(false),
      onSuccess: () => Navigator.of(sheetCtx).pop(true),
    ),
  );
  return res ?? false;
}

class _ModeratorWelcomeBody extends StatelessWidget {
  const _ModeratorWelcomeBody({
    this.communityName,
    required this.permissions,
    required this.onClose,
  });

  final String? communityName;
  final List<ModeratorPermission> permissions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Center(
            child: MeetifyyIcon(
              MeetifyyIcons.shield,
              size: 24,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          "You're now a moderator${communityName != null && communityName!.isNotEmpty ? ' of $communityName' : ''}",
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 17.5,
            weight: FontWeight.w700,
            height: 1.3,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "Here's what you can do:",
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(size: 13.8, color: colors.textMuted),
        ),
        const SizedBox(height: 14),
        _ModeratorPermissionList(permissions: permissions),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: Pressable(
            onTap: onClose,
            semanticLabel: 'Got it',
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Text(
                'Got it',
                style: MeetifyyFonts.interStyle(
                  size: 14.5,
                  weight: FontWeight.w600,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PromoteModeratorBody extends ConsumerStatefulWidget {
  const _PromoteModeratorBody({
    required this.memberName,
    required this.onConfirm,
    required this.onCancel,
    required this.onSuccess,
  });

  final String memberName;
  final Future<bool> Function() onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onSuccess;

  @override
  ConsumerState<_PromoteModeratorBody> createState() =>
      _PromoteModeratorBodyState();
}

class _PromoteModeratorBodyState extends ConsumerState<_PromoteModeratorBody> {
  bool _busy = false;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await widget.onConfirm();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      widget.onSuccess();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final permsAsync = ref.watch(moderatorPermissionsProvider);
    final permissions = permsAsync.value ?? const <ModeratorPermission>[];
    final canConfirm = !_busy &&
        !permsAsync.isLoading &&
        !permsAsync.hasError &&
        permissions.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Center(
            child: MeetifyyIcon(
              MeetifyyIcons.shieldPlus,
              size: 24,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Make ${widget.memberName.isNotEmpty ? widget.memberName : 'this member'} a moderator?',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 17.5,
            weight: FontWeight.w700,
            height: 1.3,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "They'll be able to:",
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(size: 13.8, color: colors.textMuted),
        ),
        const SizedBox(height: 14),
        _ModeratorPermissionList(
          permissions: permissions,
          isLoading: permsAsync.isLoading,
          isError: permsAsync.hasError,
        ),
        const SizedBox(height: 12),
        Text(
          'You can remove moderator access at any time.',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(size: 12.6, color: colors.textMuted),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Pressable(
                enabled: !_busy,
                onTap: widget.onCancel,
                semanticLabel: 'Cancel',
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Cancel',
                    style: MeetifyyFonts.interStyle(
                      size: 14.5,
                      weight: FontWeight.w600,
                      color: colors.textMain,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Pressable(
                enabled: canConfirm,
                onTap: () => unawaited(_submit()),
                semanticLabel: 'Make moderator',
                child: Opacity(
                  opacity: canConfirm ? 1.0 : 0.55,
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _busy ? 'Making moderator…' : 'Make moderator',
                      style: MeetifyyFonts.interStyle(
                        size: 14.5,
                        weight: FontWeight.w600,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ModeratorPermissionList extends StatelessWidget {
  const _ModeratorPermissionList({
    required this.permissions,
    this.isLoading = false,
    this.isError = false,
  });

  final List<ModeratorPermission> permissions;
  final bool isLoading;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (isLoading) {
      return const RowSkeleton(count: 3, rowHeight: 46);
    }
    if (isError || permissions.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.bgSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.border),
        ),
        child: Text(
          isError
              ? 'Unable to load permissions.'
              : 'No moderator permissions listed.',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < permissions.length; i++) ...[
            if (i > 0) Container(height: 1, color: colors.borderLight),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: MeetifyyIcon(
                        MeetifyyIcons.check,
                        size: 12.5,
                        strokeWidth: 2.5,
                        color: colors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          permissions[i].label,
                          style: MeetifyyFonts.interStyle(
                            size: 13.8,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                        if (permissions[i].description.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            permissions[i].description,
                            style: MeetifyyFonts.interStyle(
                              size: 12.6,
                              height: 1.35,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                        if (permissions[i].limit != null &&
                            permissions[i].limit!.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            permissions[i].limit!,
                            style: MeetifyyFonts.interStyle(
                              size: 12,
                              height: 1.35,
                              color: colors.textMuted,
                            ).copyWith(fontStyle: FontStyle.italic),
                          ),
                        ],
                      ],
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
