import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/group_invite_controller.dart';
import '../domain/conversation_url.dart';
import '../../../app/router/transitions/meetifyy_page.dart';

/// Opens the group preview bottom sheet from a group invite card (`GroupPreviewSheet.jsx`).
Future<void> showGroupPreviewSheet(
  BuildContext context, {
  String? groupId,
  String? code,
  String? messageId,
  String? snapshotName,
  String? snapshotAvatar,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: snapshotName ?? 'Group Invite',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 0),
      bottomPadding: 24,
    ),
    builder: (ctx) => _GroupPreviewContent(
      query: GroupInviteQuery(
        groupId: groupId,
        code: code,
        messageId: messageId,
      ),
      snapshotName: snapshotName,
      snapshotAvatar: snapshotAvatar,
      onClose: () => DragSheet.maybeOf(ctx)?.close(),
    ),
  );
}

/// Full route view for `/g/:code` deep links (`GroupInviteLinkRoute.jsx`).
class GroupInviteRouteScreen extends StatelessWidget {
  const GroupInviteRouteScreen({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              10 + padding.left,
              padding.top + 8,
              16 + padding.right,
              8,
            ),
            child: Row(
              children: [
                Pressable(
                  onTap: () {
                    final router = GoRouter.of(context);
                    if (router.canPop()) {
                      router.pop();
                    } else {
                      router.go(Routes.messages);
                    }
                  },
                  semanticLabel: 'Back to Messages',
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: MeetifyyIcon(
                        MeetifyyIcons.chevronLeft,
                        size: 24,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Group Invite',
                  style: MeetifyyFonts.interStyle(
                    size: 17,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  16,
                  24,
                  24 + padding.bottom,
                ),
                child: _GroupPreviewContent(
                  query: GroupInviteQuery(code: code),
                  replaceOnOpen: true,
                  onClose: () {
                    if (context.canPop()) context.pop();
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Inline panel rendered inside [ChatScreen] when viewing a group you are not a
/// member of (`GroupInvitePanel.jsx`).
class GroupInvitePanel extends StatelessWidget {
  const GroupInvitePanel({super.key, required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: _GroupPreviewContent(
          query: GroupInviteQuery(groupId: groupId),
        ),
      ),
    );
  }
}

class _GroupPreviewContent extends ConsumerWidget {
  const _GroupPreviewContent({
    required this.query,
    this.snapshotName,
    this.snapshotAvatar,
    this.replaceOnOpen = false,
    this.onClose,
  });

  final GroupInviteQuery query;
  final String? snapshotName;
  final String? snapshotAvatar;
  final bool replaceOnOpen;
  final VoidCallback? onClose;

  static ({
    String label,
    bool enabled,
    String? busyLabel,
    String? note,
  }) _actionSpec(GroupInvitePreview preview) {
    return switch (preview.joinState) {
      'MEMBER' => (
          label: 'Open group',
          enabled: true,
          busyLabel: null,
          note: null,
        ),
      'APPROVAL_REQUIRED' => (
          label: 'Request to join',
          enabled: true,
          busyLabel: 'Sending request…',
          note: 'An admin reviews requests to join this group.',
        ),
      'REQUESTED' => (
          label: 'Request pending',
          enabled: false,
          busyLabel: null,
          note: 'An admin will review your request.',
        ),
      'REJECTED' => (
          label: 'Request declined',
          enabled: false,
          busyLabel: null,
          note: _askAgainNote(preview.retryAt),
        ),
      'INVITE_EXPIRED' => (
          label: 'Invite link expired',
          enabled: false,
          busyLabel: null,
          note: 'Ask a member for a new invite.',
        ),
      'INVITE_REVOKED' || 'INVITE_INVALID' => (
          label: 'Invite link no longer valid',
          enabled: false,
          busyLabel: null,
          note: 'Ask a member for a new invite.',
        ),
      'CLOSED' => (
          label: 'Group ended',
          enabled: false,
          busyLabel: null,
          note: 'This group is no longer accepting members.',
        ),
      'BLOCKED' => (
          label: 'Unavailable',
          enabled: false,
          busyLabel: null,
          note: "You can't join this group.",
        ),
      _ => (
          label: 'Join group',
          enabled: true,
          busyLabel: 'Joining…',
          note: null,
        ),
    };
  }

  static String _askAgainNote(String? retryAt) {
    if (retryAt == null || retryAt.isEmpty) {
      return 'You can ask to join again later.';
    }
    final target = DateTime.tryParse(retryAt);
    if (target == null) return 'You can ask to join again later.';
    final ms = target.difference(DateTime.now()).inMilliseconds;
    if (ms <= 0) return 'You can ask to join again now.';
    final hours = (ms / (60 * 60 * 1000)).ceil();
    if (hours <= 1) return 'You can ask to join again in under an hour.';
    return 'You can ask to join again in $hours hours.';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final state = ref.watch(groupInviteControllerProvider(query));
    final controller = ref.read(groupInviteControllerProvider(query).notifier);
    final preview = state.preview;

    final hasSnapshotName =
        snapshotName != null && snapshotName!.trim().isNotEmpty;

    if (preview == null && state.loading) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          UserAvatar(
            avatar: snapshotAvatar,
            size: 72,
            name: hasSnapshotName ? snapshotName!.trim() : null,
            group: true,
            loading: !hasSnapshotName,
          ),
          const SizedBox(height: 12),
          if (hasSnapshotName)
            Text(
              snapshotName!.trim(),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MeetifyyFonts.interStyle(
                size: 19,
                weight: FontWeight.w700,
                height: 1.3,
                color: colors.textMain,
              ),
            )
          else
            const Skeleton.text(
              width: 160,
              height: 23,
            ),
          const SizedBox(height: 10),
          const _GroupPreviewFaces(loading: true),
          const SizedBox(height: 8),
          const SizedBox(
            height: 20,
            child: Center(
              child: Skeleton.text(
                width: 72,
                height: 16,
              ),
            ),
          ),
          const SizedBox(height: 14),
          const SizedBox(
            width: double.infinity,
            child: ActionButton(label: '\u00A0', onPressed: null),
          ),
        ],
      );
    }

    if (preview == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          UserAvatar(
            avatar: snapshotAvatar,
            size: 72,
            name: hasSnapshotName ? snapshotName!.trim() : null,
            group: true,
          ),
          const SizedBox(height: 12),
          Text(
            state.error ?? "Couldn't load this group",
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 19,
              weight: FontWeight.w700,
              height: 1.3,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ActionButton(
              label: 'Try again',
              onPressed: () => unawaited(controller.refresh()),
            ),
          ),
        ],
      );
    }

    final spec = _actionSpec(preview);
    final countText = preview.memberCount == 1
        ? '1 member'
        : '${preview.memberCount} members';

    Future<void> onPrimaryTap() async {
      final router = GoRouter.maybeOf(context);
      if (preview.joinState == 'MEMBER') {
        final route =
            '/messages/${slugifyConversationName(preview.name)}/${Uri.encodeComponent(preview.publicId)}';
        if (router != null) {
          if (replaceOnOpen) {
            router.go(route);
          } else {
            unawaited(router.openPage<void>(route, effect: PageEffect.none));
          }
        }
        onClose?.call();
        return;
      }

      if (preview.requiresVerification &&
          ref.read(sessionControllerProvider).user?.isVerified != true) {
        final user = ref.read(sessionControllerProvider).user;
        await showVerificationSheet(
          context,
          message: 'Verify your account to join this group.',
          isPending: user?.isVerificationPending ?? false,
        );
        return;
      }

      final result = await controller.joinOrRequest();
      if (!context.mounted || result == null) return;
      if (result.joined) {
        final slug = slugifyConversationName(preview.name);
        final pub =
            result.publicId.isNotEmpty ? result.publicId : preview.publicId;
        final route = '/messages/$slug/${Uri.encodeComponent(pub)}';
        if (router != null) {
          if (replaceOnOpen) {
            router.go(route);
          } else {
            unawaited(router.openPage<void>(route, effect: PageEffect.none));
          }
        }
        onClose?.call();
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        UserAvatar(
          avatar: preview.avatar ?? snapshotAvatar,
          size: 72,
          name: preview.name,
          group: true,
        ),
        const SizedBox(height: 12),
        Text(
          preview.name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w700,
            height: 1.3,
            color: colors.textMain,
          ),
        ),
        if (preview.description != null &&
            preview.description!.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            preview.description!.trim(),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: MeetifyyFonts.interStyle(
              size: 13.5,
              color: colors.textMuted,
            ),
          ),
        ],
        const SizedBox(height: 10),
        _GroupPreviewFaces(members: preview.memberPreview),
        const SizedBox(height: 8),
        SizedBox(
          height: 20,
          child: Center(
            child: Text(
              countText,
              style: MeetifyyFonts.interStyle(
                size: 13.6,
                weight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: ActionButton(
            label: state.submitting && spec.busyLabel != null
                ? spec.busyLabel!
                : spec.label,
            onPressed: (spec.enabled && !state.submitting)
                ? () => unawaited(onPrimaryTap())
                : null,
          ),
        ),
        if (spec.note != null) ...[
          const SizedBox(height: 10),
          Text(
            spec.note!,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 13,
              height: 1.4,
              color: colors.textMuted,
            ),
          ),
        ],
      ],
    );
  }
}

/// Overlapping `36×36` member face stack (`GroupPreview.jsx` `Faces` +
/// `GroupPreview.module.css` `.faces` / `.face` / `.faceSkeleton`).
/// Always reserves `36 px` height so loading in does not move the primary button.
class _GroupPreviewFaces extends StatelessWidget {
  const _GroupPreviewFaces({
    this.members = const <GroupMemberDetail>[],
    this.loading = false,
  });

  final List<GroupMemberDetail> members;
  final bool loading;

  static const double _faceSize = 36.0;
  static const double _ringWidth = 2.0;
  static const double _innerSize = _faceSize - (_ringWidth * 2);
  static const double _step = 26.0; // 36px - 10px overlap (`margin-left: -10px`)

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shown = members.take(5).toList(growable: false);
    final count = loading ? 3 : shown.length;

    if (count == 0) {
      return const SizedBox(height: _faceSize);
    }

    final totalWidth = _faceSize + (count - 1) * _step;
    return SizedBox(
      width: totalWidth,
      height: _faceSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < count; i++)
            Positioned(
              left: i * _step,
              top: 0,
              child: Container(
                width: _faceSize,
                height: _faceSize,
                padding: const EdgeInsets.all(_ringWidth),
                decoration: BoxDecoration(
                  color: colors.bgWhite,
                  shape: BoxShape.circle,
                ),
                child: loading
                    ? const Skeleton.circle(size: _innerSize)
                    : UserAvatar(
                        avatar: shown[i].avatar,
                        size: _innerSize,
                        name: shown[i].shownName,
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
