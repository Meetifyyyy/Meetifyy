import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Verified campus representative badge (`CollegeRepresentativeBadge.jsx`).
///
/// Renders an 18 px (scaled by 0.97 on post cards to 17.46 px) blue-violet
/// verified emblem next to the author's name. Tapping opens a compact glass
/// popover identifying the representative's college.
class CollegeRepresentativeBadge extends StatelessWidget {
  const CollegeRepresentativeBadge({
    super.key,
    this.collegeName,
    this.size = 17.46,
  });

  final String? collegeName;
  final double size;

  String get _title {
    final trimmed = collegeName?.trim() ?? '';
    return trimmed.isEmpty ? 'Campus Representative' : '$trimmed Representative';
  }

  void _showPopover(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final colors = context.colors;
    unawaited(
      showPopoverMenu(
        context: context,
        anchor: anchor,
        align: PopoverMenuAlign.start,
        size: PopoverMenuSize.lg,
        semanticLabel: _title,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _BadgeEmblem(size: 20),
                const SizedBox(width: 9),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title,
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          weight: FontWeight.w600,
                          height: 1.25,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Verified campus representative',
                        style: MeetifyyFonts.interStyle(
                          size: 11.5,
                          height: 1.3,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$_title, Verified campus representative',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showPopover(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: _BadgeEmblem(size: size),
        ),
      ),
    );
  }
}

class _BadgeEmblem extends StatelessWidget {
  const _BadgeEmblem({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2563EB), Color(0xFF7C3AED)],
        ),
      ),
      alignment: Alignment.center,
      child: MeetifyyIcon(
        MeetifyyIcons.graduationCap,
        size: size * 0.62,
        strokeWidth: 2,
        color: const Color(0xFFFFFFFF),
      ),
    );
  }
}
