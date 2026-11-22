import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../icons/icon_path_data.dart';
import '../../icons/meetifyy_icon.dart';
import '../../motion/keyboard_inset.dart';
import '../../theme/theme_x.dart';
import '../../tokens/colors.dart';
import '../../tokens/layout.dart';
import '../../tokens/motion.dart';
import '../../tokens/shape.dart';
import '../../tokens/typography.dart';

/// What a toast reports (global.css `.custom-toast-<type>`). [normal] is text
/// only; the others put their glyph on a tinted tile before the text.
enum ToastType { normal, success, error, warning, info }

/// Where a toast appears (`showToast`'s `position`). Every toast is at the
/// bottom except the short notices for being offline and for a copy, which
/// are centred (the owner's rule, D-069). The web's `top` is not offered:
/// nothing uses it.
enum ToastPosition {
  /// Near the bottom edge; above the bottom navigation while it is on screen,
  /// above a chat's composer, and (unlike the web, D-068) above the keyboard.
  bottom,

  /// A short notice in the middle, as wide as its text ("You're offline").
  center,
}

/// One toast as shown: [id] tells two showings of the same text apart.
@immutable
class ToastMessage {
  const ToastMessage._({
    required this.id,
    required this.message,
    required this.type,
    required this.position,
    required this.duration,
  });

  final int id;
  final String message;
  final ToastType type;
  final ToastPosition position;

  /// How long it stays before it leaves (its exit comes after).
  final Duration duration;
}

/// What is at the bottom of the screen that a toast must clear. Declared by
/// the widgets that put it there, with [ToastClearanceRegion].
@immutable
class ToastClearance {
  const ToastClearance({this.bar = 0, this.floor = 0});

  static const none = ToastClearance();

  /// A bar along the bottom edge that bottom and centred toasts rise above:
  /// the bottom navigation (`--bottom-nav-height` + `--bottom-nav-gap`) while
  /// it is on screen (BottomNav's `data-bottom-nav-shown`, not scrolled away).
  /// A change is animated with the navigation's own slide.
  final double bar;

  /// The height of something docked to the bottom edge, its padding for the
  /// navigation bar included (a chat's composer, `--toast-floor`): bottom
  /// toasts sit 8 px above it.
  final double floor;

  ToastClearance _union(ToastClearance other) =>
      ToastClearance(bar: math.max(bar, other.bar), floor: math.max(floor, other.floor));

  @override
  bool operator ==(Object other) => other is ToastClearance && other.bar == bar && other.floor == floor;

  @override
  int get hashCode => Object.hash(bar, floor);

  @override
  String toString() => 'ToastClearance(bar: $bar, floor: $floor)';
}

