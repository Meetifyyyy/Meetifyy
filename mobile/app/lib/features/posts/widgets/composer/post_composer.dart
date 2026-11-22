import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../core/session/session_controller.dart';
import '../../../../core/utils/text_limit.dart';
import '../../../../shared/richtext/mention_input.dart';
import '../../../../shared/widgets/user_avatar.dart';
import '../../application/composer_controller.dart';
import 'poll_editor.dart';

/// Home inline post composer (`features/posts/components/PostComposer.jsx` + `.module.css`).
///
/// Uses a **single unified widget tree** driven by explicit animation
/// controllers (`_expandCtrl`, `_pollCtrl`, `_mediaCtrl`) instead of swapping
/// between separate collapsed/expanded subtrees:
/// - Avatar (`38.8 × 38.8`) and first text baseline stay anchored at the exact
///   same coordinates (`top: 10.665`, `left: 13.58`) across collapsed (`60.13 px`)
///   and expanded states — zero vertical snap.
/// - Collapsed inline media/poll triggers smoothly fade and slide out while the
///   expanded body (`MentionInput` breathing space, media strip, [PollEditor],
///   divider, and bottom toolbar) glides open via `Align(heightFactor: t)`.
/// - On close, the expanded body stays mounted while reversing `1.0 → 0.0`, so
///   every card below (`HomeCommunitiesStrip`, `PostCard`s) moves in exact
///   frame-locked continuity with zero blank gap or snap.
class PostComposer extends ConsumerStatefulWidget {
  const PostComposer({
    super.key,
    this.communityId,
    this.onPostCreated,
  });

  final String? communityId;
  final VoidCallback? onPostCreated;

  @override
  ConsumerState<PostComposer> createState() => _PostComposerState();
}

