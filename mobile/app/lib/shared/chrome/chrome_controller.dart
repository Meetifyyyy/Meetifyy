import 'package:flutter/widgets.dart';

/// The auto-hiding chrome's decision (useAutoHideChrome.js `nextChromeState`):
/// the header, bottom nav and launcher slide away while the user scrolls down
/// and come straight back on the first real scroll up.
///
/// The rules, in order: the keyboard is not a scroll gesture (chrome shown, the
/// reference follows the page); movements under [jitter] are ignored without
/// moving the reference, so slow drift still adds up; a page with less than
/// [minScrollable] of travel never hides anything; the top [topZone] always
/// shows the chrome; hiding needs [hideAfter] of sustained downward travel;
/// any genuine upward movement reveals at once.
@immutable
class ChromeState {
  const ChromeState({this.lastY = 0, this.downTravel = 0, this.hidden = false});

  final double lastY;
  final double downTravel;
  final bool hidden;

  static const double topZone = 72;
  static const double jitter = 6;
  static const double hideAfter = 64;
  static const double minScrollable = 240;

  ChromeState next({required double y, required double scrollable, bool keyboardOpen = false}) {
    if (keyboardOpen) return ChromeState(lastY: y);
    final delta = y - lastY;
    if (delta.abs() < jitter) return this;
    if (scrollable < minScrollable || y <= topZone) return ChromeState(lastY: y);
    if (delta > 0) {
      final travel = downTravel + delta;
      return ChromeState(lastY: y, downTravel: travel, hidden: travel >= hideAfter || hidden);
    }
    return ChromeState(lastY: y);
  }

  @override
  bool operator ==(Object other) =>
      other is ChromeState && other.lastY == lastY && other.downTravel == downTravel && other.hidden == hidden;

  @override
  int get hashCode => Object.hash(lastY, downTravel, hidden);

  @override
  String toString() => 'ChromeState(lastY: $lastY, downTravel: $downTravel, hidden: $hidden)';
}

/// Owns one screen's chrome visibility and the single animation every piece of
/// chrome reads (0 shown → 1 hidden; 0.26 s, `cubic(0.22, 0.9, 0.3, 1)`), so
/// the header, its status strip, the nav and the launcher move as one.
///
/// [settle] starts a navigation: the chrome is placed (not slid) back in view
/// and, for [settleWindow], scrolling is the page settling (a restored offset,
/// a list re-measuring) rather than a gesture.
class ChromeController extends ChangeNotifier {
  ChromeController({required TickerProvider vsync, Duration Function()? clock})
    : _clock = clock ?? _monotonic,
      _run = AnimationController(vsync: vsync, duration: duration);

  static const duration = Duration(milliseconds: 260);
  static const curve = Cubic(0.22, 0.9, 0.3, 1);
  static const settleWindow = Duration(milliseconds: 600);

  static final Stopwatch _watch = Stopwatch()..start();
  static Duration _monotonic() => _watch.elapsed;

  final Duration Function() _clock;

  /// One run of the transition, 0 → 1, linear; [progress] maps it from
  /// [_from] to [_to] through [curve].
  final AnimationController _run;
  double _from = 0;
  double _to = 0;
  ChromeState _state = const ChromeState();
  Duration _settleUntil = Duration.zero;
  bool _reduceMotion = false;

  /// 0 shown → 1 hidden.
  late final Animation<double> progress = _ChromeProgress(this);

  double get _value => _from + (_to - _from) * curve.transform(_run.value.clamp(0.0, 1.0));

  bool get hidden => _state.hidden;

  @visibleForTesting
  ChromeState get state => _state;

  set reduceMotion(bool value) => _reduceMotion = value;

  /// A navigation happened: chrome back at once, scrolling ignored briefly.
  void settle() {
    _settleUntil = _clock() + settleWindow;
    _state = ChromeState(lastY: _state.lastY);
    _jump(0);
    notifyListeners();
  }