/// The app's toasts (shared/utils/toast.js `showToast`): one at a time, a new
/// one replacing the one on screen at once; the same text again within
/// [repeatWindow] of the last showing is ignored.
///
/// Shown by a [ToastHost] above everything else, sheets included (the web's
/// `z-index: 9999999`). `showToast.promise` has no counterpart: nothing on
/// the web calls it.
class ToastController extends ChangeNotifier {
  ToastController({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// showToast's default `duration`.
  static const defaultDuration = Duration(milliseconds: 2500);

  /// The same text again within this is a repeat, not a new toast.
  static const repeatWindow = Duration(milliseconds: 1500);

  final DateTime Function() _clock;
  ToastMessage? _current;
  String? _lastMessage;
  DateTime? _lastShown;
  int _serial = 0;
  bool _disposed = false;

  /// The toast on screen (entering, shown or leaving), if any.
  ToastMessage? get current => _current;

  /// Shows [message]; returns false when it is empty or a repeat.
  bool show(
    String message, {
    ToastType type = ToastType.normal,
    ToastPosition position = ToastPosition.bottom,
    Duration? duration,
  }) {
    if (message.isEmpty) return false;
    final now = _clock();
    final last = _lastShown;
    if (message == _lastMessage && last != null && now.difference(last) < repeatWindow) return false;
    _lastMessage = message;
    _lastShown = now;
    _current = ToastMessage._(
      id: ++_serial,
      message: message,
      type: type,
      position: position,
      duration: duration ?? defaultDuration,
    );
    _whenSafe(notifyListeners);
    return true;
  }

  bool success(String message, {ToastPosition position = ToastPosition.bottom, Duration? duration}) =>
      show(message, type: ToastType.success, position: position, duration: duration);

  bool error(String message, {ToastPosition position = ToastPosition.bottom, Duration? duration}) =>
      show(message, type: ToastType.error, position: position, duration: duration);

  bool warning(String message, {ToastPosition position = ToastPosition.bottom, Duration? duration}) =>
      show(message, type: ToastType.warning, position: position, duration: duration);

  bool info(String message, {ToastPosition position = ToastPosition.bottom, Duration? duration}) =>
      show(message, type: ToastType.info, position: position, duration: duration);

  /// How long a centred notice stays (offlineGuard's "You're offline").
  static const noticeDuration = Duration(milliseconds: 2000);

  /// A centred, text-only notice: "You're offline", "Copied", "Link copied"
  /// (D-069). Failures are not notices; they stay bottom error toasts.
  bool notice(String message, {Duration duration = noticeDuration}) =>
      show(message, position: ToastPosition.center, duration: duration);

  /// Removes the toast at once, without its exit (`dismissToast`).
  void dismiss() {
    if (_current == null) return;
    _current = null;
    _whenSafe(notifyListeners);
  }

  /// Called by the host when [message] has finished leaving.
  void _finished(ToastMessage message) {
    if (!identical(_current, message)) return;
    _current = null;
    _whenSafe(notifyListeners);
  }

  // -- What the toast must clear -------------------------------------------------

  final Map<Object, ToastClearance> _regions = {};
  final ValueNotifier<ToastClearance> _clearance = ValueNotifier(ToastClearance.none);

  /// The union of every active [ToastClearanceRegion].
  ValueListenable<ToastClearance> get clearance => _clearance;

  void _setRegion(Object owner, ToastClearance? clearance) {
    if (clearance == null) {
      if (_regions.remove(owner) == null) return;
    } else {
      if (_regions[owner] == clearance) return;
      _regions[owner] = clearance;
    }
    _whenSafe(() => _clearance.value = _regions.values.fold(ToastClearance.none, (a, b) => a._union(b)));
  }

  /// Runs [update] now, or after this frame when called while widgets are
  /// being built (a region mounting with its page, a toast shown from a
  /// build): the host is not below the widget being built, so it cannot be
  /// marked for a rebuild then.
  void _whenSafe(VoidCallback update) {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      update();
      return;
    }
    scheduler.addPostFrameCallback((_) {
      if (!_disposed) update();
    });
    scheduler.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _clearance.dispose();
    super.dispose();
  }
}

/// Declares what [clearance] a toast must keep from the bottom of the screen
/// while this widget is mounted and its page is on screen (not covered by
/// another full page; a sheet over it keeps it). The bottom navigation
/// declares its height while shown; a chat's composer its own.
class ToastClearanceRegion extends StatefulWidget {
  const ToastClearanceRegion({super.key, required this.clearance, required this.child});

  final ToastClearance clearance;
  final Widget child;

  @override
  State<ToastClearanceRegion> createState() => _ToastClearanceRegionState();
}

class _ToastClearanceRegionState extends State<ToastClearanceRegion> {
  ToastController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ToastClearanceRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final controller = ToastHost.maybeOf(context);
    if (!identical(controller, _controller)) {
      _controller?._setRegion(this, null);
      _controller = controller;
    }
    // A page under another full page is offstage with its tickers off; one
    // under a sheet, or animating, is not.
    final onScreen = TickerMode.valuesOf(context).enabled;
    controller?._setRegion(this, onScreen ? widget.clearance : null);
  }

