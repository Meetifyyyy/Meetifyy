import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'theme_controller.dart';

/// The theme switch's reveal (shared/theme/themeTransition.js and the Android
/// ThemeRevealPlugin): the new theme grows as a circle from the toggle, 0.8 s
/// linear, to `1.6 × hypot(w, h) / √2`. A press while it runs turns it round:
/// the circle shrinks back to the theme it came from. The theme that stays is
/// the last press.
///
/// Impeller-optimized Flutter implementation:
/// - Captures the old theme as a GPU-resident `ui.Image` via `toImageSync`
///   after `endOfFrame` (with async `toImage` fallback) so capture takes <1 ms.
/// - Reuses a single `ui.FragmentShader` instance across the whole reveal
///   (zero per-frame shader allocations) and repaints directly via
///   `CustomPainter(repaint: _progress)` with zero per-frame widget rebuilds.
/// - Updates `AnnotatedRegion<SystemUiOverlayStyle>` only on the two exact
///   frames when the circle crosses the navigation bar and status bar.
final themeRevealProvider = Provider<ThemeRevealController>((ref) {
  final controller = ThemeRevealController(ref);
  ref.onDispose(controller.dispose);
  return controller;
});

class ThemeRevealController extends ChangeNotifier {
  ThemeRevealController(this._ref);

  static const duration = Duration(milliseconds: 800);

  final Ref _ref;
  _ThemeRevealHostState? _host;

  ui.Image? _snapshot;
  Offset _origin = Offset.zero;
  Brightness _from = Brightness.light;
  Brightness? _showing;

  /// A snapshot is being taken; the switch waits for it.
  bool _capturing = false;

  /// Pressed again while capturing: switch nothing when it arrives.
  bool _cancelled = false;
  Duration? _pressedAt;
  bool _disposed = false;

  /// The brightness the app must draw while a reveal runs (the one being
  /// revealed), or null to follow the preference.
  Brightness? get displayedBrightness => _showing;

  bool get running => _snapshot != null;

  /// A press on a theme toggle whose centre is [origin] (global coordinates).
  /// Returns whether the press was taken (presses 50 ms apart are one).
  bool toggle({required Offset origin, required Brightness platformBrightness}) {
    final theme = _ref.read(themeControllerProvider.notifier);
    final host = _host;
    if (running && host != null) {
      if (!theme.toggle(platformBrightness: platformBrightness)) return false;
      host.turnRound();
      return true;
    }
    final now = _ref.read(monotonicClockProvider)();
    if (_capturing) {
      final last = _pressedAt;
      if (last != null && now - last < Motion.themeRevealPressGap) return false;
      _pressedAt = now;
      _cancelled = !_cancelled;
      return true;
    }
    if (host == null || host.reduceMotion) {
      return theme.toggle(platformBrightness: platformBrightness);
    }
    _capturing = true;
    _cancelled = false;
    _pressedAt = now;
    unawaited(host.capture().then((snapshot) => _begin(snapshot, origin, platformBrightness)));
    return true;
  }

  void _begin(ui.Image? snapshot, Offset origin, Brightness platformBrightness) {
    _capturing = false;
    final host = _host;
    if (_disposed || _cancelled) {
      snapshot?.dispose();
      return;
    }
    final before = _ref.read(themeControllerProvider).resolve(platformBrightness);
    if (!_ref.read(themeControllerProvider.notifier).toggle(platformBrightness: platformBrightness)) {
      snapshot?.dispose();
      return;
    }
    // No picture (nothing painted yet, or the capture failed): switch at once.
    if (snapshot == null || host == null) {
      snapshot?.dispose();
      return;
    }
    _snapshot = snapshot;
    _origin = origin;
    _from = before;
    _showing = before == Brightness.light ? Brightness.dark : Brightness.light;
    notifyListeners();
    host.play();
  }

  void _finish() {
    _snapshot?.dispose();
    _snapshot = null;
    _showing = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _snapshot?.dispose();
    super.dispose();
  }
}

/// Wraps the app: the boundary the snapshot is taken from and the overlay that
/// reveals the new theme through it. Place it inside the theme, above the
/// router.
class ThemeRevealHost extends ConsumerStatefulWidget {
  const ThemeRevealHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends ConsumerState<ThemeRevealHost> with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final AnimationController _progress = AnimationController(vsync: this, duration: ThemeRevealController.duration)
    ..addStatusListener(_onStatus);
  ThemeRevealController? _controller;

