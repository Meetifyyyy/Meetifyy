import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/confession_rules.dart';
import '../sheets/reaction_counts_sheet.dart';
import 'rolling_count.dart';

/// Reacting to a confession (`ConfessionReactions.jsx`).
///
/// Two states:
/// - Total count == 0: `"React"` pill button opening an anchored 5-emoji
///   `OverlayPortal` popover (`❤️ 😂 😢 😮 🤝`).
/// - Total count > 0: stable-order Summary Pill keeping existing emoji
///   positions intact while live counts update, plus `RollingCount(total)`.
///   Tapping opens [showReactionCountsSheet].
class ConfessionReactions extends StatefulWidget {
  const ConfessionReactions({
    super.key,
    required this.confession,
    required this.onReact,
  });

  final Confession confession;
  final ValueChanged<ConfessionReactionKey?> onReact;

  @override
  State<ConfessionReactions> createState() => _ConfessionReactionsState();
}

class _ConfessionReactionsState extends State<ConfessionReactions>
    with SingleTickerProviderStateMixin {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final GlobalKey _triggerKey = GlobalKey();
  late final AnimationController _popoverAnim;

  bool _openBelow = false;
  late List<ConfessionReactionKey> _stableOrder;

  @override
  void initState() {
    super.initState();
    _popoverAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _stableOrder = _initialOrder(widget.confession.reactions);
  }

  @override
  void didUpdateWidget(ConfessionReactions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.confession.id != widget.confession.id) {
      _stableOrder = _initialOrder(widget.confession.reactions);
      _closePicker();
      return;
    }
    _syncStableOrder(widget.confession.reactions);
    if (widget.confession.reactions.total > 0 && _portal.isShowing) {
      _closePicker();
    }
  }

  @override
  void dispose() {
    _popoverAnim.dispose();
    super.dispose();
  }

  List<ConfessionReactionKey> _initialOrder(ConfessionReactionCounts counts) {
    final present = [
      for (final k in ConfessionReactionKey.values)
        if (counts.countFor(k) > 0) k,
    ]..sort((a, b) => counts.countFor(b) - counts.countFor(a));
    return present;
  }

  void _syncStableOrder(ConfessionReactionCounts counts) {
    final next = [
      for (final k in _stableOrder)
        if (counts.countFor(k) > 0) k,
    ];
    final held = next.toSet();
    final added = [
      for (final k in ConfessionReactionKey.values)
        if (!held.contains(k) && counts.countFor(k) > 0) k,
    ]..sort((a, b) => counts.countFor(b) - counts.countFor(a));
    next.addAll(added);
    _stableOrder = next;
  }

  void _togglePicker() {
    if (_portal.isShowing) {
      _closePicker();
      return;
    }
    final box = _triggerKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final topY = box.localToGlobal(Offset.zero).dy;
      _openBelow = topY < 132;
    } else {
      _openBelow = false;
    }
    _portal.show();
    unawaited(_popoverAnim.forward(from: 0));
  }

  void _closePicker() {
    if (!_portal.isShowing) return;
    _portal.hide();
    _popoverAnim.value = 0;
  }

  void _chooseFromPicker(ConfessionReactionKey key) {
    unawaited(HapticFeedback.selectionClick());
    _closePicker();
    widget.onReact(widget.confession.myReaction == key ? null : key);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final counts = widget.confession.reactions;
    final total = counts.total;
    const brand = Color(confessionBrandHex);

    if (total > 0) {
      final present = _stableOrder;
      return Pressable(
        onTap: () => unawaited(
          showReactionCountsSheet(
            context: context,
            confession: widget.confession,
            onChooseAfterClose: (next) {
              unawaited(HapticFeedback.selectionClick());
              widget.onReact(next);
            },
          ),
        ),
        semanticLabel: '$total reactions. See all reactions',
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: widget.confession.myReaction != null
                ? brand.withValues(alpha: 0.12)
                : colors.bgSoft,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: widget.confession.myReaction != null
                  ? brand.withValues(alpha: 0.4)
                  : colors.borderLight,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < present.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                Text(
                  present[i].emoji,
                  style: const TextStyle(fontSize: 15.5, height: 1.0),
                ),
              ],
              const SizedBox(width: 6),
              RollingCount(
                value: total,
                style: MeetifyyFonts.interStyle(
                  size: 13.2,
                  weight: FontWeight.w700,
                  color: widget.confession.myReaction != null
                      ? brand
                      : colors.textMain,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (overlayCtx) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _closePicker,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              targetAnchor:
                  _openBelow ? Alignment.bottomLeft : Alignment.topLeft,
              followerAnchor:
                  _openBelow ? Alignment.topLeft : Alignment.bottomLeft,
              offset: Offset(0, _openBelow ? 8 : -8),
              child: AnimatedBuilder(
                animation: _popoverAnim,
                builder: (context, child) {
                  final scale = Curves.easeOutBack
                      .transform(_popoverAnim.value.clamp(0.0, 1.0));
                  return Transform.scale(
                    scale: 0.86 + 0.14 * scale,
                    alignment: _openBelow
                        ? Alignment.topLeft
                        : Alignment.bottomLeft,
                    child: Opacity(
                      opacity: _popoverAnim.value.clamp(0.0, 1.0),
                      child: child,
                    ),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colors.bgWhite,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colors.border),
                    boxShadow: const [
                      BoxShadow(
                        color: Color.fromRGBO(0, 0, 0, 0.16),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0;
                          i < ConfessionReactionKey.values.length;
                          i++)
                        _StaggeredEmojiOption(
                          kind: ConfessionReactionKey.values[i],
                          index: i,
                          progress: _popoverAnim,
                          onTap: () =>
                              _chooseFromPicker(ConfessionReactionKey.values[i]),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: CompositedTransformTarget(
        link: _link,
        child: Pressable(
          key: _triggerKey,
          onTap: _togglePicker,
          semanticLabel: 'React',
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: colors.borderLight),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MeetifyyIcon(
                  MeetifyyIcons.heart,
                  size: 14.5,
                  color: colors.textMuted,
                ),
                const SizedBox(width: 6),
                Text(
                  'React',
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
      ),
    );
  }
}

class _StaggeredEmojiOption extends StatelessWidget {
  const _StaggeredEmojiOption({
    required this.kind,
    required this.index,
    required this.progress,
    required this.onTap,
  });

  final ConfessionReactionKey kind;
  final int index;
  final Animation<double> progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: progress,
      builder: (context, child) {
        final start = (index * 0.1).clamp(0.0, 0.5);
        final local = ((progress.value - start) / (1.0 - start)).clamp(0.0, 1.0);
        final lift = (1.0 - Curves.easeOut.transform(local)) * 6.0;
        return Transform.translate(
          offset: Offset(0, lift),
          child: Opacity(opacity: local, child: child),
        );
      },
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.85,
        semanticLabel: kind.label,
        child: SizedBox(
          width: 38,
          height: 36,
          child: Center(
            child: Text(
              kind.emoji,
              style: const TextStyle(fontSize: 21, height: 1.0),
            ),
          ),
        ),
      ),
    );
  }
}
