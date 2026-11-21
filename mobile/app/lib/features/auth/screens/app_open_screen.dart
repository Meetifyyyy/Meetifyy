import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/lifecycle/first_frame_gate.dart';
import '../../../core/lifecycle/launch_marks.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';
import '../../../core/system_ui/system_bars.dart';
import '../application/signup_controller.dart';
import '../widgets/open_screen_motion.dart';
import '../widgets/open_screen_palette.dart';

/// The app's first screen when signed out (mobile/AppOpenScreen.jsx +
/// .module.css + openScreenMotion.js): three slides that turn on their own
/// every 4 s or by swipe, each with a headline whose accent word gets a
/// hand-drawn underline, a fanned stack of three photos with a badge, and four
/// tiles; ambient blobs that travel as the slides turn; page dots; "Create
/// your account" and "Log in".
///
/// Leaving fades the content out (170 ms), then opens the next screen with no
/// page motion, as the web navigates; coming back plays the entrance again.
class AppOpenScreen extends ConsumerStatefulWidget {
  const AppOpenScreen({super.key});

  /// The screen fades in once per launch, with the splash's exit; later
  /// visits only play the entrance.
  static bool _launchFadeDone = false;

  @override
  ConsumerState<AppOpenScreen> createState() => _AppOpenScreenState();
}

class _Slide {
  const _Slide({
    required this.id,
    required this.headline,
    required this.sub,
    required this.badge,
    required this.badgeIcon,
    required this.photos,
    required this.tiles,
  });

  final String id;

  /// Lines of (text, isAccent) parts; each line never wraps.
  final List<List<(String, bool)>> headline;
  final String sub;
  final String badge;
  final IconPathData badgeIcon;

  /// Asset path and CSS `object-position` (x %, y %).
  final List<(String, double, double)> photos;
  final List<(String, IconPathData)> tiles;
}

const _photoDir = 'assets/images/open';

const _slides = [
  _Slide(
    id: 'people',
    headline: [
      [('Find your ', false), ('people', true)],
      [('on campus.', false)],
    ],
    sub: 'Join communities, meet classmates and make friends who get your world.',
    badge: 'Meet your people',
    badgeIcon: MeetifyyIcons.heroUsersSolid,
    photos: [
      ('$_photoDir/grass-friends.webp', 50, 45),
      ('$_photoDir/friends-laugh.webp', 50, 28),
      ('$_photoDir/holi-crowd.webp', 50, 40),
    ],
    tiles: [
      ('Communities', MeetifyyIcons.heroUserGroupSolid),
      ('Friends', MeetifyyIcons.heroUsersSolid),
      ('Chats', MeetifyyIcons.heroChatBubbleLeftRightSolid),
      ('Campus', MeetifyyIcons.heroAcademicCapSolid),
    ],
  ),
  _Slide(
    id: 'events',
    headline: [
      [('Never miss', false)],
      [('what’s ', false), ('happening', true), ('.', false)],
    ],
    sub: 'Fests, meetups and open mics on your campus, all in one place.',
    badge: 'Catch an event',
    badgeIcon: MeetifyyIcons.heroCalendarDaysSolid,
    photos: [
      ('$_photoDir/fest-paint.webp', 50, 30),
      ('$_photoDir/stage-lights.webp', 50, 30),
      ('$_photoDir/concert-crowd.webp', 50, 58),
    ],
    tiles: [
      ('Events', MeetifyyIcons.heroCalendarDaysSolid),
      ('Fests', MeetifyyIcons.heroSparklesSolid),
      ('Meetups', MeetifyyIcons.heroMapPinSolid),
      ('Reminders', MeetifyyIcons.heroBellSolid),
    ],
  ),
  _Slide(
    id: 'plans',
    headline: [
      [('Make a ', false), ('plan', true), (',', false)],
      [('bring your crew.', false)],
    ],
    sub: 'Start an activity, invite your crew, or find someone to join in today.',
    badge: 'Join a game',
    badgeIcon: MeetifyyIcons.heroBoltSolid,
    photos: [
      ('$_photoDir/cricket.webp', 42, 50),
      ('$_photoDir/chai.webp', 50, 55),
      ('$_photoDir/laptop-pair.webp', 40, 35),
    ],
    tiles: [
      ('Activities', MeetifyyIcons.heroBoltSolid),
      ('Crews', MeetifyyIcons.heroUserGroupSolid),
      ('Match', MeetifyyIcons.heroHeartSolid),
      ('Chat', MeetifyyIcons.heroChatBubbleLeftRightSolid),
    ],
  ),
];

