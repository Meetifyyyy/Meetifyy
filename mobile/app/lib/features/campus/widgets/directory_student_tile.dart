import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/academics/academic_catalog.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../../shared/widgets/user_avatar.dart';
import 'campus_style.dart';

/// What a student tile's name and subtitle lines grow by at the person's font
/// size, added to the tile's 1.0x height so the lines are never clipped (D-099).
double directoryTileTextGrowth(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return MeetifyyFonts.scaledLine(scaler, size: 13.5, height: 1.2) - 13.5 * 1.2 +
      MeetifyyFonts.scaledLine(scaler, size: 11.5, height: 1.25) - 11.5 * 1.25 +
      MeetifyyFonts.scaledLine(scaler, size: 10.5, height: 1.2) - 10.5 * 1.2;
}

/// One student in the directory's grid.
class DirectoryStudentTile extends StatelessWidget {
  const DirectoryStudentTile({
    super.key,
    required this.user,
    required this.courses,
    required this.onTap,
    this.isSelf = false,
  });

  final DirectoryUser user;
  final List<Course> courses;
  final VoidCallback? onTap;

  /// Your own card, drawn in the Campus crimson.
  final bool isSelf;

  String _subtitle() {
    if (user.blocked) return 'Unavailable';
    final courseName = user.course != null && user.course!.isNotEmpty
        ? (findCourse(courses, user.course!)?.name ?? user.course!)
        : null;
    return courseName != null && courseName.isNotEmpty ? courseName : 'Campus Member';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fg = colors.textMain;
    final muted = colors.textMuted;
    final chipBg = isSelf ? CampusPalette.accentSoft(colors) : CampusPalette.control(colors);
    final chipFg = isSelf ? CampusPalette.accent(colors) : fg;
    final baseName = user.displayName ?? user.username ?? 'Student';

    final content = Opacity(
      opacity: user.blocked ? 0.55 : 1.0,
      child: FloatingGlassCard(
        radius: 20,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
          decoration: isSelf
              ? BoxDecoration(
                  color: CampusPalette.accent(colors).withValues(alpha: colors.isDark ? 0.14 : 0.07),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: CampusPalette.accent(colors).withValues(alpha: colors.isDark ? 0.45 : 0.35),
                    width: 1.2,
                  ),
                )
              : null,
          child: Column(
            children: [
              _RepAvatar(
                isRep: user.isCampusRep,
                collegeName: user.collegeName,
                child: Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    color: isSelf
                        ? CampusPalette.accent(colors).withValues(alpha: 0.75)
                        : CampusPalette.control(colors),
                    shape: BoxShape.circle,
                  ),
                  child: UserAvatar(avatar: user.avatar, size: 58, name: baseName, thumbnail: true),
                ),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      baseName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textWidthBasis: TextWidthBasis.longestLine,
                      style: MeetifyyFonts.interStyle(size: 13.5, weight: FontWeight.w700, height: 1.2, color: fg),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                _subtitle(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 11.5, height: 1.25, color: muted),
              ),
              const SizedBox(height: 6),
              // Always one line tall, so every card's rows line up.
              Opacity(
                opacity: user.passingYear != null && !user.blocked ? 1 : 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(color: chipBg, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    user.passingYear != null ? '${user.passingYear}' : '—',
                    style: MeetifyyFonts.interStyle(size: 10.5, weight: FontWeight.w700, height: 1.2, color: chipFg),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (onTap == null) return content;
    return Pressable(onTap: onTap, pressedScale: 0.96, semanticLabel: user.shownName, child: content);
  }
}

/// The avatar with the campus rep badge on its bottom-right. A round notch
/// is cut out of the avatar (and its ring) around the badge, so the card's
/// own colour shows through the gap on any card, the crimson one included.
class _RepAvatar extends StatelessWidget {
  const _RepAvatar({required this.isRep, required this.collegeName, required this.child});

  final bool isRep;
  final String? collegeName;
  final Widget child;

  /// The avatar with its ring (58 + 2 × 2.5).
  static const double _size = 63;
  static const double _badge = 26;

  /// The badge's centre, and the notch around it (the badge plus a 3 px gap).
  static const Offset _centre = Offset(_size - 11, _size - 11);
  static const double _notch = _badge / 2 + 3;

  @override
  Widget build(BuildContext context) {
    if (!isRep) return child;
    return SizedBox.square(
      dimension: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipPath(clipper: const _NotchClipper(_centre, _notch), child: child),
          Positioned(
            left: _centre.dx - _badge / 2,
            top: _centre.dy - _badge / 2,
            child: CollegeRepresentativeBadge(collegeName: collegeName, size: _badge, inline: false, lift: false),
          ),
        ],
      ),
    );
  }
}

/// A circle with a round bite taken out at [centre].
class _NotchClipper extends CustomClipper<Path> {
  const _NotchClipper(this.centre, this.radius);

  final Offset centre;
  final double radius;

  @override
  Path getClip(Size size) => Path.combine(
        PathOperation.difference,
        Path()..addOval(Offset.zero & size),
        Path()..addOval(Rect.fromCircle(center: centre, radius: radius)),
      );

  @override
  bool shouldReclip(_NotchClipper old) => old.centre != centre || old.radius != radius;
}
