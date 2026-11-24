import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../application/join_controller.dart';
import '../domain/community_meta.dart';

/// Join control pill (`JoinAction.jsx` + `.module.css`): renders `Owner`,
/// `Joined`, `Requested`, `Request` (private), or `Join` (public) with a
/// 44 px vertical tap target around the 30 px pill.
class JoinAction extends ConsumerWidget {
  const JoinAction({
    super.key,
    required this.community,
    this.onTile = false,
    this.onTileInk,
    this.onTileDeep,
  });

  final CommunitySummary community;
  final bool onTile;
  final Color? onTileInk;
  final Color? onTileDeep;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final me = ref.watch(sessionControllerProvider.select((s) => s.user));
    final pendingIds = ref.watch(communityJoinControllerProvider);
    final requesting = pendingIds.contains(community.id);
    final role = community.userRole?.toUpperCase();
    final isOwner = (community.ownerId != null &&
            me != null &&
            community.ownerId == me.id) ||
        role == 'OWNER';
    final isJoined = community.isJoined ||
        role == 'OWNER' ||
        role == 'MODERATOR' ||
        role == 'MEMBER';

    final tileInk =
        onTileInk ?? (onTile ? const Color(0xFFFFFFFF) : colors.textMuted);
    final tile = tileColors(community.color);
    final tileDeep = onTileDeep ?? tile.deep;

    if (isOwner) {
      return _SettledChip(
        label: 'Owner',
        borderColor: onTile ? tileInk : colors.border,
        textColor: onTile ? tileInk : colors.textMuted,
      );
    }
    if (isJoined) {
      return _SettledChip(
        label: 'Joined',
        borderColor: onTile ? tileInk : colors.border,
        textColor: onTile ? tileInk : colors.textMuted,
      );
    }
    if (community.hasPendingRequest) {
      return _SettledChip(
        label: 'Requested',
        borderColor: onTile ? tileInk : colors.border,
        textColor: onTile ? tileInk : colors.textMuted,
      );
    }

    final isPrivate = community.isPrivate;
    final label = isPrivate ? (requesting ? 'Sending…' : 'Request') : 'Join';
    final bgColor = onTile
        ? (colors.isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
        : colors.primary;
    final fgColor = onTile
        ? (colors.isDark ? tileDeep : const Color(0xFFFFFFFF))
        : const Color(0xFFFFFFFF);

    return Pressable(
      enabled: !requesting,
      semanticLabel: '${isPrivate ? 'Request to join' : 'Join'} ${community.name}',
      onTap: () {
        final ctrl = ref.read(communityJoinControllerProvider.notifier);
        if (isPrivate) {
          unawaited(ctrl.requestToJoin(community));
        } else {
          ctrl.toggleJoin(community, forceJoined: true);
        }
      },
      child: Padding(
        // Extends hit target vertically to 44 px around the 30 px pill (`::after`).
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Opacity(
          opacity: requesting ? 0.7 : 1.0,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(999),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 13.44,
                weight: onTile ? FontWeight.w700 : FontWeight.w600,
                height: 1,
                color: fgColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettledChip extends StatelessWidget {
  const _SettledChip({
    required this.label,
    required this.borderColor,
    required this.textColor,
  });

  final String label;
  final Color borderColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: MeetifyyFonts.interStyle(
          size: 13.44,
          weight: FontWeight.w600,
          height: 1,
          color: textColor,
        ),
      ),
    );
  }
}