  @override
  void dispose() {
    _controller?._setRegion(this, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shows [controller]'s toasts over [child] (the app's navigator, so above
/// every route) and makes the controller available to [ToastHost.of].
class ToastHost extends StatelessWidget {
  const ToastHost({super.key, required this.controller, required this.child});

  final ToastController controller;
  final Widget child;

  static ToastController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_ToastScope>()?.controller;

  static ToastController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'No ToastHost above this context.');
    return controller!;
  }

  @override
  Widget build(BuildContext context) {
    return _ToastScope(
      controller: controller,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final message = controller.current;
              if (message == null) return const SizedBox.shrink();
              return _ToastLayer(key: ValueKey(message.id), message: message, controller: controller);
            },
          ),
        ],
      ),
    );
  }
}

class _ToastScope extends InheritedWidget {
  const _ToastScope({required this.controller, required super.child});

  final ToastController controller;

  @override
  bool updateShouldNotify(_ToastScope oldWidget) => !identical(controller, oldWidget.controller);
}

/// One toast's life: in, held for its duration, out, then gone.
class _ToastLayer extends StatefulWidget {
  const _ToastLayer({super.key, required this.message, required this.controller});

  final ToastMessage message;
  final ToastController controller;

  @override
  State<_ToastLayer> createState() => _ToastLayerState();
}

