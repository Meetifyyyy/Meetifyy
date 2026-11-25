import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/connectivity.dart';
import '../application/instant_match_controller.dart';
import 'art/campus_map.dart';
import 'art/im_icons.dart';

/// Instant Match entry card rendered on `/crew` for verified users
/// (`InstantMatchCard.jsx`).
class InstantMatchCard extends ConsumerWidget {
  const InstantMatchCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final im = ref.watch(instantMatchProvider);
    final ctaLabel = switch (im.buttonState) {
      InstantMatchButtonState.searching => 'Searching…',
      InstantMatchButtonState.matched => 'Open match',
      _ => 'Match me',
    };

    return Pressable(
      onTap: () {
        if (!ref.read(onlineProvider)) {
          ref.read(toastsProvider).notice(offlineMessage);
          return;
        }
        ref.read(instantMatchProvider.notifier).openSheet();
      },
      pressedScale: 0.99,
      semanticLabel: 'Instant Match. Get paired with someone free right now.',
      child: Container(
        constraints: const BoxConstraints(minHeight: 76),
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.border),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(15, 23, 42, 0.04),
              blurRadius: 10,
              offset: Offset(0, 2),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // The campus map on the right 46%, full height, at 0.85, fading
            // in over its first 60% (InstantMatchCard.module.css `.scene`).
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.46,
                    heightFactor: 1,
                    child: Opacity(
                      opacity: 0.85,
                      child: ShaderMask(
                        shaderCallback: (bounds) => const LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            Color(0x00000000),
                            Color(0xFF000000),
                          ],
                          stops: [0.0, 0.6],
                        ).createShader(bounds),
                        blendMode: BlendMode.dstIn,
                        child: LayoutBuilder(
                          builder: (context, box) => CampusMapScene(
                            mode: CampusMapSceneMode.meet,
                            height: box.maxHeight,
                            borderRadius: 0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(
                        alpha: colors.isDark ? 0.18 : 0.09,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: MatchMark(size: 22, color: colors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Instant Match',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 15.5,
                            weight: FontWeight.w700,
                            letterSpacingEm: -0.01,
                            color: colors.textMain,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Get paired with someone free right now.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 12.8,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          ctaLabel,
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const MeetifyyIcon(
                          MeetifyyIcons.arrowRight,
                          size: 14,
                          color: Color(0xFFFFFFFF),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
