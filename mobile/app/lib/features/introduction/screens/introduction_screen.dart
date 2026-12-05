import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../widgets/scenery.dart';
import '../widgets/slide_previews.dart';

/// [crowd] looks over the top of the preview. [edge] stands on the slide's left
/// edge, half of it on the slide before, so every slide shows a piece of the
/// next one; until then it waits [rise] of the height further up.
typedef _Slide = ({String title, String? text, String? crowd, String edge, double rise});

const List<_Slide> _slides = [
  (
    title: 'Your campus, all in one place.',
    text: 'People, posts and campus updates. Right here.',
    crowd: 'students-group',
    edge: 'university',
    rise: 0,
  ),
  (
    title: 'Your next conversation starts here.',
    text: 'Discover students. Connect. Say hello.',
    crowd: 'students-waving',
    edge: 'chat-bubble',
    rise: 0.54,
  ),
  (
    title: 'Find your people.',
    text: 'Join communities. Share what’s on your mind.',
    crowd: 'friends',
    edge: 'photo-share',
    rise: 0.47,
  ),
  (
    title: 'There’s always something happening.',
    text: 'Discover campus events and things to do.',
    crowd: null,
    edge: 'event-ticket',
    rise: 0.07,
  ),
  (title: 'You’re in. Make yourself at home.', text: null, crowd: null, edge: 'location-pin', rise: 0.07),
];

final int _last = _slides.length - 1;

/// The five slides, swiped or stepped through, over the whole screen
/// (`Introduction.jsx`). There is no way to close it: Back goes to the slide
/// before, and the last slide's button finishes it once [onFinish] has succeeded.
class IntroductionScreen extends StatefulWidget {
  const IntroductionScreen({super.key, required this.initialStep, required this.onStep, required this.onFinish});

  final int initialStep;
  final ValueChanged<int> onStep;
  final Future<void> Function() onFinish;

  @override
  State<IntroductionScreen> createState() => _IntroductionScreenState();
}

