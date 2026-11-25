import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// An empty Campus section (`.emptyState` in CampusEvents.module.css): its
/// message, under an optional emoji, centred in a dashed 20 px box. Used by
/// the event sections and Campus's activities.
class CampusEmptyState extends StatelessWidget {
  const CampusEmptyState({super.key, required this.text, this.emoji});

  final String text;

  /// The section's emoji (1.6rem), shown above the message.
  final String? emoji;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final border = CssDashedBorder(
      color: colors.border,
      radius: Radii.xl,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final inset = border.drawnWidth;
    return CustomPaint(
      painter: border,
      child: Padding(
        // padding: 2rem 1rem, inside the border.
        padding: EdgeInsets.symmetric(vertical: 32 + inset, horizontal: 16 + inset),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (emoji != null) ...[
                Text(emoji!, style: MeetifyyFonts.interStyle(size: 25.6)),
                const SizedBox(height: 8),
              ],
              Text(
                text,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 14.08, color: colors.textLight),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
