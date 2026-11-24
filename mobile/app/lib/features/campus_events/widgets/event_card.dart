import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../domain/event_date_time.dart';
import 'event_3d_icons.dart';

/// Official Campus Event card (`CampusEventCardView.jsx` + `CampusEvents.module.css`).
///
/// Features an inset `4:5` portrait poster, `Hero` transition to detail,
/// rep-only top-right Edit/Delete glass pills, Draft-only amber badge, and the
/// Bezier notched date pill straddling the bottom of the poster.
class CampusEventCard extends ConsumerWidget {
  const CampusEventCard({
    super.key,
    required this.event,
    this.width = 215,
    this.canManage = false,
    required this.onTap,
    this.onEdit,
    this.onDelete,
  });

  final CampusEvent event;
  final double width;
  final bool canManage;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.postThumbSources(event.posterUrl);
    final dateText = formatEventCardDate(event.startTime);
    final isDraft = event.status == CampusEventStatus.draft;

    final posterFallback = Container(
      decoration: BoxDecoration(
        color: colors.isDark ? const Color(0xFF1E1E24) : colors.bgSoft,
      ),
      alignment: Alignment.center,
      child: const Calendar3DIcon(size: 48),
    );

    return Pressable(
      onTap: onTap,
      pressedScale: 0.98,
      semanticLabel: event.title,
      child: Container(
        width: width,
        padding: const EdgeInsets.fromLTRB(7, 7, 7, 9),
        decoration: BoxDecoration(
          color: colors.isDark ? const Color(0xFF1C1C20) : colors.bgWhite,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colors.isDark
                ? const Color.fromRGBO(255, 255, 255, 0.08)
                : colors.border,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.bottomCenter,
              children: [
                AspectRatio(
                  aspectRatio: 2 / 2.5,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(15),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Hero(
                          tag: 'campus-event-poster-${event.id}',
                          child: sources.isEmpty
                              ? posterFallback
                              : Image(
                                  image: MediaImage(
                                    ref: event.posterUrl!,
                                    variant: 'event-card',
                                    sources: sources,
                                    loader: loader,
                                  ),
                                  fit: BoxFit.cover,
                                  alignment: Alignment.topCenter,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => posterFallback,
                                ),
                        ),
                        if (isDraft)
                          Positioned(
                            top: 8,
                            left: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF59E0B),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'DRAFT',
                                style: MeetifyyFonts.interStyle(
                                  size: 10.5,
                                  weight: FontWeight.w800,
                                  color: const Color(0xFF000000),
                                ),
                              ),
                            ),
                          ),
                        if (canManage)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (onEdit != null)
                                  _PosterActionButton(
                                    icon: MeetifyyIcons.pencil,
                                    semanticLabel: 'Edit event',
                                    onTap: onEdit!,
                                  ),
                                if (onEdit != null && onDelete != null)
                                  const SizedBox(width: 6),
                                if (onDelete != null)
                                  _PosterActionButton(
                                    icon: MeetifyyIcons.trash2,
                                    semanticLabel: 'Delete event',
                                    danger: true,
                                    onTap: onDelete!,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  bottom: -11,
                  child: _NotchedDatePill(label: dateText),
                ),
              ],
            ),
            const SizedBox(height: 15),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 16.8,
                      weight: FontWeight.w700,
                      height: 1.25,
                      color: colors.textMain,
                    ),
                  ),
                  if (event.hostedBy.isNotEmpty) ...[
                    const SizedBox(height: 2.5),
                    Text(
                      event.hostedBy.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.5,
                        weight: FontWeight.w600,
                        letterSpacingEm: 0.04,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterActionButton extends StatelessWidget {
  const _PosterActionButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.danger = false,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Semantics(
        button: true,
        label: semanticLabel,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: danger
                ? const Color.fromRGBO(220, 38, 38, 0.85)
                : const Color.fromRGBO(15, 23, 42, 0.72),
            shape: BoxShape.circle,
            border: Border.all(
              color: const Color.fromRGBO(255, 255, 255, 0.24),
            ),
          ),
          alignment: Alignment.center,
          child: MeetifyyIcon(
            icon,
            size: 14,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  }
}

class _NotchedDatePill extends StatelessWidget {
  const _NotchedDatePill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CustomPaint(
      painter: _NotchedPillPainter(
        fill: colors.isDark ? const Color(0xFF1C1C20) : colors.bgWhite,
        border: colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.14)
            : colors.border,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
        child: Text(
          label,
          style: MeetifyyFonts.changaOneStyle(
            size: 13.1,
            letterSpacingEm: 0.04,
            color: colors.textMain,
          ),
        ),
      ),
    );
  }
}

/// Bezier notched badge (`CampusEventCardView.jsx` `datePillBg`).
class _NotchedPillPainter extends CustomPainter {
  const _NotchedPillPainter({required this.fill, required this.border});

  final Color fill;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 160.0;
    final sy = size.height / 36.0;
    final path = Path()
      ..moveTo(22 * sx, 0)
      ..lineTo(138 * sx, 0)
      ..quadraticBezierTo(147 * sx, 0, 152 * sx, 9 * sy)
      ..lineTo(156.5 * sx, 15 * sy)
      ..quadraticBezierTo(160 * sx, 18 * sy, 156.5 * sx, 21 * sy)
      ..lineTo(152 * sx, 27 * sy)
      ..quadraticBezierTo(147 * sx, 36 * sy, 138 * sx, 36 * sy)
      ..lineTo(22 * sx, 36 * sy)
      ..quadraticBezierTo(13 * sx, 36 * sy, 8 * sx, 27 * sy)
      ..lineTo(3.5 * sx, 21 * sy)
      ..quadraticBezierTo(0, 18 * sy, 3.5 * sx, 15 * sy)
      ..lineTo(8 * sx, 9 * sy)
      ..quadraticBezierTo(13 * sx, 0, 22 * sx, 0)
      ..close();

    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _NotchedPillPainter oldDelegate) =>
      oldDelegate.fill != fill || oldDelegate.border != border;
}
