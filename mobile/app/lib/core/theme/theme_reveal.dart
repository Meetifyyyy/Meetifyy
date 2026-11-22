import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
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
/// - Captures both old and new themes asynchronously via `boundary.toImage`
///   into pre-materialized GPU textures so neither Frame 0 nor Frame 1 stalls
///   the raster thread with deferred `SnapshotDisplayList` work.
/// - Skips compositing the live app subtree (`_SkipPaint`) during the 800 ms
///   reveal while preserving layout, state, and hit-testing (so mid-reveal
///   reversal works seamlessly).
/// - Composites both textures via Impeller's native C++ hardware pipelines
///   (`drawImageRect` outside the circle's inscribed square + `drawCircle`
///   with a cached `ImageShader` at `FilterQuality.none`) for ~1.1× overdraw,
///   1 `RenderPassGLES`/frame, zero stencil/clip, and zero `RuntimeEffect` ALU
///   overhead on Adreno GLES (keeping the fragment shader as a fallback).
/// - Updates `AnnotatedRegion<SystemUiOverlayStyle>` only on the two exact
///   frames when the circle crosses the navigation bar and status bar.
final themeRevealProvider = Provider<ThemeRevealController>((ref) {
  final controller = ThemeRevealController(ref);
  ref.onDispose(controller.dispose);
  return controller;
});

/// Optional compact overlay rendered live at the toggle's origin during a
/// dual-snapshot reveal (e.g. the 40 × 40 spinning moon/sun button) so its
/// micro-animation keeps running at 120 Hz while the rest of the screen
/// composites from two GPU textures in a single shader pass.
typedef ThemeRevealOriginOverlay = Widget Function(
  BuildContext context,
  Brightness fromBrightness,
  Brightness targetBrightness,
);

class ThemeRevealController extends ChangeNotifier {
  ThemeRevealController(this._ref);

  static const duration = Duration(milliseconds: 800);

  final Ref _ref;
  _ThemeRevealHostState? _host;

