import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../campus/campus.dart';
import '../../instant_match/instant_match.dart';

/// A Home-harmonised Crew action tile: floating glass surface with a soft
/// corner tint, 3D icon, title, and short subtitle.
class CrewTile extends StatelessWidget {
  const CrewTile({
    super.key,
    required this.color,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.semanticLabel,
  });

  final Color color;
  final Campus3DKind icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.97,
      semanticLabel: semanticLabel ?? title,
      // No child clip: the tint draws its own rounded shape and nothing in
      // the tile overflows.
      child: FloatingGlassCard(
        clipChild: false,
        child: CustomPaint(
          painter: CampusTileTintPainter(color: color, isDark: colors.isDark),
          child: Container(
          constraints: const BoxConstraints(minHeight: 126),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.postCard),
            border: Border.all(
              // Neutral hairline, as on the app's other cards.
              color: colors.isDark ? const Color(0x1AFFFFFF) : const Color(0x1F000000),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Same as Campus's tiles: no arrow.
              Campus3DIcon(icon, size: 52),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(title, maxLines: 1, style: campusHeading(17, colors.textMain)),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w500, color: colors.textMuted),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

/// Opens the create-activity page. Taps within 700 ms of the last are ignored
/// (a double tap must not open the page twice).
class CreateActivityCard extends StatefulWidget {
  const CreateActivityCard({super.key, required this.onCreateTap});

  final VoidCallback onCreateTap;

  @override
  State<CreateActivityCard> createState() => _CreateActivityCardState();
}

class _CreateActivityCardState extends State<CreateActivityCard> {
  DateTime? _lastTap;

  void _handleTap() {
    final now = DateTime.now();
    if (_lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 700)) return;
    _lastTap = now;
    widget.onCreateTap();
  }

  @override
  Widget build(BuildContext context) => CrewTile(
        color: CampusPalette.yellow,
        icon: Campus3DKind.bolt,
        title: 'Create',
        subtitle: 'Plan an activity',
        semanticLabel: 'Create Activity',
        onTap: _handleTap,
      );
}

/// Instant Match as a Crew tile: opens the match sheet; the line under the
/// title follows the match state.
class InstantMatchTile extends ConsumerWidget {
  const InstantMatchTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(instantMatchProvider.select((s) => s.buttonState));
    final line = switch (state) {
      InstantMatchButtonState.searching => 'Searching…',
      InstantMatchButtonState.matched => 'Open your match',
      _ => 'Meet someone now',
    };
    return CrewTile(
      color: CampusPalette.violet,
      icon: Campus3DKind.match,
      title: 'Instant Match',
      subtitle: line,
      semanticLabel: 'Instant Match. Get paired with someone free right now.',
      onTap: () {
        if (!ref.read(onlineProvider)) {
          ref.read(toastsProvider).notice(offlineMessage);
          return;
        }
        ref.read(instantMatchProvider.notifier).openSheet();
      },
    );
  }
}