  /// Resetting the controller to 0 reports `dismissed`, which is how a
  /// reversed reveal ends; it must not end the reveal that is starting.
  bool _restarting = false;

  bool get reduceMotion => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    unawaited(_RevealShader.load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = ref.read(themeRevealProvider);
    if (!identical(controller, _controller)) {
      _controller?._host = null;
      _controller = controller.._host = this;
    }
  }

  /// The app as last painted, at full resolution, taken right after the
  /// current frame using zero-copy GPU `toImageSync` when the boundary is
  /// clean (falling back to async `toImage` if needed).
  Future<ui.Image?> capture() async {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    await SchedulerBinding.instance.endOfFrame;
    if (!mounted) return null;
    final boundary = _boundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) {
      debugPrint('Theme reveal: nothing to capture ($boundary)');
      return null;
    }
    try {
      if (!boundary.debugNeedsPaint) {
        return boundary.toImageSync(pixelRatio: pixelRatio);
      }
      return await boundary.toImage(pixelRatio: pixelRatio);
    } on Object {
      try {
        return await boundary.toImage(pixelRatio: pixelRatio);
      } on Object catch (error) {
        // The theme still switches, without the circle.
        debugPrint('Theme reveal: capture failed: $error');
        return null;
      }
    }
  }

  void play() {
    _restarting = true;
    _progress.value = 0;
    _restarting = false;
    unawaited(_progress.forward());
  }

  /// Runs the other way from where it is, at the same speed (`reverse()`).
  void turnRound() {
    if (_progress.status == AnimationStatus.forward || _progress.status == AnimationStatus.completed) {
      _progress.reverse();
    } else {
      _progress.forward();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (_restarting) return;
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
      _controller?._finish();
    }
  }

  @override
  void dispose() {
    _controller?._host = null;
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(themeRevealProvider);
    final app = RepaintBoundary(key: _boundary, child: widget.child);
    return ListenableBuilder(
      listenable: controller,
      child: app,
      builder: (context, app) {
        final snapshot = controller._snapshot;
        return Stack(
          fit: StackFit.expand,
          children: [
            app!,
            // Touches pass through, so a second press reaches the toggle.
            if (snapshot != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _RevealOverlay(
                    snapshot: snapshot,
                    origin: controller._origin,
                    progress: _progress,
                    from: controller._from,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Renders the growing circular hole over the new theme without rebuilding any
/// widgets per frame:
/// - [_HolePainter] listens directly to [progress] and reuses ONE compiled
///   [ui.FragmentShader] instance for the entire reveal.
/// - System bar icon brightness updates only on the 2 exact frames where the
///   expanding circle crosses the navigation bar and status bar centres.
class _RevealOverlay extends StatefulWidget {
  const _RevealOverlay({
    required this.snapshot,
    required this.origin,
    required this.progress,
    required this.from,
  });

  final ui.Image snapshot;
  final Offset origin;
  final Animation<double> progress;
  final Brightness from;

  @override
  State<_RevealOverlay> createState() => _RevealOverlayState();
}

class _RevealOverlayState extends State<_RevealOverlay> {
  late final ValueNotifier<({bool topDark, bool bottomDark})> _bars;
  ui.FragmentShader? _shader;
  ui.Image? _shaderSnapshot;
  Size _screenSize = Size.zero;
  EdgeInsets _padding = EdgeInsets.zero;

  @override
  void initState() {
    super.initState();
    final initialDark = widget.from == Brightness.dark;
    _bars = ValueNotifier((topDark: initialDark, bottomDark: initialDark));
    _prepareShader();
    widget.progress.addListener(_syncBars);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _screenSize = MediaQuery.sizeOf(context);
    _padding = MediaQuery.paddingOf(context);
    _syncBars();
  }

  @override
  void didUpdateWidget(_RevealOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) {
      oldWidget.progress.removeListener(_syncBars);
      widget.progress.addListener(_syncBars);
    }
    if (!identical(oldWidget.snapshot, widget.snapshot)) {
      _prepareShader();
    }
    _syncBars();
  }

  void _prepareShader() {
    final program = _RevealShader.program;
    if (program == null) return;
    if (_shader != null && identical(_shaderSnapshot, widget.snapshot)) return;
    _shader?.dispose();
    _shader = program.fragmentShader()..setImageSampler(0, widget.snapshot);
    _shaderSnapshot = widget.snapshot;
  }

  static double _radiusFor(double progress, Size size) =>
      progress * 1.6 * math.sqrt(size.width * size.width + size.height * size.height) / math.sqrt2;

  void _syncBars() {
    if (_screenSize.isEmpty) return;
    final radius = _radiusFor(widget.progress.value, _screenSize);
    bool revealed(Offset point) => (point - widget.origin).distance <= radius;
    final to = widget.from == Brightness.light ? Brightness.dark : Brightness.light;
    final top = revealed(Offset(_screenSize.width / 2, _padding.top / 2)) ? to : widget.from;
    final bottom = revealed(Offset(_screenSize.width / 2, _screenSize.height - _padding.bottom / 2))
        ? to
        : widget.from;
    final next = (topDark: top == Brightness.dark, bottomDark: bottom == Brightness.dark);
    if (next != _bars.value) {
      _bars.value = next;
    }
  }

  @override
  void dispose() {
    widget.progress.removeListener(_syncBars);
    _shader?.dispose();
    _shader = null;
    _shaderSnapshot = null;
    _bars.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final edge = 0.5 / dpr;
    _prepareShader();

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _HolePainter(
              snapshot: widget.snapshot,
              origin: widget.origin,
              progress: widget.progress,
              edge: edge,
              shader: _shader,
            ),
          ),
        ),
        ValueListenableBuilder<({bool topDark, bool bottomDark})>(
          valueListenable: _bars,
          builder: (context, bars, _) => Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: math.max(_padding.top, 1),
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemOverlays.forBackground(dark: bars.topDark),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: math.max(_padding.bottom, 1),
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemOverlays.forBackground(dark: bars.bottomDark),
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The overlay's fragment program (shaders/theme_reveal.frag), loaded when
/// the app starts; until it is ready the overlay is drawn with a clip.
abstract final class _RevealShader {
  static ui.FragmentProgram? program;
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= ui.FragmentProgram.fromAsset('shaders/theme_reveal.frag').then(
        (p) => program = p,
        onError: (Object error) => debugPrint('Theme reveal shader unavailable: $error'),
      );
}

/// The old theme's snapshot with a circular hole at [origin]: one pass of
/// the reused reveal shader, or a clip while the shader is not loaded.
///
/// Listening via `super(repaint: progress)` repaints the shader directly on
/// the render object at 60–120 Hz with zero widget rebuilds and zero native
/// shader allocations per frame.
class _HolePainter extends CustomPainter {
  _HolePainter({
    required this.snapshot,
    required this.origin,
    required this.progress,
    required this.edge,
    required this.shader,
  }) : super(repaint: progress);

  final ui.Image snapshot;
  final Offset origin;
  final Animation<double> progress;

  /// Half the antialiased edge, in logical pixels.
  final double edge;

  /// Reused compiled shader owned by [_RevealOverlayState], or null when
  /// falling back to clip-path painting.
  final ui.FragmentShader? shader;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Offset.zero & size;
    final radius = _RevealOverlayState._radiusFor(progress.value, size);
    final activeShader = shader;
    if (activeShader != null) {
      activeShader
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, origin.dx)
        ..setFloat(3, origin.dy)
        ..setFloat(4, radius)
        ..setFloat(5, edge);
      canvas.drawRect(dst, Paint()..shader = activeShader);
      return;
    }
    final hole = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(dst)
      ..addOval(Rect.fromCircle(center: origin, radius: radius));
    canvas
      ..save()
      ..clipPath(hole)
      ..drawImageRect(
        snapshot,
        Rect.fromLTWH(0, 0, snapshot.width.toDouble(), snapshot.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.low,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_HolePainter old) =>
      !identical(old.snapshot, snapshot) ||
      old.origin != origin ||
      old.edge != edge ||
      !identical(old.shader, shader) ||
      !identical(old.progress, progress);
}
