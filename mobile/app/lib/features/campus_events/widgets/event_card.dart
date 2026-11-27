import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../campus/campus.dart';

const List<String> _months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const List<String> _monthsTitle = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const List<String> _weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
const List<String> _weekdaysTitle = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The event's poster, or a colour block with its initial when it has none.
class CampusEventPoster extends ConsumerWidget {
  const CampusEventPoster({
    super.key,
    required this.event,
    this.variant = 'event-poster',
    this.borderRadius = BorderRadius.zero,
  });

  final CampusEvent event;
  final String variant;
  final BorderRadius borderRadius;


  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaLoaderProvider);
    final signed = loader.signedSources(event.posterUrl);
    final sources = signed.isNotEmpty ? signed : loader.postThumbSources(event.posterUrl);
    final fallback = ColoredBox(
      color: CampusPalette.cycle(event.id.hashCode),
      child: Center(
        child: Text(
          event.title.trim().isEmpty ? '?' : event.title.trim().characters.first.toUpperCase(),
          style: campusHeading(44, CampusPalette.ink),
        ),
      ),
    );
    final image = sources.isEmpty
          ? fallback
          : Image(
              image: MediaImage(ref: event.posterUrl!, variant: variant, sources: sources, loader: loader),
              fit: BoxFit.cover,
              alignment: Alignment.center,
              // Linear + mipmaps: sharp when shrunk, cheaper than cubic.
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallback,
            );
    if (borderRadius == BorderRadius.zero) return image;
    return ClipRRect(borderRadius: borderRadius, child: image);
  }
}

/// A white date block: day number large, month under it.
class CampusDateBlock extends StatelessWidget {
  const CampusDateBlock({super.key, required this.start});

  final DateTime start;

  @override
  Widget build(BuildContext context) {
    final local = start.toLocal();
    return Container(
      width: 50,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(16)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${local.day}', style: campusHeading(20, CampusPalette.ink, height: 1)),
          const SizedBox(height: 2),
          Text(
            _months[local.month - 1],
            style: MeetifyyFonts.interStyle(size: 10, weight: FontWeight.w800, letterSpacingEm: 0.06, color: CampusPalette.ink),
          ),
        ],
      ),
    );
  }
}

/// "SAT · 6:30 PM" for an event's start.
String campusEventWhen(DateTime start) {
  final l = start.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  final m = l.minute.toString().padLeft(2, '0');
  return '${_weekdays[l.weekday - 1]} · $h:$m ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// The poster card of the hub's "Up next" row: the poster fills the card,
/// the date sits on it, the title rests on a dark fade at the bottom.
class CampusEventCard extends StatelessWidget {
  const CampusEventCard({
    super.key,
    required this.event,
    this.width = 220,
    this.canManage = false,
    required this.onTap,
    this.onEdit,
    this.onDelete,
    this.ended = false,
  });

  /// A past event: marked with an "Ended" tag. The poster is never dimmed:
  /// a faded card lets the page show through it as a haze.
  final bool ended;

  /// Width ÷ height of every event poster: the create-event form's 4:5 frame.
  static const double aspect = 4 / 5;

  final CampusEvent event;
  final double width;
  final bool canManage;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final isDraft = event.status == CampusEventStatus.draft;
    // The fade, date and title over the poster.
    final details = Stack(
      fit: StackFit.expand,
      children: [
        // A light fade, only as tall and dark as the title needs.
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.6, 1],
              colors: [Color(0x00000000), Color(0x99000000)],
            ),
          ),
        ),
        Positioned(top: 10, left: 10, child: CampusDateBlock(start: event.startTime)),
        Positioned(
          left: 14,
          right: 14,
          bottom: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                event.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: campusHeading(18, const Color(0xFFFFFFFF), height: 1.15),
              ),
              const SizedBox(height: 4),
              Text(
                event.hostedBy.isNotEmpty ? event.hostedBy : campusEventWhen(event.startTime),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w500, color: const Color(0xCCFFFFFF)),
              ),
            ],
          ),
        ),
      ],
    );
    return Pressable(
      onTap: onTap,
      pressedScale: 0.97,
      semanticLabel: event.title,
      child: SizedBox(
        width: width,
        child: AspectRatio(
          aspectRatio: aspect,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CampusEventPoster(event: event, borderRadius: BorderRadius.circular(24)),
                details,
                if (ended && !isDraft && !canManage)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: const Color(0xCC111111), borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        'ENDED',
                        style: MeetifyyFonts.interStyle(size: 10.5, weight: FontWeight.w800, letterSpacingEm: 0.06, color: const Color(0xFFFFFFFF)),
                      ),
                    ),
                  ),
                if (isDraft || canManage)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: CampusEventManageRow(isDraft: isDraft, onEdit: canManage ? onEdit : null, onDelete: canManage ? onDelete : null),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Draft tag and the rep's edit/delete circles, shown over a poster.
