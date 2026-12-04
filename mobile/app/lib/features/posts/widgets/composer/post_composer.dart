import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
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
/// - **Velocity-preserving critically-damped springs:** `SpringSimulation`
///   drives expansion (`stiffness: 480`), collapse (`540`), and poll/media
///   sections (`520`, `ratio: 1.0`) with instant initial acceleration and
///   seamless mid-flight reversal.
/// - **Zero-relayout [_SmoothRevealBox]:** reveals a `RepaintBoundary`-cached
///   `expandedBody` at constant width constraints, pushing only an axis-aligned
///   scissor clip + GPU transform/opacity layers while `0 < v < 1` and zero
///   layers at rest (no full-card `ClipRRect` stencil pass).
/// - **Zero keyboard & per-keystroke rebuilds:** listens to
///   `KeyboardInset.listenableOf` directly and isolates character ring + submit
///   button updates in [_ComposerSubmitCluster].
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
  static const double _expandStiffness = 340.0;
  static const double _collapseStiffness = 420.0;
  static const double _sectionStiffness = 520.0;
  static const Tolerance _springTolerance = Tolerance(
    distance: 0.001,
    velocity: 0.005,
  );

  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  late final AnimationController _expandCtrl = AnimationController(vsync: this);
  /// The action row belongs to the card's edge: the one height spring drives
  /// its fade, its drift and each button's growth, so closing is opening played
  /// backwards and turning round half way never jumps.
  late final Animation<double> _actionsFade = _expandCtrl.drive(
    CurveTween(curve: const Interval(0.32, 0.88, curve: Curves.easeOut)),
  );

  /// One after the other, left to right.
  late final List<Animation<double>> _grow = [
    for (final from in const [0.30, 0.36, 0.42, 0.48])
      _expandCtrl.drive(
        Tween(begin: 0.8, end: 1.0).chain(
          CurveTween(curve: Interval(from, from + 0.5, curve: Curves.easeOut)),
        ),
      ),
  ];

  /// Keeps the row above the moving edge while it can be seen: the edge is
  /// `50 × (1 − v)` short of its place, and the row lags it by its padding.
  static Matrix4 _rideEdge(double v) => Matrix4.translationValues(0, -30 * (1 - v), 0);

  late final AnimationController _pollCtrl = AnimationController(vsync: this);
  late final AnimationController _mediaCtrl = AnimationController(vsync: this);

  bool _lastExpanded = false;
  bool _lastShowPoll = false;
  bool _lastHasMedia = false;
  double _expandTarget = 0.0;
  double _pollTarget = 0.0;
  double _mediaTarget = 0.0;

  Offset? _outsideDownPos;
  bool _kbWasOpen = false;
  double _lastKb = 0;
  ValueListenable<double>? _kbListenable;
  PerformanceModeRequestHandle? _perfHandle;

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
    if (initial.content.isNotEmpty) {
      _textController.value = TextEditingValue(
        text: initial.content,
        selection: TextSelection.collapsed(offset: initial.content.length),
      );
    }
    _lastExpanded = initial.isExpanded;
    _lastShowPoll = initial.showPoll;
    _lastHasMedia = initial.media.isNotEmpty;
    if (_lastExpanded) {
      _expandTarget = 1.0;
      _expandCtrl.value = 1.0;
    }
    if (_lastShowPoll) {
      _pollTarget = 1.0;
      _pollCtrl.value = 1.0;
      _retainedPollOptions = initial.pollOptions;
    }
    if (_lastHasMedia) {
      _mediaTarget = 1.0;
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

  void _handleKeyboardHeight(double kb) {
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

  void _onKeyboardChanged() {
    _handleKeyboardHeight(_kbListenable?.value ?? 0.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final kbListenable = KeyboardInset.listenableOf(context);
    if (kbListenable != null) {
      if (!identical(kbListenable, _kbListenable)) {
        _kbListenable?.removeListener(_onKeyboardChanged);
        _kbListenable = kbListenable;
        kbListenable.addListener(_onKeyboardChanged);
      }
      _handleKeyboardHeight(kbListenable.value);
    } else {
      _kbListenable?.removeListener(_onKeyboardChanged);
      _kbListenable = null;
      _handleKeyboardHeight(MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0.0);
    }
  }

  void _syncPerfMode() {
    final animating = _expandCtrl.isAnimating ||
        _pollCtrl.isAnimating ||
        _mediaCtrl.isAnimating;
    if (animating) {
      _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    } else {
      final handle = _perfHandle;
      _perfHandle = null;
      if (handle != null) {
        SchedulerBinding.instance.addPostFrameCallback((_) => handle.dispose());
      }
    }
  }

  void _springTo(
    AnimationController ctrl,
    double target,
    double stiffness, {
    required bool reduced,
  }) {
    if (reduced) {
      ctrl.value = target;
      _syncPerfMode();
      return;
    }
    final velocity = ctrl.velocity;
    final spring = SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: stiffness,
      ratio: 1.0,
    );
    unawaited(
      ctrl.animateWith(
        SteadySimulation(
          SpringSimulation(
            spring,
            ctrl.value,
            target,
            velocity,
            tolerance: _springTolerance,
          ),
        ),
      ),
    );
    _syncPerfMode();
  }

  void _onExpandStatus(AnimationStatus status) {
    _syncPerfMode();
    if (!_expandCtrl.isAnimating && _expandTarget == 0.0 && mounted) {
      if (_expandCtrl.value != 0.0) _expandCtrl.value = 0.0;
      if (!_lastShowPoll && _pollCtrl.value > 0) {
        _pollTarget = 0.0;
        _pollCtrl.value = 0.0;
      }
      if (!_lastHasMedia && _mediaCtrl.value > 0) {
        _mediaTarget = 0.0;
        _mediaCtrl.value = 0.0;
        _retainedMedia = const [];
      }
      setState(() {});
    }
  }

  void _onPollStatus(AnimationStatus status) {
    _syncPerfMode();
    if (!_pollCtrl.isAnimating && _pollTarget == 0.0 && mounted) {
      if (_pollCtrl.value != 0.0) _pollCtrl.value = 0.0;
      setState(() {});
    }
  }

  void _onMediaStatus(AnimationStatus status) {
    _syncPerfMode();
    if (!_mediaCtrl.isAnimating && _mediaTarget == 0.0 && mounted) {
      if (_mediaCtrl.value != 0.0) _mediaCtrl.value = 0.0;
      _retainedMedia = const [];
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.focusController?.removeListener(_onExternalFocus);
    _kbListenable?.removeListener(_onKeyboardChanged);
    _perfHandle?.dispose();
    _perfHandle = null;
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

  void _syncAnimations({
    required bool isExpanded,
    required bool showPoll,
    required List<String> pollOptions,
    required List<ComposerMediaAttachment> media,
    required bool reduced,
  }) {
    if (showPoll) {
      _retainedPollOptions = pollOptions;
    }
    if (media.isNotEmpty) {
      _retainedMedia = media;
    }

    final expandedChanged = isExpanded != _lastExpanded;
    final pollChanged = showPoll != _lastShowPoll;
    final hasMedia = media.isNotEmpty;
    final mediaChanged = hasMedia != _lastHasMedia;

    if (expandedChanged) {
      _lastExpanded = isExpanded;
      _expandTarget = isExpanded ? 1.0 : 0.0;
      _springTo(
        _expandCtrl,
        _expandTarget,
        isExpanded ? _expandStiffness : _collapseStiffness,
        reduced: reduced,
      );
    }

    if (pollChanged) {
      _lastShowPoll = showPoll;
      _pollTarget = showPoll ? 1.0 : 0.0;
      if (reduced) {
        _pollCtrl.value = _pollTarget;
      } else if (showPoll) {
        if (expandedChanged && isExpanded && _expandCtrl.value < 0.05) {
          _pollCtrl.value = 1.0;
        } else {
          _springTo(_pollCtrl, 1.0, _sectionStiffness, reduced: false);
        }
      } else if (isExpanded) {
        _springTo(_pollCtrl, 0.0, _sectionStiffness, reduced: false);
      }
    }

    if (mediaChanged) {
      _lastHasMedia = hasMedia;
      _mediaTarget = hasMedia ? 1.0 : 0.0;
      if (reduced) {
        _mediaCtrl.value = _mediaTarget;
        if (!hasMedia) _retainedMedia = const [];
      } else if (hasMedia) {
        if (expandedChanged && isExpanded && _expandCtrl.value < 0.05) {
          _mediaCtrl.value = 1.0;
        } else {
          _springTo(_mediaCtrl, 1.0, _sectionStiffness, reduced: false);
        }
      } else if (isExpanded) {
        _springTo(_mediaCtrl, 0.0, _sectionStiffness, reduced: false);
      }
    }
  }

  void _onExternalFocus() {
    if (mounted) ref.read(_provider.notifier).expand();
  }

  void _expandAndFocus({bool withPoll = false}) {
    ref.read(_provider.notifier).expand(withPoll: withPoll);
    _focusNode.requestFocus();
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
    final provider = _provider;
    ref.listen<String>(provider.select((s) => s.content), (_, nextContent) {
      if (_textController.text != nextContent) {
        _textController.value = TextEditingValue(
          text: nextContent,
          selection: TextSelection.collapsed(offset: nextContent.length),
        );
      }
    });

    final layout = ref.watch(
      provider.select(
        (s) => (
          isExpanded: s.isExpanded,
          showPoll: s.showPoll,
          pollOptions: s.pollOptions,
          pollProblem: s.pollProblem,
          media: s.media,
          error: s.error,
          submitting: s.submitting,
        ),
      ),
    );
    final notifier = ref.read(provider.notifier);
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final colors = context.colors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    _syncAnimations(
      isExpanded: layout.isExpanded,
      showPoll: layout.showPoll,
      pollOptions: layout.pollOptions,
      media: layout.media,
      reduced: disableAnimations,
    );

    final showExpandedBody =
        layout.isExpanded || _expandCtrl.isAnimating || _expandCtrl.value > 0.001;
    final showPollSection =
        layout.showPoll || _pollCtrl.isAnimating || _pollCtrl.value > 0.001;
    final showMediaSection = layout.media.isNotEmpty ||
        ((_mediaCtrl.isAnimating || _mediaCtrl.value > 0.001) && _retainedMedia.isNotEmpty);
    final pollOptionsToRender =
        layout.showPoll ? layout.pollOptions : _retainedPollOptions;
    final mediaToRender =
        layout.media.isNotEmpty ? layout.media : _retainedMedia;

    // Built ONCE per structural state change — never rebuilt on keystrokes,
    // keyboard ticks, or spring animation frames!
    final topRow = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: !layout.isExpanded ? _expandAndFocus : _focusNode.requestFocus,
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
                ignoring: !layout.isExpanded,
                child: MentionInput(
                  controller: _textController,
                  focusNode: _focusNode,
                  placeholder:
                      layout.showPoll ? 'Ask a question?' : "What's on your mind?",
                  minLines: 1,
                  maxLines: 8,
                  maxLength: postMaxLength,
                  enabled: !layout.submitting,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  // The Post button under the text stays above the keyboard.
                  scrollPadding: EdgeInsets.fromLTRB(20, 20, 20, 100 + MediaQuery.paddingOf(context).bottom),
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
            _SmoothRevealBox(
              animation: _mediaCtrl,
              fadeContent: true,
              child: RepaintBoundary(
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
            _SmoothRevealBox(
              animation: _pollCtrl,
              fadeContent: true,
              child: RepaintBoundary(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PollEditor(
                    options: pollOptionsToRender,
                    problem: layout.pollProblem,
                    enabled: !layout.submitting,
                    onOptionChanged: notifier.updatePollOption,
                    onAddOption: notifier.addPollOption,
                    onRemoveOption: notifier.removePollOption,
                    onClosePoll: notifier.togglePoll,
                  ),
                ),
              ),
            ),
          if (layout.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                layout.error!,
                style: MeetifyyFonts.interStyle(
                  size: 12.6,
                  weight: FontWeight.w500,
                  color: colors.danger,
                ),
              ),
            ),
          // Tight action row directly under the text input (no divider line).
          // Its labels (the count pill, Post) grow to 1.5x: past that the row of
          // fixed pills would overflow the card (D-099). The row comes and
          // goes with the card's edge (see [_actionsFade]).
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: FadeTransition(
              opacity: _actionsFade,
              child: MatrixTransition(
                animation: _expandCtrl,
                onTransform: _rideEdge,
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      ScaleTransition(
                        scale: _grow[0],
                        child: _ComposerToolButton(
                          icon: MeetifyyIcons.image,
                          semanticLabel: 'Attach image',
                          active: layout.media.any((m) => !m.isVideo),
                          enabled: !layout.submitting &&
                              layout.media.length < maxPostMediaItems,
                          onTap: () => unawaited(notifier.pickAndAttachImage()),
                        ),
                      ),
                      const SizedBox(width: 4),
                      ScaleTransition(
                        scale: _grow[1],
                        child: _ComposerToolButton(
                          icon: MeetifyyIcons.video,
                          semanticLabel: 'Attach video',
                          active: layout.media.any((m) => m.isVideo),
                          enabled: !layout.submitting &&
                              layout.media.length < maxPostMediaItems,
                          onTap: () => unawaited(notifier.pickAndAttachVideo()),
                        ),
                      ),
                      const SizedBox(width: 4),
                      ScaleTransition(
                        scale: _grow[2],
                        child: _ComposerToolButton(
                          icon: MeetifyyIcons.barChart2,
                          semanticLabel: 'Toggle poll',
                          active: layout.showPoll,
                          enabled: !layout.submitting,
                          onTap: notifier.togglePoll,
                        ),
                      ),
                      const Spacer(),
                      ScaleTransition(
                        scale: _grow[3],
                        child: _ComposerSubmitCluster(
                          provider: provider,
                          onSubmit: _submit,
                        ),
                      ),
                    ],
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final cardContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        topRow,
        if (showExpandedBody)
          _SmoothRevealBox(
            animation: _expandCtrl,
            fadeContent: false,
            child: IgnorePointer(
              ignoring: !layout.isExpanded,
              child: expandedBody,
            ),
          ),
      ],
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
          if (layout.isExpanded) {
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

/// Isolated submit cluster so typing text rebuilds only the character ring and
/// Post button — zero rebuilds of [PostComposer], [MentionInput], or the card.
class _ComposerSubmitCluster extends ConsumerWidget {
  const _ComposerSubmitCluster({
    required this.provider,
    required this.onSubmit,
  });

  final NotifierProvider<PostComposerController, PostComposerState> provider;
  final Future<void> Function() onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final submit = ref.watch(
      provider.select(
        (s) => (
          content: s.content,
          canSubmit: s.canSubmit,
          submitting: s.submitting,
        ),
      ),
    );
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (submit.content.isNotEmpty) ...[
          _CharacterLimitRing(
            limit: evaluateTextLimit(
              submit.content,
              maxLength: postMaxLength,
              warnAt: postWarnAt,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Pressable(
          enabled: submit.canSubmit,
          onTap: () => unawaited(onSubmit()),
          semanticLabel: 'Publish post',
          child: Opacity(
            opacity: submit.canSubmit ? 1.0 : 0.45,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 17),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(Radii.full),
              ),
              alignment: Alignment.center,
              child: submit.submitting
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
    );
  }
}

/// Reveals [child] vertically at constant width constraints (so Flutter skips
/// child relayout on every spring frame) with zero layers at rest and purely
/// GPU-composited scissor clip (plus optional opacity fade) while `0 < v < 1`.
class _SmoothRevealBox extends SingleChildRenderObjectWidget {
  const _SmoothRevealBox({
    required this.animation,
    required this.fadeContent,
    required super.child,
  });

  final Animation<double> animation;
  final bool fadeContent;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSmoothRevealBox(animation: animation, fadeContent: fadeContent);

  @override
  void updateRenderObject(BuildContext context, _RenderSmoothRevealBox renderObject) => renderObject
    ..animation = animation
    ..fadeContent = fadeContent;
}

class _RenderSmoothRevealBox extends RenderShiftedBox {
  _RenderSmoothRevealBox({
    required this._animation,
    required this._fadeContent,
  }) : super(null);

  Animation<double> _animation;
  set animation(Animation<double> value) {
    if (identical(_animation, value)) return;
    if (attached) _animation.removeListener(_onTick);
    _animation = value;
    if (attached) _animation.addListener(_onTick);
    _onTick();
  }

  bool _fadeContent;
  set fadeContent(bool value) {
    if (_fadeContent == value) return;
    _fadeContent = value;
    markNeedsPaint();
  }

  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();
  final LayerHandle<OpacityLayer> _opacityLayer = LayerHandle<OpacityLayer>();
  bool _wasCompositing = false;

  bool get _isAnimating {
    final v = _animation.value;
    return v > 0.001 && v < 0.999;
  }

  @override
  bool get alwaysNeedsCompositing => _isAnimating;

  void _onTick() {
    final nextCompositing = _isAnimating;
    if (nextCompositing != _wasCompositing) {
      _wasCompositing = nextCompositing;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _wasCompositing = _isAnimating;
    _animation.addListener(_onTick);
  }

  @override
  void detach() {
    _animation.removeListener(_onTick);
    super.detach();
  }

  @override
  void dispose() {
    _releaseLayers();
    super.dispose();
  }

  void _releaseLayers() {
    _clipLayer.layer = null;
    _opacityLayer.layer = null;
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    // Constant width constraints: child skips relayout across all spring frames.
    child.layout(
      BoxConstraints(
        minWidth: constraints.minWidth,
        maxWidth: constraints.maxWidth,
      ),
      parentUsesSize: true,
    );
    final v = _animation.value.clamp(0.0, 1.0);
    size = constraints.constrain(Size(child.size.width, child.size.height * v));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null || !(Offset.zero & size).contains(position)) return false;
    return child.hitTest(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final v = _animation.value.clamp(0.0, 1.0);
    if (v <= 0.001 || size.height <= 0.0) {
      _releaseLayers();
      return;
    }
    if (v >= 0.999) {
      _releaseLayers();
      context.paintChild(child, offset);
      return;
    }

    final alpha = _fadeContent ? Color.getAlphaFromOpacity(v) : 255;
    if (alpha == 0) {
      _releaseLayers();
      return;
    }

    // Only the moving bottom edge cuts: the action row drifts in from above.
    // `pushClipRect` moves the rectangle by `offset` itself.
    _clipLayer.layer = context.pushClipRect(
      true,
      offset,
      Rect.fromLTRB(0, -48, size.width, size.height),
      (ctx, off) {
        if (alpha == 255) {
          _opacityLayer.layer = null;
          ctx.paintChild(child, off);
          return;
        }
        _opacityLayer.layer = ctx.pushOpacity(
          off,
          alpha,
          (c, o) => c.paintChild(child, o),
          oldLayer: _opacityLayer.layer,
        );
      },
      oldLayer: _clipLayer.layer,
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
                ? colors.primarySoft
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(Radii.full),
          ),
          alignment: Alignment.center,
          child: MeetifyyIcon(
            icon,
            size: 19,
            strokeWidth: 1.9,
            color: active ? colors.primaryInk : colors.iconBase,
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
        : (limit.isNearLimit ? const Color(0xFFF59E0B) : colors.primaryInk);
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