class _ToastLayerState extends State<_ToastLayer> with TickerProviderStateMixin {
  // `preserve`: with animations removed in the system settings a controller
  // would otherwise finish at once; the toast keeps its 0.2 s fade there, as
  // the web's prefers-reduced-motion rule does.
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: Motion.toastMove,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AnimationController _exit = AnimationController(
    vsync: this,
    duration: Motion.toastFade,
    animationBehavior: AnimationBehavior.preserve,
  )
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.controller._finished(widget.message);
    });
  late final Listenable _motion = Listenable.merge([_enter, _exit]);
  Timer? _timer;
  bool _started = false;
  bool _reduced = false;
  bool _leaving = false;
  double _exitFromOpacity = 1;
  double _exitFromMove = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // As the web: the timer runs from the showing, the entrance with it.
    _reduced = MediaQuery.disableAnimationsOf(context);
    _enter.duration = _reduced ? Motion.toastReducedFade : Motion.toastMove;
    _enter.forward();
    _timer = Timer(widget.message.duration, _leave);
  }

  /// The entrance at this frame: opacity (over 0.32 s) and how far into place
  /// (over 0.42 s), both on the toast curve; reduced motion fades only.
  ({double opacity, double move}) get _entering {
    if (_reduced) return (opacity: _enter.value, move: 1);
    final elapsed = _enter.value * Motion.toastMove.inMicroseconds;
    final fade = (elapsed / Motion.toastFade.inMicroseconds).clamp(0.0, 1.0);
    return (opacity: Motion.toastCurve.transform(fade), move: Motion.toastCurve.transform(_enter.value));
  }

  /// Where the toast is at this frame. The exit starts from wherever the
  /// entrance had got to, as a CSS transition does; it is gone when its
  /// opacity reaches zero.
  ({double opacity, double move}) get _now {
    if (!_leaving) return _entering;
    if (_reduced) return (opacity: _exitFromOpacity * (1 - _exit.value), move: _exitFromMove);
    final elapsed = _exit.value * Motion.toastFade.inMicroseconds;
    final move = Motion.toastCurve.transform((elapsed / Motion.toastMove.inMicroseconds).clamp(0.0, 1.0));
    return (
      opacity: _exitFromOpacity * (1 - Motion.toastCurve.transform(_exit.value)),
      move: _exitFromMove * (1 - move),
    );
  }

  void _leave() {
    if (_leaving || !mounted) return;
    final at = _entering;
    _exitFromOpacity = at.opacity;
    _exitFromMove = at.move;
    _enter.stop();
    _exit.duration = _reduced ? Motion.toastReducedFade : Motion.toastFade;
    setState(() => _leaving = true);
    _exit.forward();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _enter.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final wide = size.width > LayoutTokens.webPhoneMaxWidth;
    final card = RepaintBoundary(
      child: _ToastCard(message: message, centred: message.position == ToastPosition.center),
    );
    return ValueListenableBuilder<ToastClearance>(
      valueListenable: widget.controller.clearance,
      builder: (context, clearance, _) => CustomSingleChildLayout(
        delegate: _ToastLayout(position: message.position, wide: wide, safe: safe, floor: clearance.floor),
        child: IgnorePointer(
          // pointer-events: none once it starts leaving.
          ignoring: _leaving,
          child: TweenAnimationBuilder<double>(
            // The navigation's slide (BottomNav.module.css), so a toast rides
            // with the bar as scrolling hides or brings it back.
            tween: Tween(end: wide ? 0 : clearance.bar),
            duration: Motion.chromeHide,
            curve: Motion.chromeCurve,
            child: card,
            builder: (context, bar, card) => AnimatedBuilder(
              animation: _motion,
              child: card,
              builder: (context, card) {
                final now = _now;
                return Opacity(
                  opacity: now.opacity.clamp(0.0, 1.0),
                  child: Transform(
                    alignment: Alignment.center,
                    transform: _transform(context, now.move, bar, size, safe, wide),
                    child: card,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// The motion and the lift as one compositor transform (no layout per
  /// frame). [move] is 0 at the start of the entrance and 1 in place.
  Matrix4 _transform(BuildContext context, double move, double bar, Size size, EdgeInsets safe, bool wide) {
    final away = 1 - move;
    switch (widget.message.position) {
      case ToastPosition.center:
        final scale = Motion.toastCentreScale + (1 - Motion.toastCentreScale) * move;
        return Matrix4.translationValues(0, -bar, 0)..scaleByDouble(scale, scale, 1, 1);
      case ToastPosition.bottom:
        final keyboard = KeyboardInset.of(context);
        if (wide) {
          // From beyond the right edge (`translateX(calc(100% + 24px))`),
          // kept 12 px above a keyboard.
          final width = math.min(_ToastLayout.wideMaxWidth, size.width - 2 * _ToastLayout.phoneGutter);
          final lift = math.max(0.0, keyboard + 12 - _ToastLayout.wideInset);
          return Matrix4.translationValues((width + _ToastLayout.wideInset) * away, -lift, 0);
        }
        // Above the navigation while it shows; above the keyboard, which
        // covers the navigation, while that is up: by as much as a docked
        // composer rises with it, so the toast stays on top of either.
        final lift = math.max(bar, math.max(0.0, keyboard - safe.bottom));
        return Matrix4.translationValues(0, Motion.toastTravel * away - lift, 0);
    }
  }
}

/// Where the card sits before any motion (global.css `.custom-toast`).
class _ToastLayout extends SingleChildLayoutDelegate {
  _ToastLayout({required this.position, required this.wide, required this.safe, required this.floor});

  final ToastPosition position;
  final bool wide;
  final EdgeInsets safe;
  final double floor;

  /// `width: calc(100vw - 24px)`, centred, on phones.
  static const double phoneGutter = 12;

  /// Large screens: `min(360px, calc(100vw - 24px))`, 24 px from the
  /// bottom-right corner.
  static const double wideMaxWidth = 360;
  static const double wideInset = 24;

  /// A centred toast: `max-width: calc(100vw - 2rem)`.
  static const double centreGutter = 16;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = constraints.maxWidth;
    if (position == ToastPosition.center) {
      return BoxConstraints(maxWidth: math.max(0, width - 2 * centreGutter), maxHeight: constraints.maxHeight);
    }
    final cardWidth = math.max(
      0.0,
      wide ? math.min(wideMaxWidth, width - 2 * phoneGutter) : width - 2 * phoneGutter,
    );
    return BoxConstraints.tightFor(width: cardWidth).copyWith(maxHeight: constraints.maxHeight);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    if (position == ToastPosition.center) {
      return Offset((size.width - childSize.width) / 2, (size.height - childSize.height) / 2);
    }
    if (wide) {
      // `bottom: 24px`, kept clear of a navigation bar taller than that.
      final bottom = math.max(wideInset, safe.bottom + 12);
      return Offset(size.width - wideInset - childSize.width, size.height - bottom - childSize.height);
    }
    final x = (size.width - childSize.width) / 2;
    // `bottom: max(env(safe-area-inset-bottom) + 12px, var(--toast-floor) + 8px)`.
    final bottom = math.max(safe.bottom + 12, floor + 8);
    return Offset(x, size.height - bottom - childSize.height);
  }

  @override
  bool shouldRelayout(_ToastLayout oldDelegate) =>
      position != oldDelegate.position ||
      wide != oldDelegate.wide ||
      safe != oldDelegate.safe ||
      floor != oldDelegate.floor;
}

/// The card: the app's surface with a hairline edge and a close shadow, the
/// type's glyph on a tinted tile, then up to two lines of text.
class _ToastCard extends StatelessWidget {
  const _ToastCard({required this.message, required this.centred});

  final ToastMessage message;
  final bool centred;

  static const double _minHeight = 52;
  static const double _radius = 14;
  static const double _tile = 28;
  static const double _glyph = 16;
  static const double _gap = 12;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final glyph = _glyphs[message.type];
    final text = Text(
      message.message,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centred ? TextAlign.center : TextAlign.start,
      style: MeetifyyFonts.interStyle(
        size: 14.4,
        weight: FontWeight.w500,
        height: 1.4,
        letterSpacingEm: -0.005,
        color: colors.textMain,
      ),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.toastBg,
          border: Border.all(color: colors.toastBorder),
          borderRadius: BorderRadius.circular(_radius),
          boxShadow: Shadows.toast(colors),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minHeight),
          child: Padding(
            // 12 px / 16 px inside the 1 px border; 12 px on the tile's side.
            padding: EdgeInsets.fromLTRB(glyph == null ? 17 : 13, 13, 17, 13),
            child: Row(
              mainAxisSize: centred ? MainAxisSize.min : MainAxisSize.max,
              mainAxisAlignment: centred ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                if (glyph != null) ...[
                  SizedBox.square(
                    dimension: _tile,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _tint(colors, message.type),
                        borderRadius: BorderRadius.circular(Radii.sm),
                      ),
                      child: Center(child: MeetifyyIcon(glyph.icon, size: _glyph, color: glyph.color)),
                    ),
                  ),
                  const SizedBox(width: _gap),
                ],
                if (centred) Flexible(child: text) else Expanded(child: text),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Color _tint(MeetifyyColors colors, ToastType type) => switch (type) {
    ToastType.success => colors.toastTintSuccess,
    ToastType.error => colors.toastTintError,
    ToastType.warning => colors.toastTintWarning,
    ToastType.info => colors.toastTintInfo,
    ToastType.normal => const Color(0x00000000),
  };
}

IconPathData _toastGlyph(String name, List<String> paths) => IconPathData(
  name: name,
  viewBox: const Rect.fromLTWH(0, 0, 24, 24),
  elements: [
    for (final d in paths)
      IconElement(
        d: d,
        stroke: IconPaint.current,
        strokeWidth: 2.4,
        cap: StrokeCap.round,
        join: StrokeJoin.round,
      ),
  ],
);

/// The glyphs global.css draws on the tiles (`--toast-icon` data URIs, the
/// same stroke colour in both themes).
final Map<ToastType, ({IconPathData icon, Color color})> _glyphs = {
  ToastType.success: (icon: _toastGlyph('toastSuccess', const ['M5 12.5l4.5 4.5L19 7.5']), color: const Color(0xFF16A34A)),
  ToastType.error: (icon: _toastGlyph('toastError', const ['M12 6.5v7', 'M12 17.5h.01']), color: const Color(0xFFDC2626)),
  ToastType.warning: (
    icon: _toastGlyph('toastWarning', const ['M12 4.5L21 19.5H3z', 'M12 10v4', 'M12 17h.01']),
    color: const Color(0xFFD97706),
  ),
  ToastType.info: (icon: _toastGlyph('toastInfo', const ['M12 11v6', 'M12 7.5h.01']), color: const Color(0xFF5C47FA)),
};