/// CSS `clamp(min, preferred, max)`.
double _clamp(double min, double preferred, double max) => math.max(min, math.min(preferred, max));

/// `.enter` keyframes: 560 ms, cubic-bezier(0.2, 0.85, 0.2, 1), per-element delay.
const _enterCurve = Cubic(0.2, 0.85, 0.2, 1);
const _enterLength = Duration(milliseconds: 560);
const _enterTotal = Duration(milliseconds: 740);

/// The display text is sized to the window, not the font setting, on the web;
/// here it follows the system text size up to these caps so the slide still
/// fits (D-022).
const _displayTextCap = 1.3;
const _bodyTextCap = 1.5;

class _AppOpenScreenState extends ConsumerState<AppOpenScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final OpenScreenPager _pager;
  late final AnimationController _screenFade;
  late final CurvedAnimation _screenFadeCurve;
  late final AnimationController _enter;
  late final List<CurvedAnimation> _enterCurves;
  late final List<AnimationController> _underlines;
  final List<bool> _seen = [true, false, false];
  bool _leaving = false;
  bool _warmed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pager = OpenScreenPager(vsync: this, count: _slides.length, onTarget: _markSeen);
    _screenFade = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
    _screenFadeCurve = CurvedAnimation(parent: _screenFade, curve: Curves.easeOut);
    _enter = AnimationController(vsync: this, duration: _enterTotal);
    _enterCurves = [
      for (final delayMs in const [0, 120, 180])
        CurvedAnimation(
          parent: _enter,
          curve: Interval(
            delayMs / _enterTotal.inMilliseconds,
            (delayMs + _enterLength.inMilliseconds) / _enterTotal.inMilliseconds,
            curve: _enterCurve,
          ),
        ),
    ];
    // `.seen .underline`: draws over 520 ms after a 420 ms delay.
    _underlines = [
      for (var i = 0; i < _slides.length; i++) AnimationController(vsync: this, duration: const Duration(milliseconds: 940)),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    _pager.reduceMotion = reduce;
    if (_enter.isDismissed && !_enter.isAnimating) _playEntrance(reduce: reduce);
    if (!_warmed) {
      _warmed = true;
      _pager.start();
      _warm();
      unawaited(_checkSignupResume());
    }
  }

  Future<void> _checkSignupResume() async {
    try {
      if (!mounted) return;
      if (ref.read(sessionStatusProvider) != SessionStatus.signedOut) return;
      final resume = await ref.read(signupResumeStoreProvider).take();
      if (!mounted || resume == null) return;
      if (ref.read(sessionStatusProvider) != SessionStatus.signedOut) return;
      ref.read(pendingSignupResumeProvider.notifier).setResume(resume);
      context.go(Routes.signup);
    } catch (_) {
      // MissingPluginException in isolated widget tests or storage issues: open normally.
    }
  }

  void _playEntrance({required bool reduce}) {
    if (reduce) {
      _screenFade.value = 1;
      _enter.value = 1;
      for (var i = 0; i < _slides.length; i++) {
        if (_seen[i]) _underlines[i].value = 1;
      }
      return;
    }
    if (AppOpenScreen._launchFadeDone) {
      _screenFade.value = 1;
    } else {
      AppOpenScreen._launchFadeDone = true;
      unawaited(_screenFade.forward());
    }
    unawaited(_enter.forward(from: 0));
    for (var i = 0; i < _slides.length; i++) {
      if (_seen[i]) unawaited(_underlines[i].forward(from: 0));
    }
  }

  /// Decodes the sign-in background ahead of need at the exact width drawn by
  /// AuthShell so the slide push never uploads or decodes mid-transition.
  void _warm() {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final w = (MediaQuery.sizeOf(context).width * dpr).round();
    final provider = ResizeImage.resizeIfNeeded(
      w > 0 ? w : null,
      null,
      const AssetImage('assets/images/auth/auth_bg.webp'),
    );
    unawaited(precacheImage(provider, context));
  }

  void _markSeen(int index) {
    if (_seen[index]) return;
    setState(() => _seen[index] = true);
    if (MediaQuery.disableAnimationsOf(context)) {
      _underlines[index].value = 1;
    } else {
      unawaited(_underlines[index].forward(from: 0));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _pager.active = state == AppLifecycleState.resumed && !_leaving;
  }

  Future<void> _leaveTo(String location) async {
    if (_leaving) return;
    _leaving = true;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_enter.isAnimating) _enter.stop();
    for (final u in _underlines) {
      if (u.isAnimating) u.stop();
    }
    _pager
      ..active = false
      ..pauseForCover();
    try {
      await context.openPage<void>(location, effect: PageEffect.slide, data: const OpenScreenOrigin());
    } finally {
      _leaving = false;
      if (mounted) {
        _pager
          ..active = true
          ..resumeFromCover();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pager.dispose();
    _screenFadeCurve.dispose();
    _screenFade.dispose();
    for (final c in _enterCurves) {
      c.dispose();
    }
    _enter.dispose();
    for (final c in _underlines) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = OpenScreenPalette.of(colors);
    final size = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final h = size.height;
    final gutter = _clamp(20, size.width * 0.06, 40);

    return SystemBarsRegion(
      child: ColoredBox(
        color: colors.surfaceScreen(size.width),
        child: RepaintBoundary(
          child: FadeTransition(
            opacity: _screenFadeCurve,
            child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(painter: _BlobPainter(_pager, palette.blob, _slides.length - 1)),
                ),
              ),
              Semantics(header: true, label: 'Meetifyy', child: const SizedBox.shrink()),
              Padding(
                padding: EdgeInsets.only(
                  top: viewPadding.top + _clamp(12, h * 0.024, 28),
                  bottom: viewPadding.bottom + _clamp(14, h * 0.026, 30),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: _Enter(
                        animation: _enterCurves[0],
                        child: _Pager(
                          pager: _pager,
                          seen: _seen,
                          underlines: _underlines,
                          palette: palette,
                          gutter: gutter,
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: gutter),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Enter(animation: _enterCurves[1], child: _Dots(pager: _pager, palette: palette)),
                          _Enter(
                            animation: _enterCurves[2],
                            child: _Actions(
                              palette: palette,
                              onSignup: () => unawaited(_leaveTo(Routes.signup)),
                              onLogin: () => unawaited(_leaveTo(Routes.login)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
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

/// What a screen opened from here receives, so it can play its own entrance
/// (`state.fromOpenScreen` on the web).
class OpenScreenOrigin {
  const OpenScreenOrigin();
}

/// `.enter`: rises 14 px and fades in.
class _Enter extends StatelessWidget {
  const _Enter({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, cachedChild) {
        final v = animation.value;
        if (v >= 1.0) return cachedChild!;
        return Opacity(
          opacity: v.clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(0, 14 * (1 - v)), child: cachedChild),
        );
      },
    );
  }
}

/// The three blobs, painted where the pager says they are.
class _BlobPainter extends CustomPainter {
  _BlobPainter(this.pager, this.color, this.last) : super(repaint: pager);

  final OpenScreenPager pager;
  final Color color;
  final int last;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    for (final blob in OpenScreenMotion.blobsAt(pager.position, size, last)) {
      canvas.drawCircle(blob.centre, blob.radius, paint);
    }
  }

  @override
  bool shouldRepaint(_BlobPainter old) => old.color != color || old.pager != pager;
}

/// The slide track, dragged and sprung by the pager.
class _Pager extends StatelessWidget {
  const _Pager({
    required this.pager,
    required this.seen,
    required this.underlines,
    required this.palette,
    required this.gutter,
  });

  final OpenScreenPager pager;
  final List<bool> seen;
  final List<AnimationController> underlines;
  final OpenScreenPalette palette;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: pager.pointerDown,
          onPointerMove: (e) => pager.pointerMove(e, width),
          onPointerUp: (e) => pager.pointerUp(e, width),
          onPointerCancel: (e) => pager.pointerCancel(e, width),
          child: ClipRect(
            child: ListenableBuilder(
              listenable: pager,
              builder: (context, _) {
                final p = pager.position;
                return Stack(
                  children: [
                    for (var n = 0; n < _slides.length; n++)
                      if ((n - p).abs() < 1.5)
                        Positioned(
                          left: (n - p) * width,
                          top: 0,
                          width: width,
                          bottom: 0,
                          child: ExcludeSemantics(
                            excluding: n != pager.index,
                            child: _Panel(
                              slide: _slides[n],
                              index: n,
                              underline: underlines[n],
                              palette: palette,
                              gutter: gutter,
                              stageShift: (p - n) * OpenScreenMotion.stageParallax * windowWidth,
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// One slide: copy, photo stage, tiles (`.panel`). The stage takes what is
/// left, never less than 130 px; past that the panel clips, as on the web.
class _Panel extends StatelessWidget {
  const _Panel({
    required this.slide,
    required this.index,
    required this.underline,
    required this.palette,
    required this.gutter,
    required this.stageShift,
  });

  final _Slide slide;
  final int index;
  final AnimationController underline;
  final OpenScreenPalette palette;
  final double gutter;
  final double stageShift;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return RepaintBoundary(
      child: Semantics(
        container: true,
        label: '${index + 1} of ${_slides.length}',
        child: ClipRect(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: CustomMultiChildLayout(
              delegate: _PanelLayout(minStage: 130),
              children: [
                LayoutId(
                  id: _PanelPart.copy,
                  child: Padding(
                    padding: EdgeInsets.only(top: _clamp(22, h * 0.065, 72)),
                    child: _Copy(slide: slide, underline: underline, palette: palette),
                  ),
                ),
                LayoutId(
                  id: _PanelPart.stage,
                  child: Transform.translate(
                    offset: Offset(stageShift, 0),
                    child: _Stage(slide: slide, index: index, palette: palette),
                  ),
                ),
                LayoutId(
                  id: _PanelPart.tiles,
                  child: Padding(
                    padding: EdgeInsets.only(top: _clamp(10, h * 0.02, 20), bottom: _clamp(4, h * 0.01, 10)),
                    child: _Tiles(slide: slide, palette: palette),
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

enum _PanelPart { copy, stage, tiles }

class _PanelLayout extends MultiChildLayoutDelegate {
  _PanelLayout({required this.minStage});

  final double minStage;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints(maxWidth: size.width);
    final copy = layoutChild(_PanelPart.copy, loose);
    final tiles = layoutChild(_PanelPart.tiles, BoxConstraints.tightFor(width: size.width));
    final stageHeight = math.max(minStage, size.height - copy.height - tiles.height);
    layoutChild(_PanelPart.stage, BoxConstraints.tight(Size(size.width, stageHeight)));
    positionChild(_PanelPart.copy, Offset.zero);
    positionChild(_PanelPart.stage, Offset(0, copy.height));
    positionChild(_PanelPart.tiles, Offset(0, copy.height + stageHeight));
  }

  @override
  bool shouldRelayout(_PanelLayout old) => old.minStage != minStage;
}

/// Headline (lines never wrap) and the line under it.
class _Copy extends StatelessWidget {
  const _Copy({required this.slide, required this.underline, required this.palette});

  final _Slide slide;
  final AnimationController underline;
  final OpenScreenPalette palette;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = MediaQuery.sizeOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    // font-size: min(10.4vw, 5.1dvh, 3.6rem), 800, line-height 1.08, -0.04em.
    final headlineSize = math.min(size.width * 0.104, math.min(size.height * 0.051, 57.6));
    final headline = MeetifyyFonts.interStyle(
      size: headlineSize,
      weight: FontWeight.w800,
      height: 1.08,
      letterSpacingEm: -0.04,
      color: colors.textMain,
    );
    // font-size: min(4.25vw, 2.15dvh, 1.12rem), 500, line-height 1.48, -0.005em.
    final subSize = math.min(size.width * 0.0425, math.min(size.height * 0.0215, 17.92));
    final sub = MeetifyyFonts.interStyle(
      size: subSize,
      weight: FontWeight.w500,
      height: 1.48,
      letterSpacingEm: -0.005,
      color: colors.textMuted,
    );
    final subMaxWidth = _chWidth(sub, scaler.clamp(maxScaleFactor: _bodyTextCap)) * 30;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: _displayTextCap,
          child: Semantics(
            header: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in slide.headline)
                  Text.rich(
                    TextSpan(
                      children: [
                        for (final (text, accent) in line)
                          if (accent)
                            WidgetSpan(
                              alignment: PlaceholderAlignment.baseline,
                              baseline: TextBaseline.alphabetic,
                              child: _AccentWord(text: text, style: headline.copyWith(color: palette.accent), progress: underline),
                            )
                          else
                            TextSpan(text: text),
                      ],
                    ),
                    style: headline,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
              ],
            ),
          ),
        ),
        SizedBox(height: _clamp(10, size.height * 0.019, 18)),
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: _bodyTextCap,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: subMaxWidth),
            child: Text(slide.sub, style: sub),
          ),
        ),
      ],
    );
  }

  /// CSS `ch`: the advance of "0" in the style.
  static double _chWidth(TextStyle style, TextScaler scaler) {
    final painter = TextPainter(text: TextSpan(text: '0', style: style), textDirection: TextDirection.ltr, textScaler: scaler)
      ..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

/// The accent word with its hand-drawn underline, drawn from the left when
/// the slide is first seen (`.underline`, `draw` keyframes).
class _AccentWord extends StatefulWidget {
  const _AccentWord({required this.text, required this.style, required this.progress});

  final String text;
  final TextStyle style;
  final Animation<double> progress;

  static const _drawCurve = Cubic(0.3, 0.7, 0.2, 1);

  @override
  State<_AccentWord> createState() => _AccentWordState();
}

class _AccentWordState extends State<_AccentWord> {
  late CurvedAnimation _draw = _createDraw(widget.progress);

  CurvedAnimation _createDraw(Animation<double> parent) => CurvedAnimation(
        parent: parent,
        curve: const Interval(420 / 940, 1, curve: _AccentWord._drawCurve),
      );

  @override
  void didUpdateWidget(_AccentWord oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) {
      _draw.dispose();
      _draw = _createDraw(widget.progress);
    }
  }

  @override
  void dispose() {
    _draw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _UnderlinePainter(
        _draw,
        widget.style.color!,
        (widget.style.fontSize ?? 16) * MediaQuery.textScalerOf(context).scale(1),
      ),
      child: Text(widget.text, style: widget.style, softWrap: false),
    );
  }
}

class _UnderlinePainter extends CustomPainter {
  _UnderlinePainter(this.progress, this.color, this.em) : super(repaint: progress);

  final Animation<double> progress;
  final Color color;
  final double em;

  /// `M3 9.5C38 3 82 12.5 122 6.5C150 2.5 178 5.5 197 8.5` in a 200 × 14 box.
  static const List<(double, double)> _points = [
    (3, 9.5), (38, 3), (82, 12.5), (122, 6.5), (150, 2.5), (178, 5.5), (197, 8.5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    if (t <= 0) return;
    // left −1 %, width 102 %, bottom −0.2em, height 0.3em; scaleX from the left.
    final left = -0.01 * size.width;
    final width = 1.02 * size.width * t;
    final top = size.height + 0.2 * em - 0.3 * em;
    final height = 0.3 * em;
    Offset at(int i) => Offset(left + _points[i].$1 / 200 * width, top + _points[i].$2 / 14 * height);
    final path = Path()
      ..moveTo(at(0).dx, at(0).dy)
      ..cubicTo(at(1).dx, at(1).dy, at(2).dx, at(2).dy, at(3).dx, at(3).dy)
      ..cubicTo(at(4).dx, at(4).dy, at(5).dx, at(5).dy, at(6).dx, at(6).dy);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_UnderlinePainter old) => old.color != color || old.em != em || old.progress != progress;
}

/// The fanned photos (`.stage`, `.card`): the front card tilted −3°, the two
/// behind it shifted 38 %, tilted and scaled to 0.78 under a veil; the badge
/// sits on the front card's top edge.
class _Stage extends StatelessWidget {
  const _Stage({required this.slide, required this.index, required this.palette});

  final _Slide slide;
  final int index;
  final OpenScreenPalette palette;

  /// Photos already asked for, at a decode width (`asset@width`).
  static final _requested = <String>{};

  /// Decodes this slide's photos and the next slide's at the width they are
  /// drawn (the same image-cache key [Image.asset] with `cacheWidth` uses), so
  /// a slide never shows a card without its photo. The first slide's photos
  /// hold the app's first frame (FirstFrameGate) and, once shown, mark the
  /// launch fully drawn.
  void _decode(BuildContext context, int width) {
    final front = <Future<void>>[];
    for (final n in [index, index + 1]) {
      if (n >= _slides.length) continue;
      for (final photo in _slides[n].photos) {
        if (!_requested.add('${photo.$1}@$width')) continue;
        final ready = precacheImage(ResizeImage(AssetImage(photo.$1), width: width), context);
        if (n == 0 && index == 0) front.add(ready);
      }
    }
    if (front.isEmpty) return;
    final all = Future.wait(front).then((_) {});
    FirstFrameGate.waitFor(all);
    // Fully drawn once every front photo is decoded and the frame showing them
    // is on screen (not merely built behind the held first frame).
    unawaited(all.whenComplete(() => FirstFrameGate.afterFirstFrameShown(() => LaunchMarks.fullyDrawn('opening'))));
  }

  static const _fan = [
    // front
    (dx: 0.0, dy: 0.0, degrees: -3.0, scale: 1.0),
    // right
    (dx: 0.38, dy: 0.04, degrees: 6.0, scale: 0.78),
    // left
    (dx: -0.38, dy: 0.04, degrees: -7.0, scale: 0.78),
  ];

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final cw = math.min(0.6 * w, 0.94 * h);
        final ch = cw / 1.22;
        if (cw > 0) _decode(context, (cw * dpr).round());
        final left = w / 2 - cw / 2;
        final top = h / 2 + 12 - ch / 2;
        Widget card(int i) {
          final fan = _fan[i];
          final photo = slide.photos[i];
          return Positioned(
            left: left,
            top: top,
            width: cw,
            height: ch,
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..translateByDouble(fan.dx * cw, fan.dy * ch, 0, 1)
                ..rotateZ(fan.degrees * math.pi / 180)
                ..scaleByDouble(fan.scale, fan.scale, 1, 1),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: _Photo(
                      asset: photo.$1,
                      alignment: Alignment(photo.$2 / 50 - 1, photo.$3 / 50 - 1),
                      cacheWidth: (cw * dpr).round(),
                      dimmed: i != 0,
                      palette: palette,
                    ),
                  ),
                  if (i == 0)
                    Positioned(
                      top: 0,
                      left: 0.06 * cw,
                      child: FractionalTranslation(
                        translation: const Offset(0, -0.5),
                        child: Transform.rotate(
                          angle: -4 * math.pi / 180,
                          child: _Badge(text: slide.badge, icon: slide.badgeIcon),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }

        return ExcludeSemantics(
          child: Stack(clipBehavior: Clip.none, children: [card(2), card(1), card(0)]),
        );
      },
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({
    required this.asset,
    required this.alignment,
    required this.cacheWidth,
    required this.dimmed,
    required this.palette,
  });

  final String asset;
  final Alignment alignment;
  final int cacheWidth;
  final bool dimmed;
  final OpenScreenPalette palette;

  static const _radius = BorderRadius.all(Radius.circular(26));

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: palette.blob, borderRadius: _radius, boxShadow: palette.cardShadow),
      // The 1.5 px inner line sits above the photo and its veil (`::before`).
      position: DecorationPosition.background,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: _radius,
          border: Border.all(color: palette.cardLine, width: 1.5),
        ),
        child: ClipRRect(
          borderRadius: _radius,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                asset,
                fit: BoxFit.cover,
                alignment: alignment,
                cacheWidth: cacheWidth,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
              ),
              if (dimmed) ColoredBox(color: palette.dim),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.icon});

  final String text;
  final IconPathData icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _displayTextCap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(11, 8, 14, 8),
        decoration: BoxDecoration(
          color: colors.brandPrimary,
          borderRadius: BorderRadius.circular(Radii.full),
          boxShadow: OpenScreenPalette.badgeShadow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeetifyyIcon(icon, size: 16, color: const Color(0xFFFFFFFF)),
            const SizedBox(width: 6),
            Text(
              text,
              softWrap: false,
              style: MeetifyyFonts.interStyle(
                size: 12.8,
                weight: FontWeight.w700,
                letterSpacingEm: -0.005,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The four tiles under the photos (`.tiles`).
class _Tiles extends StatelessWidget {
  const _Tiles({required this.slide, required this.palette});

  final _Slide slide;
  final OpenScreenPalette palette;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = MediaQuery.sizeOf(context);
    final h = size.height;
    final gap = _clamp(6, size.width * 0.02, 10);
    final iconSize = _clamp(22, h * 0.031, 28);
    final labelSize = math.min(size.width * 0.0285, math.min(h * 0.018, 12.48));
    final label = MeetifyyFonts.interStyle(
      size: labelSize,
      weight: FontWeight.w600,
      height: 1.2,
      letterSpacingEm: -0.01,
      color: colors.textMain,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _displayTextCap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < slide.tiles.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Expanded(
              child: Container(
                padding: EdgeInsets.symmetric(vertical: _clamp(9, h * 0.016, 15), horizontal: 2),
                decoration: BoxDecoration(
                  color: palette.tileBackground,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: palette.tileLine),
                  boxShadow: palette.tileShadow,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MeetifyyIcon(slide.tiles[i].$2, size: iconSize, color: palette.accent),
                    SizedBox(height: _clamp(5, h * 0.009, 9)),
                    Text(slide.tiles[i].$1, style: label, textAlign: TextAlign.center, maxLines: 1, softWrap: false),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Page dots: 26 px targets with an 8 px dot; the active one is the accent
/// colour at 1.35×, eased over 240 ms.
class _Dots extends StatelessWidget {
  const _Dots({required this.pager, required this.palette});

  final OpenScreenPager pager;
  final OpenScreenPalette palette;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    const duration = Duration(milliseconds: 240);
    return Padding(
      padding: EdgeInsets.only(top: _clamp(2, h * 0.008, 8)),
      child: ListenableBuilder(
        listenable: pager,
        builder: (context, _) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < _slides.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Semantics(
                button: true,
                selected: i == pager.index,
                label: 'Show slide ${i + 1} of ${_slides.length}: ${_slides[i].badge}',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => pager.goTo(i),
                  child: SizedBox.square(
                    dimension: 26,
                    child: Center(
                      child: AnimatedScale(
                        scale: i == pager.index ? 1.35 : 1,
                        duration: duration,
                        curve: Motion.ease,
                        child: AnimatedContainer(
                          duration: duration,
                          curve: Motion.ease,
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i == pager.index ? palette.accent : palette.dot,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Create your account" and "Log in".
class _Actions extends StatelessWidget {
  const _Actions({required this.palette, required this.onSignup, required this.onLogin});

  final OpenScreenPalette palette;
  final VoidCallback onSignup;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final h = MediaQuery.sizeOf(context).height;
    final height = _clamp(48, h * 0.07, 56);
    final label = MeetifyyFonts.interStyle(size: 16, weight: FontWeight.w700, letterSpacingEm: -0.005);
    const white = Color(0xFFFFFFFF);
    return Padding(
      padding: EdgeInsets.only(top: _clamp(4, h * 0.012, 12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pressable(
            onTap: onSignup,
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: colors.brandPrimary,
                borderRadius: BorderRadius.circular(Radii.full),
                boxShadow: palette.ctaShadow,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(child: Text('Create your account', style: label.copyWith(color: white), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 10),
                  const MeetifyyIcon(MeetifyyIcons.heroArrowRightSolid, size: 20, color: white),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Pressable(
            onTap: onLogin,
            builder: (context, pressed) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Motion.ease,
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: pressed ? palette.ghostPress : const Color(0x00000000),
                borderRadius: BorderRadius.circular(Radii.full),
                border: Border.all(color: palette.ghostLine, width: 1.5),
              ),
              alignment: Alignment.center,
              child: Text('Log in', style: label.copyWith(color: colors.textMain), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }
}