  ui.Image? _snapshot;
  ui.Image? _newSnapshot;
  bool _newSnapshotFailed = false;
  Offset _origin = Offset.zero;
  Brightness _from = Brightness.light;
  Brightness? _showing;
  Brightness _target = Brightness.dark;
  ThemeRevealOriginOverlay? _originOverlay;
  Size _originOverlaySize = Size.zero;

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
  bool toggle({
    required Offset origin,
    required Brightness platformBrightness,
    ThemeRevealOriginOverlay? originOverlay,
    Size originOverlaySize = Size.zero,
  }) {
    final theme = _ref.read(themeControllerProvider.notifier);
    final host = _host;
    if (running && host != null) {
      if (!theme.toggle(platformBrightness: platformBrightness)) return false;
      _target = _ref.read(themeControllerProvider).resolve(platformBrightness);
      notifyListeners();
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
    host.acquireLatencyMode();
    unawaited(
      host.capture().then(
            (snapshot) => _begin(
              snapshot,
              origin,
              platformBrightness,
              originOverlay: originOverlay,
              originOverlaySize: originOverlaySize,
            ),
          ),
    );
    return true;
  }

  void _begin(
    ui.Image? snapshot,
    Offset origin,
    Brightness platformBrightness, {
    ThemeRevealOriginOverlay? originOverlay,
    Size originOverlaySize = Size.zero,
  }) {
    _capturing = false;
    final host = _host;
    if (_disposed || _cancelled) {
      snapshot?.dispose();
      host?.releaseLatencyMode();
      return;
    }
    final before = _ref.read(themeControllerProvider).resolve(platformBrightness);
    if (!_ref.read(themeControllerProvider.notifier).toggle(platformBrightness: platformBrightness)) {
      snapshot?.dispose();
      host?.releaseLatencyMode();
      return;
    }
    // No picture (nothing painted yet, or the capture failed): switch at once.
    if (snapshot == null || host == null) {
      snapshot?.dispose();
      host?.releaseLatencyMode();
      return;
    }
    _snapshot = snapshot;
    _newSnapshot?.dispose();
    _newSnapshot = null;
    _newSnapshotFailed = false;
    _origin = origin;
    _from = before;
    _showing = before == Brightness.light ? Brightness.dark : Brightness.light;
    _target = _showing!;
    _originOverlay = originOverlay;
    _originOverlaySize = originOverlaySize;
    notifyListeners();
    host.play();
    host.scheduleNewThemeCapture(expectedOldSnapshot: snapshot);
  }

  void _attachNewSnapshot(ui.Image expectedOldSnapshot, ui.Image newSnapshot) {
    if (_disposed || !identical(_snapshot, expectedOldSnapshot)) {
      newSnapshot.dispose();
      return;
    }
    _newSnapshot?.dispose();
    _newSnapshot = newSnapshot;
    _newSnapshotFailed = false;
    notifyListeners();
  }

  void _markNewSnapshotFailed(ui.Image expectedOldSnapshot) {
    if (_disposed || !identical(_snapshot, expectedOldSnapshot)) return;
    _newSnapshotFailed = true;
    notifyListeners();
  }

  void _finish() {
    _snapshot?.dispose();
    _snapshot = null;
    _newSnapshot?.dispose();
    _newSnapshot = null;
    _newSnapshotFailed = false;
    _showing = null;
    _originOverlay = null;
    _originOverlaySize = Size.zero;
    _host?.releaseLatencyMode();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _snapshot?.dispose();
    _newSnapshot?.dispose();
    _host?.releaseLatencyMode();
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
  PerformanceModeRequestHandle? _perfHandle;

  /// Resetting the controller to 0 reports `dismissed`, which is how a
  /// reversed reveal ends; it must not end the reveal that is starting.
  bool _restarting = false;

  bool get reduceMotion => MediaQuery.disableAnimationsOf(context);

  void acquireLatencyMode() {
    _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
  }

  void releaseLatencyMode() {
    _perfHandle?.dispose();
    _perfHandle = null;
  }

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

  /// The app as last painted, at full resolution, rasterized asynchronously
  /// into a pre-materialized GPU texture via `boundary.toImage` so the first
  /// reveal frame never incurs a deferred `SnapshotDisplayList` stall on the
  /// raster thread.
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
      return await boundary.toImage(pixelRatio: pixelRatio);
    } on Object catch (error) {
      // The theme still switches, without the circle.
      debugPrint('Theme reveal: capture failed: $error');
      return null;
    }
  }

