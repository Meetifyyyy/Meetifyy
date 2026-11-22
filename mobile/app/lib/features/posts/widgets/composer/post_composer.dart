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

/// Home inline post composer (`features/feed/components/composer/PostComposer.jsx`
/// + `PostComposer.module.css` + `useExpandFlip.js`).
///
/// Built for zero-rebuild, zero-snap 60/120 fps expansion & collapse:
/// - **Single unified top row:** `[Avatar (38.8)] [What's on your mind?]` with
///   zero layout jump or horizontal icon reflow between collapsed and expanded.
/// - **No horizontal divider line** and tight vertical spacing between the text
///   area and the action row (`Image`, `Poll`, character ring, `Post`).
/// - **Pure RenderObject transitions:** `SizeTransition` + `FadeTransition` +
///   `SlideTransition` animate the pre-built `expandedBody` without rebuilding
///   `MentionInput`, `PollEditor`, or the toolbar on animation frames.
/// - **Emphasized easing (`Cubic(0.2, 0.0, 0.0, 1.0)`):** zero initial velocity
///   spike on open and close (matching `useExpandFlip.js`), with the buttons
///   fading in as the box opens and fading out before the edge reaches them on
///   close.
/// - **Scroll-safe outside-tap & keyboard-dismiss collapse:** only real taps
///   (pointer travel < 12 px) outside the composer — or dismissing the keyboard
///   while empty — collapse it, so starting a feed scroll never snaps the box
///   shut under the finger.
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
  static const _expandDuration = Duration(milliseconds: 280);
  static const _collapseDuration = Duration(milliseconds: 250);
  static const _sectionDuration = Duration(milliseconds: 240);
  static const _sectionReverseDuration = Duration(milliseconds: 200);

  /// Material 3 Emphasized / `useExpandFlip.js` `cubic-bezier(0.2, 0, 0, 1)`:
  /// starts with zero snap velocity and lands feather-soft.
  static const _flipCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  late final AnimationController _expandCtrl = AnimationController(
    vsync: this,
    duration: _expandDuration,
    reverseDuration: _collapseDuration,
  );
  late final Animation<double> _expandAnim = CurvedAnimation(
    parent: _expandCtrl,
    curve: _flipCurve,
    reverseCurve: _flipCurve,
  );
  // Opening: fades in from 20% → 85%; Closing: fades out first (100% → 55%)
  // before the collapsing edge reaches the action buttons.
  late final Animation<double> _contentOpacityAnim = CurvedAnimation(
    parent: _expandCtrl,
    curve: const Interval(0.20, 0.85, curve: Curves.easeOut),
    reverseCurve: const Interval(0.55, 1.0, curve: Curves.easeIn),
  );
  late final Animation<Offset> _contentSlideAnim = Tween<Offset>(
    begin: const Offset(0, -0.08),
    end: Offset.zero,
  ).animate(_contentOpacityAnim);

  late final AnimationController _pollCtrl = AnimationController(
    vsync: this,
    duration: _sectionDuration,
    reverseDuration: _sectionReverseDuration,
  );
  late final Animation<double> _pollAnim = CurvedAnimation(
    parent: _pollCtrl,
    curve: _flipCurve,
    reverseCurve: _flipCurve,
  );

  late final AnimationController _mediaCtrl = AnimationController(
    vsync: this,
    duration: _sectionDuration,
    reverseDuration: _sectionReverseDuration,
  );
  late final Animation<double> _mediaAnim = CurvedAnimation(
    parent: _mediaCtrl,
    curve: _flipCurve,
    reverseCurve: _flipCurve,
  );

  bool _lastExpanded = false;
  bool _lastShowPoll = false;
  bool _lastHasMedia = false;
  Offset? _outsideDownPos;
  bool _kbWasOpen = false;
  double _lastKb = 0;

  /// Retained while folding shut so closing never flashes an empty gap.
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final kb = KeyboardInset.of(context);
    if (kb > 20) {
      _kbWasOpen = true;
    } else if (_kbWasOpen && kb <= 1 && _lastKb > 1) {
      _kbWasOpen = false;
      // Back dismissed the keyboard while editing an empty composer: collapse
      // smoothly like Capacitor's `meetifyy:keyboard-hidden` handler.
      if (_focusNode.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final s = ref.read(postComposerProvider);
          if (s.isExpanded &&
              s.content.trim().isEmpty &&
              s.media.isEmpty &&
              !s.showPoll) {
            _focusNode.unfocus();
            ref.read(postComposerProvider.notifier).collapseIfEmpty();
          }
        });
      }
    }
    _lastKb = kb;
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
        if (expandedChanged && state.isExpanded && _expandCtrl.value < 0.05) {
          _pollCtrl.value = 1.0;
        } else {
          unawaited(_pollCtrl.forward());
        }
      } else if (state.isExpanded) {
        unawaited(_pollCtrl.reverse());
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

    final showExpandedBody = state.isExpanded || !_expandCtrl.isDismissed;
    final showPollSection = state.showPoll || !_pollCtrl.isDismissed;
    final showMediaSection = state.media.isNotEmpty ||
        (!_mediaCtrl.isDismissed && _retainedMedia.isNotEmpty);
    final pollOptionsToRender =
        state.showPoll ? state.pollOptions : _retainedPollOptions;
    final mediaToRender =
        state.media.isNotEmpty ? state.media : _retainedMedia;

    // Built ONCE per state change — never rebuilt during animation frames!
    final topRow = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: !state.isExpanded ? _expandAndFocus : _focusNode.requestFocus,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10.665, 14, 10.665),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UserAvatar(
              avatar: user?.avatar,
              size: 38.8,
              name: user?.shownName,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: IgnorePointer(
                ignoring: !state.isExpanded,
                child: MentionInput(
                  controller: _textController,
                  focusNode: _focusNode,
                  placeholder:
                      state.showPoll ? 'Ask a question?' : "What's on your mind?",
                  minLines: 1,
                  maxLines: showExpandedBody ? 8 : 1,
                  maxLength: postMaxLength,
                  enabled: !state.submitting,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  style: MeetifyyFonts.interStyle(
                    size: 15.2,
                    height: 1.45,
                    color: colors.textMain,
                  ),
                  placeholderStyle: MeetifyyFonts.interStyle(
                    size: 15.2,
                    height: 1.45,
                    color: colors.textLight,
                  ),
                  onChanged: notifier.updateContent,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final expandedBody = Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showMediaSection)
            SizeTransition(
              sizeFactor: _mediaAnim,
              alignment: Alignment.topCenter,
              child: FadeTransition(
                opacity: _mediaAnim,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ComposerMediaStrip(
                    items: mediaToRender,
                    onRemove: notifier.removeMedia,
                    onRetry: (id) => unawaited(notifier.retryMediaUpload(id)),
                  ),
                ),
              ),
            ),
          if (showPollSection)
            SizeTransition(
              sizeFactor: _pollAnim,
              alignment: Alignment.topCenter,
              child: FadeTransition(
                opacity: _pollAnim,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PollEditor(
                    options: pollOptionsToRender,
                    enabled: !state.submitting,
                    onOptionChanged: notifier.updatePollOption,
                    onAddOption: notifier.addPollOption,
                    onRemoveOption: notifier.removePollOption,
                    onClosePoll: notifier.togglePoll,
                  ),
                ),
              ),
            ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                state.error!,
                style: MeetifyyFonts.interStyle(
                  size: 12.6,
                  weight: FontWeight.w500,
                  color: colors.danger,
                ),
              ),
            ),
          // Tight action row directly under the text input (no divider line).
          Row(
            children: [
              _ComposerToolButton(
                icon: MeetifyyIcons.image,
                semanticLabel: 'Attach image',
                active: state.media.isNotEmpty,
                enabled: !state.submitting &&
                    state.media.length < maxPostMediaItems,
                onTap: () => unawaited(notifier.pickAndAttachImage()),
              ),
              const SizedBox(width: 4),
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
              Pressable(
                enabled: state.canSubmit,
                onTap: () => unawaited(_submit()),
                semanticLabel: 'Publish post',
                child: Opacity(
                  opacity: state.canSubmit ? 1.0 : 0.45,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 17,
                        vertical: 8,
                      ),
                      child: state.submitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: MeetifyySpinner.button(
                                color: Color(0xFFFFFFFF),
                              ),
                            )
                          : Text(
                              'Post',
                              style: MeetifyyFonts.interStyle(
                                size: 13.8,
                                weight: FontWeight.w600,
                                color: const Color(0xFFFFFFFF),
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
    );

    final cardContent = ClipRRect(
      borderRadius: BorderRadius.circular(23),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          topRow,
          if (showExpandedBody)
            SizeTransition(
              sizeFactor: _expandAnim,
              alignment: Alignment.topCenter,
              child: IgnorePointer(
                ignoring: !state.isExpanded,
                child: FadeTransition(
                  opacity: _contentOpacityAnim,
                  child: SlideTransition(
                    position: _contentSlideAnim,
                    child: expandedBody,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final baseBorder = colors.borderLight;
    final expandedBorder =
        colors.primary.withValues(alpha: colors.isDark ? 0.42 : 0.25);

    return RepaintBoundary(
      child: TapRegion(
        onTapOutside: (event) {
          _outsideDownPos = event.position;
        },
        onTapUpOutside: (event) {
          final down = _outsideDownPos;
          _outsideDownPos = null;
          // Ignore scroll drags outside the composer — only real taps close it.
          if (down != null && (event.position - down).distance > 12) return;
          if (state.isExpanded) {
            _focusNode.unfocus();
            notifier.collapseIfEmpty();
          }
        },
        child: AnimatedBuilder(
          animation: _expandAnim,
          child: cardContent,
          builder: (context, child) {
            final borderColor =
                Color.lerp(baseBorder, expandedBorder, _expandAnim.value)!;
            return DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: borderColor),
                boxShadow: Shadows.sm(colors),
              ),
              child: child,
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
            borderRadius: BorderRadius.circular(Radii.full),
          ),
          child: SizedBox(
            width: 36,
            height: 34,
            child: Center(
              child: MeetifyyIcon(
                icon,
                size: 18.5,
                strokeWidth: 1.9,
                color: active ? colors.primary : colors.iconBase,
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
