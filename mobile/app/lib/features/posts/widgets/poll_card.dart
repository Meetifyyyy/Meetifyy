import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Computes integer percentages for poll [options] using the Largest Remainder
/// Method so the rounded percentages always sum to 100 (`features/posts/utils/pollView.js`).
List<int> computePollPercentages(List<PollOption> options, int totalVotes) =>
    PostPoll.computePercentages([for (final o in options) o.votes]);

/// Interactive poll card (`features/posts/components/PollCard.jsx` + `.module.css`).
///
/// Dimensions follow the 0.97-scaled reference measurements in
/// `mobile/docs/reference/home-and-posts.md`:
/// - Container: `padding: 13.58 px`, `borderRadius: 15.52 px`, `bgSoft`, `borderLight`
/// - Option rows: `minHeight: 42.68 px`, `borderRadius: 11.64 px`, `gap: 7.76 px`
/// - Footer: `"N votes · Choose one to see results"` / `"N votes · You voted"`.
class PollCard extends StatelessWidget {
  const PollCard({
    super.key,
    required this.poll,
    required this.onVote,
    this.viewerId,
    this.disabled = false,
  });

  final PostPoll poll;
  final ValueChanged<String> onVote;
  final String? viewerId;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final votedIdx = poll.votedIndexFor(viewerId);
    final hasVoted = votedIdx >= 0;
    final totalVotes = math.max(
      poll.totalVotes,
      poll.options.fold<int>(0, (sum, o) => sum + o.votes),
    );
    final percentages = poll.percentages;
    final maxVotes = poll.options.isEmpty
        ? 0
        : poll.options.map((o) => o.votes).reduce(math.max);

    final voteLabel = totalVotes == 1 ? '1 vote' : '$totalVotes votes';
    final footerStatus = hasVoted ? 'You voted' : 'Choose one to see results';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(15.52),
        border: Border.all(color: colors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13.58),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < poll.options.length; i++) ...[
              if (i > 0) const SizedBox(height: 7.76),
              _PollOptionRow(
                option: poll.options[i],
                percentage: i < percentages.length ? percentages[i] : 0,
                hasVoted: hasVoted,
                isUserChoice: votedIdx == i,
                isLeader: hasVoted && maxVotes > 0 && poll.options[i].votes == maxVotes,
                disabled: disabled || hasVoted,
                onTap: () => onVote(poll.options[i].id),
              ),
            ],
            const SizedBox(height: 9.7),
            Text(
              '$voteLabel · $footerStatus',
              style: MeetifyyFonts.interStyle(
                size: 12.61,
                weight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PollOptionRow extends StatelessWidget {
  const _PollOptionRow({
    required this.option,
    required this.percentage,
    required this.hasVoted,
    required this.isUserChoice,
    required this.isLeader,
    required this.disabled,
    required this.onTap,
  });

  final PollOption option;
  final int percentage;
  final bool hasVoted;
  final bool isUserChoice;
  final bool isLeader;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = colors.isDark;
    final borderRadius = BorderRadius.circular(11.64);
    final borderColor = (hasVoted && isUserChoice)
        ? (isDark
            ? const Color.fromRGBO(96, 165, 250, 0.45)
            : const Color.fromRGBO(37, 99, 235, 0.38))
        : colors.border;

    final fillColor = (isUserChoice || isLeader)
        ? (isDark
            ? const Color.fromRGBO(59, 130, 246, 0.24)
            : const Color.fromRGBO(37, 99, 235, 0.13))
        : (isDark
            ? const Color.fromRGBO(255, 255, 255, 0.07)
            : const Color.fromRGBO(15, 23, 42, 0.06));

    final row = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor),
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 42.68),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (hasVoted)
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(
                      begin: 0,
                      end: (percentage / 100.0).clamp(0.0, 1.0),
                    ),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 360),
                    curve: const Cubic(0.22, 1, 0.36, 1),
                    builder: (context, factor, _) {
                      return FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: factor,
                        child: ColoredBox(color: fillColor),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 13.58, vertical: 10),
                child: Row(
                  children: [
                    if (!hasVoted) ...[
                      Container(
                        width: 15.52,
                        height: 15.52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.borderDark, width: 1.5),
                        ),
                      ),
                      const SizedBox(width: 9.7),
                    ] else if (isUserChoice) ...[
                      Container(
                        width: 17.46,
                        height: 17.46,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: const MeetifyyIcon(
                          MeetifyyIcons.check,
                          size: 11.5,
                          strokeWidth: 2.4,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                      const SizedBox(width: 8.73),
                    ],
                    Expanded(
                      child: Text(
                        option.text,
                        style: MeetifyyFonts.interStyle(
                          size: 14.06,
                          weight: (hasVoted && (isUserChoice || isLeader))
                              ? FontWeight.w600
                              : FontWeight.w500,
                          height: 1.35,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    if (hasVoted) ...[
                      const SizedBox(width: 8),
                      Text(
                        '$percentage%',
                        style: MeetifyyFonts.interStyle(
                          size: 13.09,
                          weight: (isUserChoice || isLeader)
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: (isUserChoice || isLeader)
                              ? (isDark ? const Color(0xFF60A5FA) : colors.primary)
                              : colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (disabled) return row;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.99,
      semanticLabel: 'Vote for ${option.text}',
      child: row,
    );
  }
}