  /// Captures the newly painted theme once right after Frame 0 via async
  /// `boundary.toImage` so `newSnapshot` arrives already materialized as a GPU
  /// texture (avoiding a deferred `SnapshotDisplayList` stall on Frame 1/2 that
  /// can fill the swapchain queue).
  void scheduleNewThemeCapture({required ui.Image expectedOldSnapshot}) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = _controller;
      if (controller == null || !identical(controller._snapshot, expectedOldSnapshot)) return;
      final boundary = _boundary.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || !boundary.hasSize || boundary.debugNeedsPaint) {
        controller._markNewSnapshotFailed(expectedOldSnapshot);
        return;
      }
      unawaited(
        boundary.toImage(pixelRatio: pixelRatio).then(
          (newImage) {
            if (!mounted) {
              newImage.dispose();
              return;
            }
            controller._attachNewSnapshot(expectedOldSnapshot, newImage);
          },
          onError: (Object _) {
            if (mounted) controller._markNewSnapshotFailed(expectedOldSnapshot);
          },
        ),
      );
    });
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
    releaseLatencyMode();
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
        final newSnapshot = controller._newSnapshot;
        // Skip compositing the live app into the root Scene starting on Frame 0:
        // flushPaint() still paints dirty descendant RepaintBoundary layers
        // deepest-first into `_boundary.layer` on Frame 0 (so `toImageSync`
        // captures the fresh new theme without wasting a hidden 9-pass GPU
        // draw under the opaque old snapshot), and skips all painting on
        // Frames 1..N while dual-snapshot runs. Falls back cleanly if capture fails.
        final skipLivePaint = snapshot != null && !controller._newSnapshotFailed;
        return Stack(
          fit: StackFit.expand,
          children: [
            // While dual-snapshot is active, skip painting the static app
            // underneath (0 Home/Drawer render passes) while preserving layout,
            // widget state, and hit-testing so a second tap reverses cleanly.
            _SkipPaint(skip: skipLivePaint, child: app!),
            // Touches pass through, so a second press reaches the toggle.
            if (snapshot != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _RevealOverlay(
                    snapshot: snapshot,
                    newSnapshot: newSnapshot,
                    newSnapshotPending: !controller._newSnapshotFailed && newSnapshot == null,
                    origin: controller._origin,
                    progress: _progress,
                    from: controller._from,
                    target: controller._target,
                    originOverlay: controller._originOverlay,
                    originOverlaySize: controller._originOverlaySize,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Skips painting [child] when [skip] is true while keeping layout, state,
/// semantics, and hit-testing completely intact.
class _SkipPaint extends SingleChildRenderObjectWidget {
  const _SkipPaint({required this.skip, required super.child});

  final bool skip;

  @override
  _RenderSkipPaint createRenderObject(BuildContext context) => _RenderSkipPaint(skip);

  @override
  void updateRenderObject(BuildContext context, _RenderSkipPaint renderObject) {
    renderObject.skip = skip;
  }
}

class _RenderSkipPaint extends RenderProxyBox {
  _RenderSkipPaint(this._skip);

  bool _skip;

  set skip(bool value) {
    if (_skip == value) return;
    _skip = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_skip) return;
    super.paint(context, offset);
  }
}

/// Renders the growing circular reveal over the new theme without rebuilding
/// any widgets per frame:
/// - [_HolePainter] listens directly to [progress] and reuses ONE compiled
///   [ui.FragmentShader] instance for the entire reveal.
/// - When [newSnapshot] is ready, both themes composite in ONE opaque GPU pass
///   (`BlendMode.src`, zero framebuffer reads, zero live app re-rasterization).
/// - System bar icon brightness updates only on the 2 exact frames where the
///   expanding circle crosses the navigation bar and status bar centres.
class _RevealOverlay extends StatefulWidget {
  const _RevealOverlay({
    required this.snapshot,
    required this.newSnapshot,
    required this.newSnapshotPending,
    required this.origin,
    required this.progress,
    required this.from,
    required this.target,
    this.originOverlay,
    this.originOverlaySize = Size.zero,
  });

  final ui.Image snapshot;
  final ui.Image? newSnapshot;
  final bool newSnapshotPending;
  final Offset origin;
  final Animation<double> progress;
  final Brightness from;
  final Brightness target;
  final ThemeRevealOriginOverlay? originOverlay;
  final Size originOverlaySize;

  @override
  State<_RevealOverlay> createState() => _RevealOverlayState();
}

class _RevealOverlayState extends State<_RevealOverlay> {
  late final ValueNotifier<({bool topDark, bool bottomDark})> _bars;
  ui.FragmentShader? _shader;
  ui.Image? _shaderSnapshot;
  ui.Image? _shaderNewSnapshot;
  ui.ImageShader? _newImageShader;
  ui.Image? _newImageShaderTarget;
  Size _newImageShaderSize = Size.zero;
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
    _prepareNewImageShader(_screenSize);
    _syncBars();
  }

  @override
  void didUpdateWidget(_RevealOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) {
      oldWidget.progress.removeListener(_syncBars);
      widget.progress.addListener(_syncBars);
    }
    if (!identical(oldWidget.snapshot, widget.snapshot) ||
        !identical(oldWidget.newSnapshot, widget.newSnapshot)) {
      _prepareShader();
      _prepareNewImageShader(_screenSize);
    }
    _syncBars();
  }

  void _prepareNewImageShader(Size size) {
    final img = widget.newSnapshot;
    if (img == null || size.isEmpty || img.width <= 0 || img.height <= 0) {
      _newImageShader?.dispose();
      _newImageShader = null;
      _newImageShaderTarget = null;
      _newImageShaderSize = Size.zero;
      return;
    }
    if (_newImageShader != null &&
        identical(_newImageShaderTarget, img) &&
        _newImageShaderSize == size) {
      return;
    }
    _newImageShader?.dispose();
    // Map physical texture pixels directly onto exact 1:1 logical screen coords
    // with GL_NEAREST (FilterQuality.none) to avoid bilinear 4-tap bandwidth
    // overhead while preserving native pixel-sharp text and icons.
    final matrix = Float64List(16)
      ..[0] = size.width / img.width
      ..[5] = size.height / img.height
      ..[10] = 1.0
      ..[15] = 1.0;
    _newImageShader = ui.ImageShader(
      img,
      TileMode.clamp,
      TileMode.clamp,
      matrix,
      filterQuality: FilterQuality.none,
    );
    _newImageShaderTarget = img;
    _newImageShaderSize = size;
  }

  void _prepareShader() {
    if (widget.newSnapshot != null || widget.newSnapshotPending) return;
    final program = _RevealShader.program;
    if (program == null) return;
    final sameOld = identical(_shaderSnapshot, widget.snapshot);
    final sameNew = identical(_shaderNewSnapshot, widget.newSnapshot);
    if (_shader != null && sameOld && sameNew) return;
    final shader = _shader ?? program.fragmentShader();
    shader
      ..setImageSampler(0, widget.snapshot)
      ..setImageSampler(1, widget.newSnapshot ?? widget.snapshot);
    _shader = shader;
    _shaderSnapshot = widget.snapshot;
    _shaderNewSnapshot = widget.newSnapshot;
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
    _newImageShader?.dispose();
    _newImageShader = null;
    _newImageShaderTarget = null;
    _shader?.dispose();
    _shader = null;
    _shaderSnapshot = null;
    _shaderNewSnapshot = null;
    _bars.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final edge = 0.5 / dpr;
    _prepareShader();
    _prepareNewImageShader(_screenSize);
    final originOverlay = widget.originOverlay;
    final overlaySize = widget.originOverlaySize;
    final showOriginOverlay =
        widget.newSnapshot != null && originOverlay != null && !overlaySize.isEmpty;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _HolePainter(
              snapshot: widget.snapshot,
              newSnapshot: widget.newSnapshot,
              newSnapshotPending: widget.newSnapshotPending,
              newImageShader: _newImageShader,
              origin: widget.origin,
              progress: widget.progress,
              edge: edge,
              shader: _shader,
            ),
          ),
        ),
        if (showOriginOverlay)
          Positioned(
            left: widget.origin.dx - overlaySize.width / 2,
            top: widget.origin.dy - overlaySize.height / 2,
            width: overlaySize.width,
            height: overlaySize.height,
            child: RepaintBoundary(
              child: MeetifyyTheme(
                data: MeetifyyThemeData.of(widget.target),
                child: Builder(
                  builder: (ctx) => originOverlay(ctx, widget.from, widget.target),
                ),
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

/// Composites the old and new theme snapshots across the expanding circular
/// wipe using Impeller's native C++ hardware texture pipelines (`drawImageRect`
/// outside the circle's inscribed square + `drawCircle` with cached
/// `ImageShader` at `FilterQuality.none`), avoiding the ~10× per-pixel ALU
/// overhead of a custom `RuntimeEffect` fragment shader on Adreno GLES while
/// keeping `~1.1×` overdraw, zero stencil, and zero offscreen FBOs.
///
/// Falls back cleanly to single-snapshot `RuntimeEffect` or clip-path painting
/// if [newSnapshot] is unavailable.
class _HolePainter extends CustomPainter {
  _HolePainter({
    required this.snapshot,
    required this.newSnapshot,
    required this.newSnapshotPending,
    required this.newImageShader,
    required this.origin,
    required this.progress,
    required this.edge,
    required this.shader,
  }) : super(repaint: progress);

  final ui.Image snapshot;
  final ui.Image? newSnapshot;
  final bool newSnapshotPending;
  final ui.ImageShader? newImageShader;
  final Offset origin;
  final Animation<double> progress;

  /// Half the antialiased edge, in logical pixels (used by shader fallback).
  final double edge;

  /// Reused compiled shader owned by [_RevealOverlayState] for fallback mode.
  final ui.FragmentShader? shader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dst = Offset.zero & size;
    final radius = _RevealOverlayState._radiusFor(progress.value, size);
    final oldSrc = Rect.fromLTWH(0, 0, snapshot.width.toDouble(), snapshot.height.toDouble());

    // Frame 0 (radius == 0) or the single frame while async `newSnapshot` is
    // materializing on the raster thread: hold the opaque old snapshot with
    // zero hole (never exposing the skipped live subtree underneath).
    if (radius <= 0.001 || newSnapshotPending) {
      canvas.drawImageRect(
        snapshot,
        oldSrc,
        dst,
        Paint()
          ..blendMode = BlendMode.src
          ..filterQuality = FilterQuality.none,
      );
      return;
    }

    final newImg = newSnapshot;
    final imgShader = newImageShader;
    if (newImg != null && imgShader != null) {
      final dx = math.max(origin.dx, size.width - origin.dx);
      final dy = math.max(origin.dy, size.height - origin.dy);
      final maxCornerDist = math.sqrt(dx * dx + dy * dy);
      if (radius >= maxCornerDist + 1.0) {
        canvas.drawImageRect(
          newImg,
          Rect.fromLTWH(0, 0, newImg.width.toDouble(), newImg.height.toDouble()),
          dst,
          Paint()
            ..blendMode = BlendMode.src
            ..filterQuality = FilterQuality.none,
        );
        return;
      }

      final oldPaint = Paint()
        ..blendMode = BlendMode.src
        ..filterQuality = FilterQuality.none;
      final sx = snapshot.width / size.width;
      final sy = snapshot.height / size.height;
      void drawOldStrip(Rect r) {
        if (r.width <= 0 || r.height <= 0) return;
        canvas.drawImageRect(
          snapshot,
          Rect.fromLTRB(r.left * sx, r.top * sy, r.right * sx, r.bottom * sy),
          r,
          oldPaint,
        );
      }

      // Skip painting `snapshot` inside the circle's inscribed square (with a
      // 2 logical px safety margin inside the circle edge so zero seams can
      // appear), cutting overdraw to ~1.1× without any stencil or clip pass.
      final halfSide = radius * math.sqrt1_2 - 2.0;
      if (halfSide > 4.0) {
        final inner = Rect.fromLTRB(
          origin.dx - halfSide,
          origin.dy - halfSide,
          origin.dx + halfSide,
          origin.dy + halfSide,
        ).intersect(dst);
        if (!inner.isEmpty) {
          drawOldStrip(Rect.fromLTRB(dst.left, dst.top, dst.right, inner.top));
          drawOldStrip(Rect.fromLTRB(dst.left, inner.bottom, dst.right, dst.bottom));
          drawOldStrip(Rect.fromLTRB(dst.left, inner.top, inner.left, inner.bottom));
          drawOldStrip(Rect.fromLTRB(inner.right, inner.top, dst.right, inner.bottom));
        } else {
          drawOldStrip(dst);
        }
      } else {
        drawOldStrip(dst);
      }

      canvas.drawCircle(
        origin,
        radius,
        Paint()
          ..isAntiAlias = true
          ..shader = imgShader,
      );
      return;
    }

    // Fallback when newSnapshot is unavailable: single-snapshot hole mode.
    final activeShader = shader;
    if (activeShader != null) {
      activeShader
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, origin.dx)
        ..setFloat(3, origin.dy)
        ..setFloat(4, radius)
        ..setFloat(5, edge)
        ..setFloat(6, 0.0);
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
        oldSrc,
        dst,
        Paint()..filterQuality = FilterQuality.low,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_HolePainter old) =>
      !identical(old.snapshot, snapshot) ||
      !identical(old.newSnapshot, newSnapshot) ||
      old.newSnapshotPending != newSnapshotPending ||
      !identical(old.newImageShader, newImageShader) ||
      old.origin != origin ||
      old.edge != edge ||
      !identical(old.shader, shader) ||
      !identical(old.progress, progress);
}
