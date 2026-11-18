import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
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
/// Flutter-native, without a platform screenshot: the app is snapshotted on
/// the GPU (`toImageSync`) in the old theme, switches, and the snapshot is
/// drawn over it with a growing hole. While a reveal runs the app keeps
/// rendering the theme it is revealing ([displayedBrightness]), so turning
/// round never flashes; the switch back happens when the snapshot covers the
/// whole screen again. The system bar icons flip as the circle passes each bar.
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
    final before = _ref.read(themeControllerProvider).resolve(platformBrightness);
    final snapshot = host != null && !host.reduceMotion ? host.capture() : null;
    if (!theme.toggle(platformBrightness: platformBrightness)) {
      snapshot?.dispose();
      return false;
    }
    if (snapshot == null || host == null) return true;
    _snapshot = snapshot;
    _origin = origin;
    _from = before;
    _showing = before == Brightness.light ? Brightness.dark : Brightness.light;
    notifyListeners();
    host.play();
    return true;
  }

  void _finish() {
    _snapshot?.dispose();
    _snapshot = null;
    _showing = null;
    notifyListeners();
  }

  @override
  void dispose() {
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

  bool get reduceMotion => MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = ref.read(themeRevealProvider);
    if (!identical(controller, _controller)) {
      _controller?._host = null;
      _controller = controller.._host = this;
    }
  }

  ui.Image? capture() {
    final boundary = _boundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;
    try {
      return boundary.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
    } on Object {
      return null;
    }
  }

  void play() => _progress.forward(from: 0);

  /// Runs the other way from where it is, at the same speed (`reverse()`).
  void turnRound() {
    if (_progress.status == AnimationStatus.forward || _progress.status == AnimationStatus.completed) {
      _progress.reverse();
    } else {
      _progress.forward();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) _controller?._finish();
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
                  child: AnimatedBuilder(
                    animation: _progress,
                    builder: (context, _) => _RevealOverlay(
                      snapshot: snapshot,
                      origin: controller._origin,
                      progress: _progress.value,
                      from: controller._from,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _RevealOverlay extends StatelessWidget {
  const _RevealOverlay({required this.snapshot, required this.origin, required this.progress, required this.from});

  final ui.Image snapshot;
  final Offset origin;
  final double progress;
  final Brightness from;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final radius = progress * 1.6 * math.sqrt(size.width * size.width + size.height * size.height) / math.sqrt2;
    bool revealed(Offset point) => (point - origin).distance <= radius;
    final to = from == Brightness.light ? Brightness.dark : Brightness.light;
    // Each bar's icons follow the colour now under it: Flutter reads the
    // annotation at the status bar's centre and the navigation bar's.
    final top = revealed(Offset(size.width / 2, padding.top / 2)) ? to : from;
    final bottom = revealed(Offset(size.width / 2, size.height - padding.bottom / 2)) ? to : from;
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(painter: _HolePainter(snapshot: snapshot, origin: origin, radius: radius)),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: math.max(padding.top, 1),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemOverlays.forBackground(dark: top == Brightness.dark),
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: math.max(padding.bottom, 1),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemOverlays.forBackground(dark: bottom == Brightness.dark),
            child: const SizedBox.expand(),
          ),
        ),
      ],
    );
  }
}

/// The old theme's snapshot with a circular hole at [origin].
class _HolePainter extends CustomPainter {
  const _HolePainter({required this.snapshot, required this.origin, required this.radius});

  final ui.Image snapshot;
  final Offset origin;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Offset.zero & size;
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
  bool shouldRepaint(_HolePainter old) => old.radius != radius || old.snapshot != snapshot || old.origin != origin;
}
