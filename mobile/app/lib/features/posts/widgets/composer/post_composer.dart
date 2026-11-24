import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../core/session/session_controller.dart';
import '../../../../core/utils/text_limit.dart';
import '../../../../shared/richtext/mention_input.dart';
import '../../../../shared/widgets/floating_glass_card.dart';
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
/// Programmatic handle to expand and focus a mounted [PostComposer].
class PostComposerFocusController extends ChangeNotifier {
  void requestFocus() => notifyListeners();
}

class PostComposer extends ConsumerStatefulWidget {
  const PostComposer({
    super.key,
    this.communityId,
    this.focusController,
    this.onPostCreated,
    this.onCreatedPost,
  });

  final String? communityId;
  final PostComposerFocusController? focusController;
  final VoidCallback? onPostCreated;
  final ValueChanged<Post>? onCreatedPost;

  @override
  ConsumerState<PostComposer> createState() => _PostComposerState();
}

class _PostComposerState extends ConsumerState<PostComposer>
    with TickerProviderStateMixin {
  static const _expandDuration = Duration(milliseconds: 280);
  static const _collapseDuration = Duration(milliseconds: 280);
  static const _sectionDuration = Duration(milliseconds: 240);
  static const _sectionReverseDuration = Duration(milliseconds: 240);

  /// Material 3 Emphasized / `useExpandFlip.js` `cubic-bezier(0.2, 0, 0, 1)`.
  /// `CurvedAnimation` evaluates `reverseCurve` directly at `t` (`1 → 0`), so
  /// `.flipped` (`1 - curve(1 - t)`) is required to get the exact same smooth
  /// start and feather-soft landing when closing instead of slamming shut.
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
    reverseCurve: _flipCurve.flipped,
  );
  // Opening: fades in from 18% → 85%; Closing: fades out smoothly across the
  // first half of the glide (`t: 1.0 → 0.45`) before the card finishes closing.
  late final Animation<double> _contentOpacityAnim = CurvedAnimation(
    parent: _expandCtrl,
    curve: const Interval(0.18, 0.85, curve: Curves.easeOut),
    reverseCurve: const Interval(0.45, 1.0, curve: Curves.easeOut),
  );
  late final Animation<Offset> _contentSlideAnim = Tween<Offset>(
    begin: const Offset(0, -0.06),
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
    reverseCurve: _flipCurve.flipped,
  );

  late final AnimationController _mediaCtrl = AnimationController(
    vsync: this,
    duration: _sectionDuration,
    reverseDuration: _sectionReverseDuration,
  );
  late final Animation<double> _mediaAnim = CurvedAnimation(
    parent: _mediaCtrl,
    curve: _flipCurve,
    reverseCurve: _flipCurve.flipped,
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

  NotifierProvider<PostComposerController, PostComposerState> get _provider {
    final cid = widget.communityId?.trim() ?? '';
    return cid.isEmpty
        ? postComposerProvider
        : postComposerFamilyProvider('post:community:$cid');
  }

  @override
  void initState() {
    super.initState();
    final initial = ref.read(_provider);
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
    widget.focusController?.addListener(_onExternalFocus);
  }

  @override
  void didUpdateWidget(covariant PostComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusController != widget.focusController) {
      oldWidget.focusController?.removeListener(_onExternalFocus);
      widget.focusController?.addListener(_onExternalFocus);
    }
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
          final s = ref.read(_provider);
          if (s.isExpanded &&
              s.content.trim().isEmpty &&
              s.media.isEmpty &&
              !s.showPoll) {
            _focusNode.unfocus();
            ref.read(_provider.notifier).collapseIfEmpty();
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
    widget.focusController?.removeListener(_onExternalFocus);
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

  void _onExternalFocus() {
    if (mounted) _expandAndFocus();
  }

  void _expandAndFocus({bool withPoll = false}) {
    ref.read(_provider.notifier).expand(withPoll: withPoll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _submit() async {
    final created = await ref
        .read(_provider.notifier)
        .submitPost(communityId: widget.communityId);
    if (created != null && mounted) {
      _textController.clear();
      _focusNode.unfocus();
      widget.onCreatedPost?.call(created);
      widget.onPostCreated?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_provider);
    final notifier = ref.read(_provider.notifier);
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
        padding: const EdgeInsets.all(14),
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
                  onMentionSelected: notifier.recordMention,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final expandedBody = Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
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
                    problem: state.pollProblem,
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
          // Its labels (the count pill, Post) grow to 1.5x: past that the row of
          // fixed pills would overflow the card (D-099).
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _ComposerToolButton(
                  icon: MeetifyyIcons.image,
                  semanticLabel: 'Attach image',
                  active: state.media.any((m) => !m.isVideo),
                  enabled: !state.submitting &&
                      state.media.length < maxPostMediaItems,
                  onTap: () => unawaited(notifier.pickAndAttachImage()),
                ),
                const SizedBox(width: 4),
                _ComposerToolButton(
                  icon: MeetifyyIcons.video,
                  semanticLabel: 'Attach video',
                  active: state.media.any((m) => m.isVideo),
                  enabled: !state.submitting &&
                      state.media.length < maxPostMediaItems,
                  onTap: () => unawaited(notifier.pickAndAttachVideo()),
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
                  const SizedBox(width: 8),
                ],
                Pressable(
                  enabled: state.canSubmit,
                  onTap: () => unawaited(_submit()),
                  semanticLabel: 'Publish post',
                  child: Opacity(
                    opacity: state.canSubmit ? 1.0 : 0.45,
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 17),
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(Radii.full),
                      ),
                      alignment: Alignment.center,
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
                                height: 1.0,
                                weight: FontWeight.w600,
                                color: const Color(0xFFFFFFFF),
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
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
        child: FloatingGlassCard(
          fixedSheenHeight: 22.0,
          clipChild: false,
          child: cardContent,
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
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: active
                ? colors.primary.withValues(alpha: colors.isDark ? 0.18 : 0.10)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(Radii.full),
          ),
          alignment: Alignment.center,
          child: MeetifyyIcon(
            icon,
            size: 19,
            strokeWidth: 1.9,
            color: active ? colors.primary : colors.iconBase,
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
                  if (item.isVideo)
                    const ColoredBox(
                      color: Color(0xFF111827),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MeetifyyIcon(
                              MeetifyyIcons.video,
                              size: 24,
                              color: Color(0xFFFFFFFF),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'VIDEO',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: Color.fromRGBO(255, 255, 255, 0.85),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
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

class _CharacterLimitRing extends StatefulWidget {
  const _CharacterLimitRing({required this.limit});

  final TextLimitStatus limit;

  @override
  State<_CharacterLimitRing> createState() => _CharacterLimitRingState();
}

class _CharacterLimitRingState extends State<_CharacterLimitRing>
    with SingleTickerProviderStateMixin {
  static const _autoHideDuration = Duration(milliseconds: 2600);

  late final AnimationController _pillCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    reverseDuration: const Duration(milliseconds: 170),
  );
  late final Animation<double> _pillAnim = CurvedAnimation(
    parent: _pillCtrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final Animation<double> _pillScale = Tween<double>(
    begin: 0.90,
    end: 1.0,
  ).animate(_pillAnim);

  Timer? _hideTimer;
  bool _showPill = false;

  @override
  void initState() {
    super.initState();
    _pillCtrl.addStatusListener(_onPillStatus);
  }

  void _onPillStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _pillCtrl
      ..removeStatusListener(_onPillStatus)
      ..dispose();
    super.dispose();
  }

  void _togglePill() {
    _hideTimer?.cancel();
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_showPill) {
      setState(() => _showPill = false);
      if (reduced) {
        _pillCtrl.value = 0.0;
      } else {
        unawaited(_pillCtrl.reverse());
      }
      return;
    }

    setState(() => _showPill = true);
    if (reduced) {
      _pillCtrl.value = 1.0;
    } else {
      unawaited(_pillCtrl.forward());
    }
    _hideTimer = Timer(_autoHideDuration, () {
      if (!mounted) return;
      setState(() => _showPill = false);
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
        _pillCtrl.value = 0.0;
      } else {
        unawaited(_pillCtrl.reverse());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final limit = widget.limit;
    final ringColor = limit.isAtLimit
        ? colors.danger
        : (limit.isNearLimit ? const Color(0xFFF59E0B) : colors.primary);
    final pillVisible = _showPill || !_pillCtrl.isDismissed;

    final Color pillBg;
    final Color pillBorder;
    final Color pillTextColor;
    if (limit.isAtLimit) {
      pillBg = colors.danger.withValues(alpha: colors.isDark ? 0.22 : 0.12);
      pillBorder = colors.danger.withValues(alpha: colors.isDark ? 0.42 : 0.28);
      pillTextColor = colors.danger;
    } else if (limit.isNearLimit) {
      pillBg = const Color(0xFFF59E0B)
          .withValues(alpha: colors.isDark ? 0.20 : 0.13);
      pillBorder = const Color(0xFFF59E0B)
          .withValues(alpha: colors.isDark ? 0.40 : 0.28);
      pillTextColor =
          colors.isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    } else {
      pillBg = colors.isDark ? const Color(0xFF1F242D) : colors.bgSoft;
      pillBorder = colors.borderLight;
      pillTextColor = colors.textMuted;
    }

    return Semantics(
      button: true,
      label: '${limit.chars} of ${limit.max} characters',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _togglePill,
        child: SizedBox(
          height: 36,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (pillVisible)
                SizeTransition(
                  axis: Axis.horizontal,
                  alignment: Alignment.centerRight,
                  sizeFactor: _pillAnim,
                  child: FadeTransition(
                    opacity: _pillAnim,
                    child: ScaleTransition(
                      scale: _pillScale,
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 7),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: pillBg,
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: pillBorder, width: 0.75),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              '${limit.chars}/${limit.max}',
                              style: MeetifyyFonts.interStyle(
                                size: 11.5,
                                height: 1.0,
                                weight: FontWeight.w600,
                                color: pillTextColor,
                              ).copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else if (limit.isNearLimit) ...[
                Text(
                  '${limit.remaining}',
                  style: MeetifyyFonts.interStyle(
                    size: 11.5,
                    height: 1.0,
                    weight: FontWeight.w600,
                    color: ringColor,
                  ).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: SizedBox(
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
              ),
            ],
          ),
        ),
      ),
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
