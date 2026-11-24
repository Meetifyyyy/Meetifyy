import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/confession_rules.dart';
import 'confession_reactions.dart';
import 'handle_mark.dart';

/// One confession card (`ConfessionCard.jsx`).
class ConfessionCard extends StatefulWidget {
  const ConfessionCard({
    super.key,
    required this.confession,
    required this.onReact,
    required this.onShare,
    required this.onReport,
    required this.onDelete,
    this.highlight = false,
  });

  final Confession confession;
  final ValueChanged<ConfessionReactionKey?> onReact;
  final VoidCallback onShare;
  final VoidCallback onReport;
  final VoidCallback onDelete;
  final bool highlight;

  @override
  State<ConfessionCard> createState() => _ConfessionCardState();
}

class _ConfessionCardState extends State<ConfessionCard> {
  final GlobalKey _moreKey = GlobalKey();
  bool _expanded = false;

  Future<void> _openMoreMenu() async {
    final box = _moreKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    await showPopoverMenu(
      context: context,
      anchor: anchor,
      align: PopoverMenuAlign.end,
      size: PopoverMenuSize.sm,
      semanticLabel: 'Confession options',
      children: [
        if (widget.confession.isMine)
          PopoverMenuItem(
            icon: MeetifyyIcons.trash2,
            label: 'Delete',
            danger: true,
            onSelected: widget.onDelete,
          )
        else
          PopoverMenuItem(
            icon: MeetifyyIcons.flag,
            label: 'Report',
            danger: true,
            onSelected: widget.onReport,
          ),
      ],
    );
  }

  TextStyle _bodyStyle(MeetifyyColors colors, ConfessionTextSize sizeBucket) =>
      switch (sizeBucket) {
        ConfessionTextSize.xl => MeetifyyFonts.interStyle(
            size: 19.2,
            weight: FontWeight.w500,
            height: 1.4,
            color: colors.textMain,
          ),
        ConfessionTextSize.lg => MeetifyyFonts.interStyle(
            size: 16.8,
            weight: FontWeight.w400,
            height: 1.48,
            color: colors.textMain,
          ),
        ConfessionTextSize.md => MeetifyyFonts.interStyle(
            size: 15.5,
            weight: FontWeight.w400,
            height: 1.52,
            color: colors.textMain,
          ),
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final confession = widget.confession;
    final sizeBucket = confessionTextSizeOf(confession.content);
    final bodyStyle = _bodyStyle(colors, sizeBucket);
    const brand = Color(confessionBrandHex);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: widget.highlight
              ? brand.withValues(alpha: 0.65)
              : colors.borderLight,
          width: widget.highlight ? 1.5 : 1,
        ),
        boxShadow: colors.isDark
            ? null
            : const [
                BoxShadow(
                  color: Color.fromRGBO(15, 23, 42, 0.04),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
                BoxShadow(
                  color: Color.fromRGBO(15, 23, 42, 0.08),
                  blurRadius: 24,
                  spreadRadius: -16,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: HandleMark(40) + @handle + timeAgo + ⋮ menu.
          Row(
            children: [
              HandleMark(handle: confession.handle, size: 40),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '@${confession.handle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.2,
                        weight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      formatConfessionTimeAgo(confession.createdAt),
                      style: MeetifyyFonts.interStyle(
                        size: 12.2,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Pressable(
                key: _moreKey,
                onTap: () => unawaited(_openMoreMenu()),
                semanticLabel: 'More options',
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: MeetifyyIcon(
                    MeetifyyIcons.moreHorizontal,
                    size: 18,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Body with real maxLines == 8 overflow measurement for `Read more`.
          LayoutBuilder(
            builder: (context, constraints) {
              var overflows = false;
              if (!_expanded && sizeBucket == ConfessionTextSize.md) {
                final tp = TextPainter(
                  text: TextSpan(text: confession.content, style: bodyStyle),
                  maxLines: 8,
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout(maxWidth: constraints.maxWidth);
                overflows = tp.didExceedMaxLines;
                tp.dispose();
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    confession.content,
                    maxLines:
                        (!_expanded && sizeBucket == ConfessionTextSize.md)
                            ? 8
                            : null,
                    overflow:
                        (!_expanded && sizeBucket == ConfessionTextSize.md)
                            ? TextOverflow.ellipsis
                            : null,
                    style: bodyStyle,
                  ),
                  if (overflows && !_expanded) ...[
                    const SizedBox(height: 4),
                    Pressable(
                      onTap: () => setState(() => _expanded = true),
                      semanticLabel: 'Read more',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'Read more',
                          style: MeetifyyFonts.interStyle(
                            size: 13.5,
                            weight: FontWeight.w600,
                            color: brand,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 14),

          // Footer: Reactions pill/summary on left + paper-plane Share on right.
          Row(
            children: [
              ConfessionReactions(
                confession: confession,
                onReact: widget.onReact,
              ),
              const Spacer(),
              Pressable(
                onTap: widget.onShare,
                semanticLabel: 'Share confession',
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colors.borderLight),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MeetifyyIcon(
                        MeetifyyIcons.send,
                        size: 14,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Share',
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          weight: FontWeight.w600,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