  /// A scroll of the screen's main list ([y] its offset, [scrollable] its
  /// total travel).
  void onScroll({required double y, required double scrollable, bool keyboardOpen = false}) {
    final offset = y < 0 ? 0.0 : y;
    if (_clock() < _settleUntil) {
      _apply(ChromeState(lastY: offset));
      return;
    }
    _apply(_state.next(y: offset, scrollable: scrollable, keyboardOpen: keyboardOpen));
  }

  /// The keyboard opened or a field took focus: chrome stays (and comes back).
  void onKeyboard({required bool open}) {
    if (open && _state.hidden) _apply(ChromeState(lastY: _state.lastY));
  }

  void _apply(ChromeState next) {
    final changed = next.hidden != _state.hidden;
    _state = next;
    if (!changed) return;
    final target = next.hidden ? 1.0 : 0.0;
    if (_reduceMotion) {
      _jump(target);
    } else {
      // A CSS transition retargeted mid-flight: a new run from the current
      // value, its duration shortened to the distance left to cover.
      final from = _value;
      _from = from;
      _to = target;
      _run
        ..duration = duration * (target - from).abs()
        ..forward(from: 0);
    }
    notifyListeners();
  }

  void _jump(double value) {
    _run.stop();
    _from = value;
    _to = value;
    _run.value = 1;
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }
}

class _ChromeProgress extends Animation<double> with AnimationWithParentMixin<double> {
  _ChromeProgress(this._owner);

  final ChromeController _owner;

  @override
  Animation<double> get parent => _owner._run;

  @override
  double get value => _owner._value;
}

/// Gives the chrome under a screen access to its [ChromeController].
class ChromeScope extends InheritedNotifier<ChromeController> {
  const ChromeScope({super.key, required ChromeController controller, required super.child})
    : super(notifier: controller);

  static ChromeController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChromeScope>()?.notifier;

  /// The controller without subscribing to its changes (for animations).
  static ChromeController? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChromeScope>()?.notifier;
}

/// Moves [child] by [distance] (logical px, signed) as the chrome hides, and
/// stops it taking touches once it has gone, as `pointer-events: none` does.
///
/// By default it rides the shared chrome animation. A piece with its own CSS
/// transition (the Instant Match dock: 0.28 s, `cubic(0.22, 1, 0.36, 1)`,
/// also fading) passes [duration] and [curve] and animates on its own.
class ChromeSlide extends StatelessWidget {
  const ChromeSlide({
    super.key,
    required this.distance,
    required this.child,
    this.fade = false,
    this.duration,
    this.curve = Curves.linear,
  });

  final double distance;
  final bool fade;
  final Duration? duration;
  final Curve curve;
  final Widget child;

  Widget _place(double t, bool hidden, Widget? child) {
    // One tree at rest and in motion, so nothing below is ever remounted.
    final moved = Transform.translate(
      offset: Offset(0, distance * t),
      child: child,
    );
    // Touches follow what is drawn, not the hidden flag: the flag turns on
    // at the start of the slide-out (bar still fully on screen) and a stalled
    // or cut-short slide (tickers muted while a page covers this one) left a
    // visible bar letting taps through to the page under it — a tap on Home
    // opened the event card beneath (owner report, 2026-11-27). Now the bar
    // stops taking touches only once it is more than half way off screen.
    return IgnorePointer(
      ignoring: hidden && t >= 0.5,
      child: fade
          ? Opacity(opacity: (1 - t).clamp(0.0, 1.0), child: moved)
          : moved,
    );
  }

  @override
  Widget build(BuildContext context) {
    final own = duration;
    if (own != null) {
      final chrome = ChromeScope.maybeOf(context);
      final hidden = chrome?.hidden ?? false;
      return TweenAnimationBuilder<double>(
        tween: Tween(end: hidden ? 1 : 0),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : own,
        curve: curve,
        child: child,
        builder: (context, t, child) => _place(t, hidden, child),
      );
    }
    final chrome = ChromeScope.read(context);
    if (chrome == null) return _place(0, false, child);
    return AnimatedBuilder(
      animation: chrome.progress,
      child: child,
      builder: (context, child) => _place(chrome.progress.value, chrome.hidden, child),
    );
  }
}
