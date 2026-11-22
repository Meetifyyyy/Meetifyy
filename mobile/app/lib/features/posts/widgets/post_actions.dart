import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Post action bar (`features/posts/components/PostActions.jsx` + `Post.module.css`).
///
/// Wrapped in [FadeEarly] (`D-046`) so when `/post/:id` closes with
/// [PageEffect.centre], the glass action pills dissolve by 35% of the close
/// motion instead of ghosting over the card beneath.
class PostActions extends StatefulWidget {
  const PostActions({
    super.key,
    required this.isLiked,
    required this.likesCount,
    required this.commentsCount,
    required this.onLike,
    required this.onComment,
    required this.onShare,
    this.disabled = false,
  });

  final bool isLiked;
  final int likesCount;
  final int commentsCount;
  final VoidCallback onLike;
  final VoidCallback onComment;
  final VoidCallback onShare;
  final bool disabled;

  /// Thumb-up SVG path from `PostActions.jsx`.
  static const IconPathData thumbUpOutline = IconPathData(
    name: 'thumbUpOutline',
    viewBox: Rect.fromLTWH(0, 0, 24, 24),
    defaultStrokeWidth: 1.75,
    elements: [
      IconElement(
        d: 'M7 10v12',
        stroke: IconPaint.current,
        strokeWidth: 1.75,
        inheritsStrokeWidth: true,
        cap: StrokeCap.round,
        join: StrokeJoin.round,
      ),
      IconElement(
        d: 'M15 5.88 14 10h5.83a2 2 0 0 1 1.92 2.56l-2.33 8A2 2 0 0 1 17.5 22H4a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2h2.76a2 2 0 0 0 1.79-1.11L12 2a3.13 3.13 0 0 1 3 3.88Z',
        stroke: IconPaint.current,
        strokeWidth: 1.75,
        inheritsStrokeWidth: true,
        cap: StrokeCap.round,
        join: StrokeJoin.round,
      ),
    ],
  );

  static const IconPathData thumbUpSolid = IconPathData(
    name: 'thumbUpSolid',
    viewBox: Rect.fromLTWH(0, 0, 24, 24),
    defaultStrokeWidth: 1.75,
    elements: [
      IconElement(
        d: 'M15 5.88 14 10h5.83a2 2 0 0 1 1.92 2.56l-2.33 8A2 2 0 0 1 17.5 22H7V10l5-8a3.13 3.13 0 0 1 3 3.88Z',
        fill: IconPaint.current,
        stroke: IconPaint.current,
        strokeWidth: 1.5,
      ),
      IconElement(
        d: 'M4 10h3v12H4a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2Z',
        fill: IconPaint.current,
        stroke: IconPaint.current,
        strokeWidth: 1.5,
      ),
    ],
  );

  /// Curved share arrow SVG from `PostActions.jsx`.
  static const IconPathData shareCurved = IconPathData(
    name: 'shareCurved',
    viewBox: Rect.fromLTWH(0, 0, 24, 24),
    defaultStrokeWidth: 1.85,
    elements: [
      IconElement(
        d: 'M14 5l7 7-7 7',
        stroke: IconPaint.current,
        strokeWidth: 1.85,
        inheritsStrokeWidth: true,
        cap: StrokeCap.round,
        join: StrokeJoin.round,
      ),
      IconElement(
        d: 'M21 12H11a8 8 0 0 0-8 8',
        stroke: IconPaint.current,
        strokeWidth: 1.85,
        inheritsStrokeWidth: true,
        cap: StrokeCap.round,
        join: StrokeJoin.round,
      ),
    ],
  );

  @override
  State<PostActions> createState() => _PostActionsState();
}

class _PostActionsState extends State<PostActions>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  @override
  void didUpdateWidget(covariant PostActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isLiked && widget.isLiked) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _pop.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  double get _thumbScale {
    final t = _pop.value;
    if (t <= 0 || t >= 1) return 1.0;
    if (t < 0.45) {
      return 1.0 + 0.26 * (t / 0.45);
    }
    return 1.26 - 0.26 * ((t - 0.45) / 0.55);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = colors.isDark;
    final activeLikeIcon =
        isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB);
    final activeLikeText =
        isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
    final activeLikeBg = isDark
        ? const Color.fromRGBO(37, 99, 235, 0.24)
        : const Color.fromRGBO(37, 99, 235, 0.12);
    final activeLikeBorder = isDark
        ? const Color.fromRGBO(59, 130, 246, 0.34)
        : const Color.fromRGBO(37, 99, 235, 0.18);
    final idleColor = colors.textMuted;

    return FadeEarly(
      child: SizedBox(
        height: 40.73,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              height: 40.73,
              child: GlassSurface(
                shape: GlassShape.pill,
                padding: const EdgeInsets.all(4.5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Pressable(
                      enabled: !widget.disabled,
                      onTap: widget.onLike,
                      pressedScale: 0.94,
                      semanticLabel:
                          widget.isLiked ? 'Unlike post' : 'Like post',
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.isLiked
                              ? activeLikeBg
                              : const Color(0x00000000),
                          border: widget.isLiked
                              ? Border.all(
                                  color: activeLikeBorder,
                                  width: 0.75,
                                )
                              : null,
                          borderRadius: BorderRadius.circular(Radii.full),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 11.5),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              AnimatedBuilder(
                                animation: _pop,
                                builder: (context, child) => Transform.scale(
                                  scale: _thumbScale,
                                  child: child,
                                ),
                                child: MeetifyyIcon(
                                  widget.isLiked
                                      ? PostActions.thumbUpSolid
                                      : PostActions.thumbUpOutline,
                                  size: 17.5,
                                  color: widget.isLiked
                                      ? activeLikeIcon
                                      : idleColor,
                                ),
                              ),
                              const SizedBox(width: 5.5),
                              Text(
                                '${widget.likesCount}',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.4,
                                  height: 1.0,
                                  weight: FontWeight.w600,
                                  color: widget.isLiked
                                      ? activeLikeText
                                      : idleColor,
                                ).copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Pressable(
                      enabled: !widget.disabled,
                      onTap: widget.onComment,
                      pressedScale: 0.94,
                      semanticLabel: 'Comments',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 11.5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            MeetifyyIcon(
                              MeetifyyIcons.messageCircle,
                              size: 17.5,
                              strokeWidth: 1.75,
                              color: idleColor,
                            ),
                            const SizedBox(width: 5.5),
                            Text(
                              '${widget.commentsCount}',
                              style: MeetifyyFonts.interStyle(
                                size: 13.4,
                                height: 1.0,
                                weight: FontWeight.w600,
                                color: idleColor,
                              ).copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Pressable(
              enabled: !widget.disabled,
              onTap: widget.onShare,
              pressedScale: 0.92,
              semanticLabel: 'Share post',
              child: SizedBox(
                width: 40.73,
                height: 40.73,
                child: GlassSurface(
                  shape: GlassShape.circle,
                  child: Center(
                    child: MeetifyyIcon(
                      PostActions.shareCurved,
                      size: 18,
                      color: idleColor,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