class CampusEventManageRow extends StatelessWidget {
  const CampusEventManageRow({super.key, required this.isDraft, this.onEdit, this.onDelete});

  final bool isDraft;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDraft)
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: CampusPalette.yellow, borderRadius: BorderRadius.circular(999)),
            child: Text(
              'DRAFT',
              style: MeetifyyFonts.interStyle(size: 10.5, weight: FontWeight.w800, letterSpacingEm: 0.06, color: CampusPalette.ink),
            ),
          ),
        if (onEdit != null) ...[
          const SizedBox(width: 6),
          CampusCircleButton(
            icon: MeetifyyIcons.pencil,
            semanticLabel: 'Edit event',
            size: 30,
            fill: const Color(0xE6FFFFFF),
            iconColor: CampusPalette.ink,
            onTap: onEdit,
          ),
        ],
        if (onDelete != null) ...[
          const SizedBox(width: 6),
          CampusCircleButton(
            icon: MeetifyyIcons.trash2,
            semanticLabel: 'Delete event',
            size: 30,
            fill: const Color(0xFFE5484D),
            iconColor: const Color(0xFFFFFFFF),
            onTap: onDelete,
          ),
        ],
      ],
    );
  }
}

/// One event as a list row (the Events page): poster thumbnail, when,
/// title, host and venue.
class CampusEventTile extends StatelessWidget {
  const CampusEventTile({
    super.key,
    required this.event,
    this.canManage = false,
    required this.onTap,
    this.onEdit,
    this.onDelete,
    this.dimmed = false,
  });

  final CampusEvent event;
  final bool canManage;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  /// Past events read quieter.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDraft = event.status == CampusEventStatus.draft;
    final venue = event.venue;
    final localStart = event.startTime.toLocal();
    final timeStr = campusEventWhen(event.startTime).split(' · ').last;
    final dateLabel = '${_weekdaysTitle[localStart.weekday - 1]}, ${localStart.day} ${_monthsTitle[localStart.month - 1]} · $timeStr';
    final accentText = dimmed
        ? colors.textMuted
        : (colors.isDark ? const Color(0xFFFF8A8E) : CampusPalette.crimson);
    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      semanticLabel: event.title,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: CampusPalette.card(colors),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: colors.isDark ? const Color(0x14FFFFFF) : const Color(0x0D0F172A),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 112,
              height: 140,
              child: CampusEventPoster(
                event: event,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          event.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: campusHeading(20, colors.textMain, height: 1.15),
                        ),
                      ),
                      if (isDraft || canManage) ...[
                        const SizedBox(width: 8),
                        CampusEventManageRow(
                          isDraft: isDraft,
                          onEdit: canManage ? onEdit : null,
                          onDelete: canManage ? onDelete : null,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: dimmed
                          ? CampusPalette.control(colors)
                          : CampusPalette.crimson.withValues(alpha: colors.isDark ? 0.24 : 0.11),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MeetifyyIcon(MeetifyyIcons.calendar, size: 12.5, color: accentText),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            dateLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 12,
                              weight: FontWeight.w700,
                              color: accentText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (event.hostedBy.isNotEmpty || (venue != null && venue.isNotEmpty))
                    const SizedBox(height: 10),
                  if (event.hostedBy.isNotEmpty)
                    Row(
                      children: [
                        MeetifyyIcon(MeetifyyIcons.users, size: 13.5, color: colors.textMuted),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            event.hostedBy,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (venue != null && venue.isNotEmpty) ...[
                    if (event.hostedBy.isNotEmpty) const SizedBox(height: 5),
                    Row(
                      children: [
                        MeetifyyIcon(MeetifyyIcons.mapPin, size: 13.5, color: colors.textMuted),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            venue,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ],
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