class _IntroductionScreenState extends State<IntroductionScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late int _step = widget.initialStep.clamp(0, _last);
  late final PageController _pages = PageController(initialPage: _step);
  late final AnimationController _sway = AnimationController(vsync: this, duration: const Duration(seconds: 5));

  /// The slides whose previews exist. The first one at once, the rest one by one
  /// while nothing else happens: never in the middle of a swipe.
  late final Set<int> _built = {_step};
  Timer? _builder;

  bool _finishing = false;
  bool _failed = false;

  /// How many slides in, with the part of one a swipe is at.
  double get _page => _pages.hasClients && _pages.position.hasContentDimensions ? _pages.page! : _step.toDouble();

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ready());
    final rest = [for (var i = 0; i < _slides.length; i++) if (i != _step) i]
      ..sort((a, b) => (a - _step).abs().compareTo((b - _step).abs()));
    _builder = Timer.periodic(const Duration(milliseconds: 80), (timer) {
      setState(() => _built.add(rest.removeAt(0)));
      if (rest.isEmpty) timer.cancel();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still) {
      _sway.stop();
    } else if (!_sway.isAnimating) {
      unawaited(_sway.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pages.dispose();
    _sway.dispose();
    _builder?.cancel();
    super.dispose();
  }

  /// Android sends the system Back here while there is a slide to go back to.
  void _ready() {
    if (mounted) NavigationNotification(canHandlePop: _step > 0).dispatch(context);
  }

  @override
  Future<bool> didPopRoute() async {
    if (_step == 0) return false;
    if (!_finishing) _go(_step - 1);
    return true;
  }

  void _go(int step) {
    if (_still) return _pages.jumpToPage(step);
    unawaited(_pages.animateToPage(step, duration: const Duration(milliseconds: 520), curve: Curves.easeInOutCubic));
  }

  void _onPage(int step) {
    setState(() {
      _step = step;
      _failed = false;
    });
    widget.onStep(step);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ready());
  }

  Future<void> _finish() async {
    setState(() {
      _finishing = true;
      _failed = false;
    });
    try {
      await widget.onFinish();
    } on ApiFailure {
      if (!mounted) return;
      setState(() {
        _finishing = false;
        _failed = true;
      });
    }
  }

  /// [child] moved by how many slides away slide [index] is: 0 on it, 1 on the
  /// one before.
  Widget _moved(int index, Widget child, Matrix4 Function(double d) move, {Alignment alignment = Alignment.center}) =>
      AnimatedBuilder(
        animation: _pages,
        builder: (context, child) =>
            Transform(transform: move(index - _page), alignment: alignment, child: child),
        child: RepaintBoundary(child: child),
      );

  /// The [n]th piece of slide [index]'s words: each rises into place a little
  /// after the one before it.
  Widget _rising(int index, int n, Widget child) => AnimatedBuilder(
        animation: _pages,
        builder: (context, child) {
          final away = _still ? 0.0 : (index - _page).abs();
          return Opacity(
            opacity: (1 - away * (1.3 + n * 0.25)).clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(0, away * (40 + n * 34)), child: child),
          );
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.viewPaddingOf(context);
    final controls = safe.bottom + 84;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemOverlays.onDark.copyWith(systemNavigationBarIconBrightness: Brightness.dark),
      child: ColoredBox(
        color: IntroColors.sky,
        child: LayoutBuilder(
          builder: (context, box) {
            final (w, h) = (box.maxWidth, box.maxHeight);
            // The friends on the last slide, and the sun behind them.
            final group = math.min(w * 0.82, h * 0.5);
            final feet = controls + h * 0.025;
            final sun = group * 1.12;
            final edge = math.min(w * 0.34, h * 0.19);
            return Stack(
              children: [
                Positioned(
                  left: (w - sun) / 2,
                  bottom: feet + (group - sun) / 2,
                  width: sun,
                  height: sun,
                  child: _moved(
                    _last,
                    const CustomPaint(painter: SunPainter()),
                    (d) => Matrix4.translationValues(0, d.abs() * h * 0.95, 0),
                  ),
                ),
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: HillsPainter(page: () => _page, sway: _sway, repaint: Listenable.merge([_pages, _sway])),
                    ),
                  ),
                ),
                for (var i = 0; i < _slides.length; i++)
                  Positioned.fill(
                    child: ExcludeSemantics(
                      excluding: i != _step,
                      child: _moved(
                        i,
                        i == _last
                            ? Stack(children: [
                                Positioned.fill(child: _buildWelcome(group, feet)),
                                Positioned(top: safe.top + 36, left: 0, right: 0, child: _buildWords(i, w)),
                              ])
                            : Padding(
                                padding: EdgeInsets.only(top: safe.top + 36, bottom: controls),
                                child: _buildSlide(i, w),
                              ),
                        (d) => Matrix4.translationValues(d * w, 0, 0),
                      ),
                    ),
                  ),
                for (final (i, slide) in _slides.indexed)
                  Positioned(
                    left: -edge / 2,
                    bottom: controls - 56,
                    width: edge,
                    height: edge,
                    child: ExcludeSemantics(
                      child: _moved(i, introImage(slide.edge), (d) {
                        // Swings down and to the left, larger on the way.
                        final way = d.clamp(0.0, 1.0);
                        final mid = 4 * way * (1 - way);
                        final scale = 1 - 0.15 * way + 0.7 * mid;
                        // Nothing beside the friends: the last one goes on, out of sight.
                        final leave = i == _last ? (1 - way) * edge : 0;
                        return Matrix4.translationValues(d * w + way * edge * 0.1 - leave, (mid * 0.05 - way * slide.rise) * h, 0)
                          ..rotateZ((8 - way * 26) * math.pi / 180)
                          ..scaleByDouble(scale, scale, 1, 1);
                      }),
                    ),
                  ),
                // Nothing to see: the pages that are swiped.
                PageView.builder(
                  controller: _pages,
                  physics: _finishing ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
                  onPageChanged: _onPage,
                  itemCount: _slides.length,
                  itemBuilder: (context, i) => const SizedBox.expand(),
                ),
                Positioned(
                  left: 22,
                  right: 22,
                  bottom: safe.bottom + 18,
                  child: _Controls(
                    step: _step,
                    failed: _failed,
                    onBack: _finishing ? null : () => _go(_step - 1),
                    onNext: _finishing ? null : (_step < _last ? () => _go(_step + 1) : () => unawaited(_finish())),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The words trail the slide a little.
  Widget _buildWords(int i, double width) {
    final slide = _slides[i];
    final text = slide.text;
    final size = math.min(width * 0.112, 60.0);
    return _moved(
      i,
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              container: true,
              header: true,
              liveRegion: true,
              label: slide.title,
              excludeSemantics: true,
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.15,
                child: Wrap(
                  spacing: size * 0.17,
                  children: [
                    for (final (n, word) in slide.title.split(' ').indexed)
                      _rising(
                        i,
                        n,
                        Text(
                          word,
                          style: MeetifyyFonts.interStyle(
                            size: size,
                            weight: FontWeight.w800,
                            height: 1,
                            letterSpacingEm: -0.045,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (text != null) ...[
              const SizedBox(height: 10),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.5,
                child: _rising(
                  i,
                  4,
                  Text(
                    text,
                    style: MeetifyyFonts.interStyle(
                      size: 14.5,
                      weight: FontWeight.w500,
                      height: 1.4,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      (d) => Matrix4.translationValues(_still ? 0 : d * width * 0.24, 0, 0),
    );
  }

  Widget _buildSlide(int i, double width) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildWords(i, width),
          Expanded(
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 28),
                  child: _built.contains(i)
                      ? PreviewScope(child: FittedBox(child: SizedBox(width: 350, child: _buildScene(i))))
                      : const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ],
      );

  Widget _buildWelcome(double group, double feet) => ExcludeSemantics(
        child: IgnorePointer(
          child: _built.contains(_last)
              ? PreviewScope(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: feet),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: _moved(
                        _last,
                        WelcomePreview(current: _step == _last, width: group),
                        (d) => Matrix4.diagonal3Values(1 - d.abs() * 0.3, 1 - d.abs() * 0.3, 1),
                        alignment: Alignment.bottomCenter,
                      ),
                    ),
                  ),
                )
              : const SizedBox.expand(),
        ),
      );

  Widget _buildScene(int i) {
    if (_slides[i].crowd case final crowd?) {
      // They duck behind the card while it is on its way.
      return Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          SizedBox(
            height: 185,
            child: _moved(i, introImage(crowd, fit: BoxFit.fitHeight), (d) => Matrix4.translationValues(d * 70, d.abs() * 166, 0)),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 101),
            child: _moved(
              i,
              switch (i) {
                0 => const CampusPreview(),
                1 => const ConversationPreview(),
                _ => const CommunitiesPreview(),
              },
              (d) => Matrix4.translationValues(d * 42, 0, 0)..rotateZ((d * 9 - 2) * math.pi / 180),
            ),
          ),
        ],
      );
    }
    // The next event in front; the others open out from behind it on arrival.
    Widget poster(EventPoster event, int side) => _moved(i, event, (d) {
          final open = 1 - math.min(1.0, d.abs());
          if (side == 0) return Matrix4.rotationZ((d * 14 - 3) * math.pi / 180);
          return Matrix4.translationValues(side * open * EventPoster.width * 0.58, EventPoster.height * 0.04, 0)
            ..rotateZ(side * open * 12 * math.pi / 180)
            ..scaleByDouble(0.86, 0.86, 1, 1);
        });
    return SizedBox(
      height: EventPoster.height + 24,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          poster(const EventPoster(index: 0), -1),
          poster(const EventPoster(index: 2), 1),
          poster(const EventPoster(index: 1), 0),
          Positioned(
            top: -14,
            right: 34,
            width: 64,
            child: Pop(shown: _step == i, delay: 0.2, child: introImage('emoji-love')),
          ),
        ],
      ),
    );
  }
}

/// Side by side: the arrow makes room for itself, and the button for its words.
class _Controls extends StatelessWidget {
  const _Controls({required this.step, required this.failed, required this.onBack, required this.onNext});

  final int step;
  final bool failed;
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  static const _white = Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) {
    final last = step == _last;
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 400);
    Widget label(String text, {required bool shown}) => AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: duration * 0.6,
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: MeetifyyFonts.interStyle(size: 17, weight: FontWeight.w700, color: _white),
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (failed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: _white, borderRadius: BorderRadius.circular(16)),
                child: Text(
                  'That didn’t go through. Please try again.',
                  style: MeetifyyFonts.interStyle(size: 14, weight: FontWeight.w600, height: 1.4, color: IntroColors.onHills),
                ),
              ),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              width: step == 0 ? 0 : 60,
              height: 50,
              clipBehavior: Clip.hardEdge,
              decoration: const BoxDecoration(),
              child: step == 0
                  ? null
                  : OverflowBox(
                      alignment: Alignment.centerLeft,
                      minWidth: 50,
                      maxWidth: 50,
                      child: Pressable(
                        onTap: onBack,
                        semanticLabel: 'Back',
                        child: Container(
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(color: _white, shape: BoxShape.circle),
                          child: const MeetifyyIcon(MeetifyyIcons.chevronLeft, size: 22, color: IntroColors.onHills),
                        ),
                      ),
                    ),
            ),
            Pressable(
              onTap: onNext,
              semanticLabel: last ? 'Let’s get started.' : 'Next',
              child: ExcludeSemantics(
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: last ? 194 : 108,
                  height: 50,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(color: IntroColors.sky, borderRadius: BorderRadius.circular(25)),
                  child: MediaQuery.withNoTextScaling(
                    child: OverflowBox(
                      maxWidth: 194,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [label('Next', shown: !last), label('Let’s get started.', shown: last)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
