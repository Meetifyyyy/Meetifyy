import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/activity_cover.dart';
import '../../../shared/widgets/calendar_badge.dart';
import '../domain/invite_lifecycle.dart';

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatInviteDateTime(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '';
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return '';
  final local = parsed.toLocal();
  final month = _months[local.month - 1];
  final hour24 = local.hour;
  final period = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final min = local.minute.toString().padLeft(2, '0');
  return '$month ${local.day}, $hour12:$min $period';
}

/// Activity invitation row matching `InvitationItem.jsx` + `.module.css`.
class InvitationTile extends StatefulWidget {
  const InvitationTile({
    super.key,
    required this.invitation,
    required this.isRead,
    required this.isBusy,
    required this.onTapCard,
    required this.onTapHost,
    required this.onAccept,
    required this.onDecline,
    this.isLast = false,
  });

  final ActivityInvitation invitation;
  final bool isRead;
  final bool isBusy;
  final VoidCallback onTapCard;
  final ValueChanged<String> onTapHost;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final bool isLast;

  @override
  State<InvitationTile> createState() => _InvitationTileState();
}

class _InvitationTileState extends State<InvitationTile> {
  late final TapGestureRecognizer _hostTap = TapGestureRecognizer();

  @override
  void dispose() {
    _hostTap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final inv = widget.invitation;
    final status = resolveInviteStatus(
      lifecycleStatus: inv.status,
      activityStatus: inv.activityStatus,
      startDate: inv.startDate,
      isActivityCancelled: inv.isActivityCancelled,
    );
    final isSettled = status != InviteLifecycleStatus.pending;
    final hostLabel = inv.hostName.isNotEmpty ? inv.hostName : 'Someone';
    final dateLabel = _formatInviteDateTime(inv.startDate);

    final hostTarget = inv.hostUsername.isNotEmpty
        ? inv.hostUsername
        : inv.hostId;
    _hostTap.onTap = hostTarget.isNotEmpty
        ? () => widget.onTapHost(hostTarget)
        : widget.onTapCard;

    Widget baseCover = ActivityCoverImage(
      seed: inv.title.isNotEmpty ? inv.title : inv.activityId,
      size: 42,
      borderRadius: 10,
      coverImage: inv.coverImage,
      coverColor: inv.coverColor,
      border: Border.all(color: colors.border),
    );
    if (isSettled) {
      baseCover = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.80, 0.14, 0.06, 0, 0, //
          0.14, 0.80, 0.06, 0, 0,
          0.14, 0.14, 0.72, 0, 0,
          0, 0, 0, 1, 0,
        ]),
        child: baseCover,
      );
    }

    final cover = SizedBox(
      width: 42,
      height: 42,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          baseCover,
          if (inv.startDate != null && inv.startDate!.isNotEmpty)
            Positioned(
              bottom: -7,
              right: -9,
              child: CalendarBadge(
                date: inv.startDate,
                size: CalendarBadgeSize.badge,
                sentenceCaseMonth: true,
                borderColor: colors.bgWhite,
                borderWidth: 2.5,
              ),
            ),
        ],
      ),
    );

    return Pressable(
      onTap: widget.onTapCard,
      pressedScale: 1.0,
      pressedOpacity: 0.94,
      child: Stack(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: widget.isRead
                  ? null
                  : colors.primaryInk.withValues(alpha: colors.isDark ? 0.08 : 0.05),
              border: widget.isLast
                  ? null
                  : Border(bottom: BorderSide(color: colors.borderLight)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: cover,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text.rich(
                        TextSpan(
                          style: MeetifyyFonts.interStyle(
                            size: 13.44,
                            height: 1.35,
                            color: colors.textMuted,
                          ),
                          children: [
                            TextSpan(
                              text: hostLabel,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colors.textMain,
                              ),
                              recognizer: _hostTap,
                            ),
                            const TextSpan(text: ' invited you to '),
                            TextSpan(
                              text: inv.title.isNotEmpty
                                  ? inv.title
                                  : 'this activity',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (dateLabel.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          dateLabel,
                          style: MeetifyyFonts.interStyle(
                            size: 12.32,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (!isSettled)
                        Row(
                          children: [
                            Pressable(
                              onTap: widget.isBusy ? null : widget.onAccept,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18.4,
                                  vertical: 6.4,
                                ),
                                decoration: BoxDecoration(
                                  color: widget.isBusy
                                      ? colors.primary.withValues(alpha: 0.65)
                                      : colors.primary,
                                  borderRadius: BorderRadius.circular(9999),
                                ),
                                child: Text(
                                  widget.isBusy ? 'Joining…' : 'Accept',
                                  style: MeetifyyFonts.interStyle(
                                    size: 12.8,
                                    weight: FontWeight.w600,
                                    color: const Color(0xFFFFFFFF),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10.4),
                            Pressable(
                              onTap: widget.isBusy ? null : widget.onDecline,
                              child: Opacity(
                                opacity: widget.isBusy ? 0.65 : 1.0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18.4,
                                    vertical: 6.4,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(9999),
                                    border: Border.all(color: colors.border),
                                  ),
                                  child: Text(
                                    'Decline',
                                    style: MeetifyyFonts.interStyle(
                                      size: 12.8,
                                      weight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        _StatusPill(status: status),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!widget.isRead)
            Positioned(
              left: 5,
              top: 34,
              child: Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: colors.primaryInk,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final InviteLifecycleStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = colors.isDark;
    final (Color fg, Color bg, Color border) = switch (status) {
      InviteLifecycleStatus.accepted => (
          colors.success,
          const Color.fromRGBO(34, 197, 94, 0.12),
          const Color.fromRGBO(34, 197, 94, 0.35),
        ),
      InviteLifecycleStatus.declined => (
          colors.danger,
          const Color.fromRGBO(239, 68, 68, 0.10),
          const Color.fromRGBO(239, 68, 68, 0.32),
        ),
      InviteLifecycleStatus.cancelled => (
          dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
          const Color.fromRGBO(245, 158, 11, 0.14),
          const Color.fromRGBO(245, 158, 11, 0.35),
        ),
      InviteLifecycleStatus.expired || InviteLifecycleStatus.pending => (
          colors.textMuted,
          dark
              ? const Color.fromRGBO(255, 255, 255, 0.08)
              : const Color.fromRGBO(0, 0, 0, 0.06),
          colors.border,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10.4, vertical: 3.2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9999),
        border: Border.all(color: border),
      ),
      child: Text(
        status.label,
        style: MeetifyyFonts.interStyle(
          size: 11.52,
          weight: FontWeight.w600,
          letterSpacingEm: 0.02,
          color: fg,
        ),
      ),
    );
  }
}
