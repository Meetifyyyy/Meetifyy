import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/confessions_controller.dart';
import '../domain/confession_rules.dart';
import '../widgets/rolling_count.dart';

/// Opens the confession reaction breakdown sheet (`ReactionCountsModal.jsx`).
///
/// Captures the descending reaction-kind order ONCE on open so live updates
/// never move tiles under a finger, and applies any chosen reaction AFTER the
/// 240 ms close transition completes so the summary pill animates in view.
Future<void> showReactionCountsSheet({
  required BuildContext context,
  required Confession confession,
  required ValueChanged<ConfessionReactionKey?> onChooseAfterClose,
}) async {
  final frozenOrder = List<ConfessionReactionKey>.of(
    ConfessionReactionKey.values,
  )..sort(
      (a, b) =>
          confession.reactions.countFor(b) - confession.reactions.countFor(a),
    );

  final picked = await showDragSheet<({ConfessionReactionKey? next})?>(
    context: context,
    semanticLabel: 'Reactions',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(18, 16, 18, 0),
      bottomPadding: 22,
    ),
    builder: (sheetCtx) => _ReactionCountsSheetBody(
      confessionId: confession.id,
      initialConfession: confession,
      order: frozenOrder,
    ),
  );
  if (picked != null) {
    onChooseAfterClose(picked.next);
  }
}

class _ReactionCountsSheetBody extends ConsumerWidget {
  const _ReactionCountsSheetBody({
    required this.confessionId,
    required this.initialConfession,
    required this.order,
  });

  final String confessionId;
  final Confession initialConfession;
  final List<ConfessionReactionKey> order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final state = ref.watch(confessionsProvider);
    Confession live = initialConfession;
    if (state.focused?.id == confessionId) {
      live = state.focused!;
    } else {
      for (final item in state.items) {
        if (item.id == confessionId) {
          live = item;
          break;
        }
      }
    }

    final total = live.reactions.total;
    final noun = total == 1 ? 'reaction' : 'reactions';
    const brand = Color(confessionBrandHex);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Reactions',
              style: MeetifyyFonts.interStyle(
                size: 18,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(width: 10),
            RollingCount(
              value: total,
              style: MeetifyyFonts.interStyle(
                size: 13.5,
                weight: FontWeight.w600,
                color: colors.textMuted,
              ),
            ),
            Text(
              ' $noun',
              style: MeetifyyFonts.interStyle(
                size: 13.5,
                color: colors.textMuted,
              ),
            ),
            const Spacer(),
            Pressable(
              onTap: () => DragSheet.of(context).close(null),
              semanticLabel: 'Close',
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(
                  MeetifyyIcons.x,
                  size: 16,
                  color: colors.textLight,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            for (var i = 0; i < order.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: Builder(
                  builder: (context) {
                    final kind = order[i];
                    final count = live.reactions.countFor(kind);
                    final isMine = live.myReaction == kind;
                    return Pressable(
                      onTap: () => DragSheet.of(context).close(
                        (next: isMine ? null : kind),
                      ),
                      semanticLabel:
                          '${kind.label}, $count. ${isMine ? 'Remove your reaction' : 'React with this'}',
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          color: isMine
                              ? brand.withValues(alpha: 0.14)
                              : colors.bgSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isMine ? brand : colors.borderLight,
                            width: isMine ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Opacity(
                              opacity: count == 0 && !isMine ? 0.55 : 1.0,
                              child: Text(
                                kind.emoji,
                                style: const TextStyle(fontSize: 22),
                              ),
                            ),
                            const SizedBox(height: 5),
                            RollingCount(
                              value: count,
                              style: MeetifyyFonts.interStyle(
                                size: 13.5,
                                weight: FontWeight.w700,
                                color: isMine ? brand : colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              kind.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 10.5,
                                weight: FontWeight.w500,
                                color: isMine ? brand : colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