class _PostComposerState extends ConsumerState<PostComposer>
    with TickerProviderStateMixin {
  static const _expandDuration = Duration(milliseconds: 300);
  static const _collapseDuration = Duration(milliseconds: 260);
  static const _sectionDuration = Duration(milliseconds: 250);
  static const _sectionReverseDuration = Duration(milliseconds: 210);
  static const _easeOut = Cubic(0.22, 1.0, 0.36, 1.0);

  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  late final AnimationController _expandCtrl = AnimationController(
    vsync: this,
    duration: _expandDuration,
    reverseDuration: _collapseDuration,
  );
  late final Animation<double> _expandAnim = CurvedAnimation(
    parent: _expandCtrl,
    curve: _easeOut,
    reverseCurve: _easeOut,
  );

  late final AnimationController _pollCtrl = AnimationController(
    vsync: this,
    duration: _sectionDuration,
    reverseDuration: _sectionReverseDuration,
  );
  late final Animation<double> _pollAnim = CurvedAnimation(
    parent: _pollCtrl,
    curve: _easeOut,
    reverseCurve: _easeOut,
  );

  late final AnimationController _mediaCtrl = AnimationController(
    vsync: this,
    duration: _sectionDuration,
    reverseDuration: _sectionReverseDuration,
  );
  late final Animation<double> _mediaAnim = CurvedAnimation(
    parent: _mediaCtrl,
    curve: _easeOut,
    reverseCurve: _easeOut,
  );

  bool _lastExpanded = false;
  bool _lastShowPoll = false;
  bool _lastHasMedia = false;
  bool _cancelWasVisible = true;

  /// Retained while folding shut so closing never flashes an empty box.
  List<ComposerMediaAttachment> _retainedMedia = const [];
  List<String> _retainedPollOptions = const ['', ''];

  @override
  void initState() {
    super.initState();
    final initial = ref.read(postComposerProvider);
    _lastExpanded = initial.isExpanded;
    _lastShowPoll = initial.showPoll;
    _lastHasMedia = initial.media.isNotEmpty;
    if (_lastExpanded) _expandCtrl.value = 1.0;
    if (_lastShowPoll) {
      _pollCtrl.value = 1.0;
      _retainedPollOptions = initial.pollOptions;
    }
    if (_lastHasMedia) {
      _mediaCtrl.value = 1.0;
      _retainedMedia = initial.media;
    }
    _expandCtrl.addStatusListener(_onExpandStatus);
    _pollCtrl.addStatusListener(_onPollStatus);
    _mediaCtrl.addStatusListener(_onMediaStatus);
  }

  void _onExpandStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      if (!_lastShowPoll && _pollCtrl.value > 0) {
        _pollCtrl.value = 0;
      }
      if (!_lastHasMedia && _mediaCtrl.value > 0) {
        _mediaCtrl.value = 0;
        _retainedMedia = const [];
      }
      setState(() {});
    }
  }

  void _onPollStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() {});
    }
  }

  void _onMediaStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      _retainedMedia = const [];
      setState(() {});
    }
  }

  @override
  void dispose() {
    _expandCtrl
      ..removeStatusListener(_onExpandStatus)
      ..dispose();
    _pollCtrl
      ..removeStatusListener(_onPollStatus)
      ..dispose();
    _mediaCtrl
      ..removeStatusListener(_onMediaStatus)
      ..dispose();
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _syncAnimations(PostComposerState state, {required bool reduced}) {
    if (state.showPoll) {
      _retainedPollOptions = state.pollOptions;
    }
    if (state.media.isNotEmpty) {
      _retainedMedia = state.media;
    }

    final expandedChanged = state.isExpanded != _lastExpanded;
    final pollChanged = state.showPoll != _lastShowPoll;
    final hasMedia = state.media.isNotEmpty;
    final mediaChanged = hasMedia != _lastHasMedia;

    if (expandedChanged) {
      _lastExpanded = state.isExpanded;
      if (reduced) {
        _expandCtrl.value = state.isExpanded ? 1.0 : 0.0;
      } else if (state.isExpanded) {
        unawaited(_expandCtrl.forward());
      } else {
        unawaited(_expandCtrl.reverse());
      }
    }

    if (pollChanged) {
      _lastShowPoll = state.showPoll;
      if (reduced) {
        _pollCtrl.value = state.showPoll ? 1.0 : 0.0;
      } else if (state.showPoll) {
        // Opening composer + poll together from collapsed: snap poll height to
        // full so the outer expand animation reveals both in one smooth wave.
        if (expandedChanged && state.isExpanded && _expandCtrl.value < 0.05) {
          _pollCtrl.value = 1.0;
        } else {
          unawaited(_pollCtrl.forward());
        }
      } else {
        // Closing the whole composer (Cancel/Submit): let the outer collapse
        // fold the poll smoothly with it instead of double-animating.
        if (!state.isExpanded) {
          // Reset once _expandCtrl finishes in _onExpandStatus.
        } else {
          unawaited(_pollCtrl.reverse());
        }
      }
    }

    if (mediaChanged) {
      _lastHasMedia = hasMedia;
      if (reduced) {
        _mediaCtrl.value = hasMedia ? 1.0 : 0.0;
        if (!hasMedia) _retainedMedia = const [];
      } else if (hasMedia) {
        if (expandedChanged && state.isExpanded && _expandCtrl.value < 0.05) {
          _mediaCtrl.value = 1.0;
        } else {
          unawaited(_mediaCtrl.forward());
        }
      } else if (state.isExpanded) {
        unawaited(_mediaCtrl.reverse());
      }
    }
  }

  void _expandAndFocus({bool withPoll = false}) {
    ref.read(postComposerProvider.notifier).expand(withPoll: withPoll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _collapse() {
    _focusNode.unfocus();
    ref.read(postComposerProvider.notifier).collapseIfEmpty();
  }

  Future<void> _submit() async {
    final created = await ref
        .read(postComposerProvider.notifier)
        .submitPost(communityId: widget.communityId);
    if (created != null && mounted) {
      _textController.clear();
      _focusNode.unfocus();
      widget.onPostCreated?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(postComposerProvider);
    final notifier = ref.read(postComposerProvider.notifier);
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final colors = context.colors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    _syncAnimations(state, reduced: disableAnimations);

    if (_textController.text != state.content) {
      _textController.value = TextEditingValue(
        text: state.content,
        selection: TextSelection.collapsed(offset: state.content.length),
      );
    }

    final limit = evaluateTextLimit(
      state.content,
      maxLength: postMaxLength,
      warnAt: postWarnAt,
    );

    final expandedBorder =
        colors.primary.withValues(alpha: colors.isDark ? 0.45 : 0.28);

    final showExpandedBody = state.isExpanded || !_expandCtrl.isDismissed;
    final showPollSection = state.showPoll || !_pollCtrl.isDismissed;
    final showMediaSection =
        state.media.isNotEmpty || (!_mediaCtrl.isDismissed && _retainedMedia.isNotEmpty);
    final pollOptionsToRender =
        state.showPoll ? state.pollOptions : _retainedPollOptions;
    final mediaToRender =
        state.media.isNotEmpty ? state.media : _retainedMedia;

    final canShowCancelNow =
        state.content.trim().isEmpty && state.media.isEmpty && !state.showPoll;
    if (state.isExpanded) {
      _cancelWasVisible = canShowCancelNow;
    }
    final showCancel = state.isExpanded ? canShowCancelNow : _cancelWasVisible;

    return RepaintBoundary(
      child: TapRegion(
        onTapOutside: (_) {
          if (state.isExpanded) {
            _focusNode.unfocus();
            notifier.collapseIfEmpty();
          }
        },
        child: AnimatedBuilder(
          animation: Listenable.merge([_expandCtrl, _pollCtrl, _mediaCtrl]),
          builder: (context, _) {
            final t = _expandAnim.value.clamp(0.0, 1.0);
            final inlineT = (1.0 - (t / 0.55)).clamp(0.0, 1.0);
            final bodyOpacity = ((t - 0.14) / 0.86).clamp(0.0, 1.0);
            final pollT = _pollAnim.value.clamp(0.0, 1.0);
            final mediaT = _mediaAnim.value.clamp(0.0, 1.0);
            final borderColor = Color.lerp(colors.borderLight, expandedBorder, t)!;

            return DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: borderColor),
                boxShadow: Shadows.sm(colors),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(23),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Unified header/input row:
                    // At t = 0: top 10.665 + avatar 38.8 + bottom 10.665 = 60.13 px exact.
                    // Avatar and line-1 text never jump vertically while expanding or closing.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: !state.isExpanded
                          ? _expandAndFocus
                          : _focusNode.requestFocus,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          13.58,
                          10.665,
                          13.58,
                          10.665 * (1.0 - t),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            UserAvatar(
                              avatar: user?.avatar,
                              size: 38.8,
                              name: user?.shownName,
                            ),
                            const SizedBox(width: 11.64),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  IgnorePointer(
                                    ignoring: !state.isExpanded,
                                    child: MentionInput(
                                      controller: _textController,
                                      focusNode: _focusNode,
                                      placeholder: "What's on your mind?",
                                      minLines: 1,
                                      maxLines: showExpandedBody ? 8 : 1,
                                      maxLength: postMaxLength,
                                      enabled: !state.submitting,
                                      contentPadding: const EdgeInsets.symmetric(
                                        vertical: 8.5,
                                      ),
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.8,
                                        height: 1.45,
                                        color: colors.textMain,
                                      ),
                                      placeholderStyle: MeetifyyFonts.interStyle(
                                        size: 14.8,
                                        height: 1.45,
                                        color: colors.textLight,
                                      ),
                                      onChanged: notifier.updateContent,
                                    ),
                                  ),
                                  if (t > 0.001) SizedBox(height: 24.0 * t),
                                ],
                              ),
                            ),
                            if (inlineT > 0.001)
                              IgnorePointer(
                                ignoring: state.isExpanded,
                                child: ClipRect(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    widthFactor: inlineT,
                                    child: Opacity(
                                      opacity: inlineT,
                                      child: Transform.scale(
                                        scale: 0.88 + 0.12 * inlineT,
                                        alignment: Alignment.centerRight,
                                        child: SizedBox(
                                          height: 38.8,
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              const SizedBox(width: 3.88),
                                              _ComposerToolButton(
                                                icon: MeetifyyIcons.image,
                                                semanticLabel: 'Attach media',
                                                onTap: () => unawaited(
                                                  notifier.pickAndAttachImage(),
                                                ),
                                              ),
                                              const SizedBox(width: 3.88),
                                              _ComposerToolButton(
                                                icon: MeetifyyIcons.barChart2,
                                                semanticLabel: 'Create poll',
                                                onTap: () => _expandAndFocus(
                                                  withPoll: true,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (showExpandedBody)
                      ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: t,
                          child: IgnorePointer(
                            ignoring: !state.isExpanded,
                            child: Opacity(
                              opacity: bodyOpacity,
                              child: Transform.translate(
                                offset: Offset(0, -6.0 * (1.0 - bodyOpacity)),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    13.58,
                                    0,
                                    13.58,
                                    12.6,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (showMediaSection)
                                        ClipRect(
                                          child: Align(
                                            alignment: Alignment.topCenter,
                                            heightFactor: mediaT,
                                            child: Opacity(
                                              opacity: mediaT,
                                              child: Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 8,
                                                  bottom: 2,
                                                ),
                                                child: _ComposerMediaStrip(
                                                  items: mediaToRender,
                                                  onRemove: notifier.removeMedia,
                                                  onRetry: (id) => unawaited(
                                                    notifier
                                                        .retryMediaUpload(id),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (showPollSection)
                                        ClipRect(
                                          child: Align(
                                            alignment: Alignment.topCenter,
                                            heightFactor: pollT,
                                            child: Opacity(
                                              opacity: pollT,
                                              child: Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 8,
                                                  bottom: 2,
                                                ),
                                                child: PollEditor(
                                                  options: pollOptionsToRender,
                                                  enabled: !state.submitting,
                                                  onOptionChanged:
                                                      notifier.updatePollOption,
                                                  onAddOption:
                                                      notifier.addPollOption,
                                                  onRemoveOption:
                                                      notifier.removePollOption,
                                                  onClosePoll:
                                                      notifier.togglePoll,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (state.error != null) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          state.error!,
                                          style: MeetifyyFonts.interStyle(
                                            size: 12.6,
                                            weight: FontWeight.w500,
                                            color: colors.danger,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      SizedBox(
                                        height: 1,
                                        child: ColoredBox(
                                          color: colors.borderLight,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          _ComposerToolButton(
                                            icon: MeetifyyIcons.image,
                                            semanticLabel: 'Attach image',
                                            active: state.media.isNotEmpty,
                                            enabled: !state.submitting &&
                                                state.media.length <
                                                    maxPostMediaItems,
                                            onTap: () => unawaited(
                                              notifier.pickAndAttachImage(),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          _ComposerToolButton(
                                            icon: MeetifyyIcons.barChart2,
                                            semanticLabel: 'Toggle poll',
                                            active: state.showPoll,
                                            enabled: !state.submitting,
                                            onTap: notifier.togglePoll,
                                          ),
                                          const Spacer(),
                                          if (state.content.isNotEmpty) ...[
                                            _CharacterLimitRing(limit: limit),
                                            const SizedBox(width: 10),
                                          ],
                                          if (showCancel)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                right: 8,
                                              ),
                                              child: Pressable(
                                                onTap: _collapse,
                                                child: Text(
                                                  'Cancel',
                                                  style:
                                                      MeetifyyFonts.interStyle(
                                                    size: 13,
                                                    weight: FontWeight.w500,
                                                    color: colors.textMuted,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          Pressable(
                                            enabled: state.canSubmit,
                                            onTap: () => unawaited(_submit()),
                                            semanticLabel: 'Publish post',
                                            child: Opacity(
                                              opacity:
                                                  state.canSubmit ? 1.0 : 0.45,
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: colors.primary,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    Radii.full,
                                                  ),
                                                ),
                                                child: Padding(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 18,
                                                    vertical: 8.5,
                                                  ),
                                                  child: state.submitting
                                                      ? const SizedBox(
                                                          width: 16,
                                                          height: 16,
                                                          child: MeetifyySpinner
                                                              .button(
                                                            color: Color(
                                                              0xFFFFFFFF,
                                                            ),
                                                          ),
                                                        )
                                                      : Text(
                                                          'Post',
                                                          style: MeetifyyFonts
                                                              .interStyle(
                                                            size: 13.8,
                                                            weight:
                                                                FontWeight.w600,
                                                            color: const Color(
                                                              0xFFFFFFFF,
                                                            ),
                                                          ),
                                                        ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ComposerToolButton extends StatelessWidget {
  const _ComposerToolButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.active = false,
    this.enabled = true,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool active;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      enabled: enabled,
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.4,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active
                ? colors.primary.withValues(alpha: colors.isDark ? 0.18 : 0.10)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(11.64),
          ),
          child: SizedBox(
            width: 32.98,
            height: 32.98,
            child: Center(
              child: MeetifyyIcon(
                icon,
                size: 17.46,
                strokeWidth: 2,
                color: active ? colors.primary : colors.textLight,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ComposerMediaStrip extends StatelessWidget {
  const _ComposerMediaStrip({
    required this.items,
    required this.onRemove,
    required this.onRetry,
  });

  final List<ComposerMediaAttachment> items;
  final ValueChanged<String> onRemove;
  final ValueChanged<String> onRetry;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 88,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          return SizedBox(
            width: 88,
            height: 88,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    item.previewBytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                  if (item.uploading)
                    const ColoredBox(
                      color: Color.fromRGBO(0, 0, 0, 0.45),
                      child: Center(
                        child: MeetifyySpinner(size: 20, color: Color(0xFFFFFFFF)),
                      ),
                    ),
                  if (item.error != null)
                    GestureDetector(
                      onTap: () => onRetry(item.localId),
                      child: const ColoredBox(
                        color: Color.fromRGBO(220, 38, 38, 0.72),
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.refreshCw,
                            size: 20,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Pressable(
                      onTap: () => onRemove(item.localId),
                      semanticLabel: 'Remove attachment',
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: const BoxDecoration(
                          color: Color.fromRGBO(15, 23, 42, 0.76),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: const MeetifyyIcon(
                          MeetifyyIcons.x,
                          size: 13,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CharacterLimitRing extends StatelessWidget {
  const _CharacterLimitRing({required this.limit});

  final TextLimitStatus limit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ringColor = limit.isAtLimit
        ? colors.danger
        : (limit.isNearLimit ? const Color(0xFFF59E0B) : colors.primary);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (limit.isNearLimit) ...[
          Text(
            '${limit.remaining}',
            style: MeetifyyFonts.interStyle(
              size: 11.5,
              weight: FontWeight.w600,
              color: ringColor,
            ),
          ),
          const SizedBox(width: 6),
        ],
        SizedBox(
          width: 20,
          height: 20,
          child: CustomPaint(
            painter: _RingPainter(
              progress: limit.progress,
              trackColor: colors.border,
              fillColor: ringColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.trackColor,
    required this.fillColor,
  });

  final double progress;
  final Color trackColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.2;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - stroke) / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = fillColor;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.fillColor != fillColor;
}
