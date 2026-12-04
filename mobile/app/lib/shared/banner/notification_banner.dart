import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../widgets/activity_cover.dart';
import '../widgets/calendar_badge.dart';
import '../widgets/user_avatar.dart';
import 'banner_controller.dart';

/// Instant notifications: a card that comes out of the top centre of the
/// screen and grows as it moves down to its place.
///
/// The card is laid out once, at its full size. Only its position and the shape
/// it is drawn in move, so a frame of the animation builds and lays out nothing.
class NotificationBanner extends ConsumerStatefulWidget {
  const NotificationBanner({super.key});

  @override
  ConsumerState<NotificationBanner> createState() => _NotificationBannerState();
}

class _NotificationBannerState extends ConsumerState<NotificationBanner> with SingleTickerProviderStateMixin {
  static const double _gap = 6;
  static const double _maxWidth = 380;
  static const Duration _leaveTime = Duration(milliseconds: 260);
  static const Curve _leaveCurve = Cubic(0.5, 0, 0.75, 0.4);
  static final SpringDescription _spring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 170, ratio: 0.86);

  /// 0 above the screen's edge → 1 in place.
  late final AnimationController _progress = AnimationController.unbounded(vsync: this);
  late final Animation<double> _contentOpacity = _ContentOpacity(_progress);
  late final AppLifecycleListener _lifecycle;
  BannerPhase _phase = BannerPhase.hidden;

  /// A new card each time one was swiped off the screen.
  int _card = 0;

  BannerController get _banner => ref.read(bannerControllerProvider.notifier);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onInactive: () => _banner.pause('lifecycle'),
      onHide: () => _banner.pause('lifecycle'),
      onPause: () => _banner.pause('lifecycle'),
      onResume: () => _banner.resume('lifecycle'),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _follow(BannerPhase phase) {
    if (phase == _phase) return;
    _phase = phase;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    switch (phase) {
      case BannerPhase.hidden:
        _progress.value = 0;
      case BannerPhase.open:
        if (reduceMotion) {
          _progress.value = 1;
        } else {
          unawaited(_progress.animateWith(SpringSimulation(_spring, _progress.value, 1, 0)));
        }
      case BannerPhase.leaving:
        if (reduceMotion) {
          _banner.finish();
        } else {
          unawaited(
            _progress.animateTo(0, duration: _leaveTime, curve: _leaveCurve).then((_) {
              if (mounted && _phase == BannerPhase.leaving) _banner.finish();
            }),
          );
        }
    }
  }

  void _press(bool down) {
    if (!mounted) return;
    if (down) {
      _banner
        ..pause('press')
        ..hold('press');
    } else {
      _banner
        ..resume('press')
        ..release('press');
    }
  }

  void _swiping(bool active) {
    if (!mounted) return;
    active ? _banner.hold('swipe') : _banner.release('swipe');
  }

  void _cardGone(String key) {
    if (!mounted) return;
    // Whatever comes next opens from the top again.
    setState(() => _card++);
    _phase = BannerPhase.hidden;
    _progress.value = 0;
    _banner.dismissNow(key);
    _follow(ref.read(bannerControllerProvider).phase);
  }

  void _open(BannerItem item) {
    _banner.dismiss(item.key);
    item.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(bannerControllerProvider.select((s) => s.phase), (_, next) => _follow(next));
    final items = ref.watch(bannerControllerProvider.select((s) => s.visible));
    if (items.isEmpty) return const SizedBox.shrink();

    final top = MediaQuery.viewPaddingOf(context).top + _gap;
    final single = items.length == 1 ? items.first : null;
    return Positioned(
      key: ValueKey(_card),
      top: top,
      left: 12,
      right: 12,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: RepaintBoundary(
            child: Listener(
              onPointerDown: (_) => _press(true),
              onPointerUp: (_) => _press(false),
              onPointerCancel: (_) => _press(false),
              // One notification: the whole card goes with the finger.
              child: _SwipeAway(
                enabled: single != null,
                onSwiping: _swiping,
                onGone: () => _cardGone(items.first.key),
                child: MatrixTransition(
                  animation: _progress,
                  onTransform: (p) => Matrix4.translationValues(0, -(top + _CardShape.startHeight + 8) * (1 - p), 0),
                  child: CustomPaint(
                    painter: _CardPainter(_progress, context.colors),
                    child: ClipRRect(
                      clipper: _CardClipper(_progress),
                      child: FadeTransition(
                        opacity: _contentOpacity,
                        child: _Rows(
                          items: items,
                          onOpen: _open,
                          onSwiping: _swiping,
                          onGone: (key) => _banner.dismissNow(key),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The card's outline on its way down: a small drop at the top centre that
/// widens into the full card.
abstract final class _CardShape {
  static const double startWidth = 64;
  static const double startHeight = 22;
  static const double _radius = 24;

  /// It clears the screen's edge before it starts to widen.
  static const double _growFrom = 0.12;

  static double grown(double progress) => ((progress - _growFrom) / (1 - _growFrom)).clamp(0.0, 1.0);

  static RRect at(Size size, double progress) {
    final g = grown(progress);
    final width = lerpDouble(math.min(startWidth, size.width), size.width, g)!;
    final height = lerpDouble(math.min(startHeight, size.height), size.height, g)!;
    return RRect.fromRectAndRadius(
      Rect.fromLTWH((size.width - width) / 2, 0, width, height),
      Radius.circular(math.min(_radius, height / 2)),
    );
  }
}

class _ContentOpacity extends Animation<double> with AnimationWithParentMixin<double> {
  _ContentOpacity(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value => ((_CardShape.grown(parent.value) - 0.5) / 0.45).clamp(0.0, 1.0);
}

class _CardClipper extends CustomClipper<RRect> {
  _CardClipper(this.progress) : super(reclip: progress);

  final Animation<double> progress;

  @override
  RRect getClip(Size size) => _CardShape.at(size, progress.value);

  @override
  bool shouldReclip(_CardClipper old) => old.progress != progress;
}

class _CardPainter extends CustomPainter {
  _CardPainter(this.progress, this.colors) : super(repaint: progress);

  final Animation<double> progress;
  final MeetifyyColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _CardShape.at(size, progress.value);
    canvas
      ..drawRRect(
        shape.shift(const Offset(0, 4)),
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, colors.isDark ? 0.45 : 0.14)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      )
      ..drawRRect(shape.inflate(1), Paint()..color = colors.border)
      ..drawRRect(shape, Paint()..color = colors.bgWhite);
  }

  @override
  bool shouldRepaint(_CardPainter old) => old.colors != colors || old.progress != progress;
}

/// The card's rows. One that arrives pushes the others down; one that leaves
/// closes up.
class _Rows extends StatefulWidget {
  const _Rows({required this.items, required this.onOpen, required this.onSwiping, required this.onGone});

  final List<BannerItem> items;
  final ValueChanged<BannerItem> onOpen;
  final ValueChanged<bool> onSwiping;
  final ValueChanged<String> onGone;

  @override
  State<_Rows> createState() => _RowsState();
}

class _RowsState extends State<_Rows> {
  late List<BannerItem> _shown = widget.items;

  /// What the card opened with is simply there.
  late final Set<String> _first = {for (final item in widget.items) item.key};

  @override
  void didUpdateWidget(_Rows old) {
    super.didUpdateWidget(old);
    if (identical(old.items, widget.items)) return;
    final next = [...widget.items];
    final present = {for (final item in next) item.key};
    for (final (index, item) in _shown.indexed) {
      if (!present.contains(item.key)) next.insert(math.min(index, next.length), item);
    }
    _shown = next;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final present = {for (final item in widget.items) item.key};
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, item) in _shown.indexed)
          TweenAnimationBuilder<double>(
            key: ValueKey(item.key),
            tween: Tween(begin: _first.contains(item.key) ? 1 : 0, end: present.contains(item.key) ? 1 : 0),
            duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 300),
            curve: const Cubic(0.22, 1, 0.36, 1),
            onEnd: () {
              if (widget.items.any((i) => i.key == item.key)) return;
              setState(() => _shown = [..._shown]..removeWhere((i) => i.key == item.key));
            },
            builder: (_, t, child) => ClipRect(
              clipBehavior: t == 1 ? Clip.none : Clip.hardEdge,
              child: Align(alignment: Alignment.bottomCenter, heightFactor: t, child: child),
            ),
            child: IgnorePointer(
              ignoring: !present.contains(item.key),
              child: _SwipeAway(
                enabled: widget.items.length > 1,
                onSwiping: widget.onSwiping,
                onGone: () => widget.onGone(item.key),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onOpen(item),
                  child: _BannerRow(item: item, showDivider: index > 0),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Follows a sideways finger, then flies off with its speed or settles back.
class _SwipeAway extends StatefulWidget {
  const _SwipeAway({required this.enabled, required this.onSwiping, required this.onGone, required this.child});

  final bool enabled;
  final ValueChanged<bool> onSwiping;
  final VoidCallback onGone;
  final Widget child;

  @override
  State<_SwipeAway> createState() => _SwipeAwayState();
}

class _SwipeAwayState extends State<_SwipeAway> with SingleTickerProviderStateMixin {
  static const double _distance = 72;
  static const double _speed = 500;
  static final SpringDescription _spring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: 1);

  late final AnimationController _x = AnimationController.unbounded(vsync: this);

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  void _end(double speed) {
    final away = _x.value.abs() > _distance || speed.abs() > _speed;
    final direction = (speed.abs() > _speed ? speed : _x.value).sign;
    final target = away ? direction * MediaQuery.sizeOf(context).width : 0.0;
    final motion = SpringSimulation(_spring, _x.value, target, speed, tolerance: const Tolerance(distance: 1, velocity: 40));
    _x.animateWith(motion).whenCompleteOrCancel(() {
      // Caught again before it left: the next release decides.
      if (!mounted || _x.value != target && (_x.value - target).abs() > 2) {
        if (!mounted) widget.onSwiping(false);
        return;
      }
      if (away) widget.onGone();
      widget.onSwiping(false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragStart: widget.enabled ? (_) => widget.onSwiping(true) : null,
      onHorizontalDragUpdate: widget.enabled ? (d) => _x.value += d.delta.dx : null,
      onHorizontalDragEnd: widget.enabled ? (d) => _end(d.velocity.pixelsPerSecond.dx) : null,
      child: MatrixTransition(
        animation: _x,
        onTransform: (x) => Matrix4.translationValues(x, 0, 0),
        child: widget.child,
      ),
    );
  }
}

class _BannerRow extends StatelessWidget {
  const _BannerRow({required this.item, required this.showDivider});

  static const double height = 64;

  final BannerItem item;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bodyLine = TweenAnimationBuilder<double>(
      key: ValueKey('banner-rev-${item.key}-${item.revision}'),
      tween: Tween<double>(begin: 1, end: 0),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: const Cubic(0.22, 1, 0.36, 1),
      builder: (context, t, child) => Transform.translate(
        offset: Offset(0, 3 * t),
        child: Opacity(opacity: (1 - 0.35 * t).clamp(0.0, 1.0), child: child),
      ),
      child: Text.rich(
        TextSpan(
          style: MeetifyyFonts.interStyle(
            size: 12.8,
            height: 1.3,
            color: colors.textMuted,
          ),
          children: [
            if (item.actor != null && item.actor!.isNotEmpty)
              TextSpan(
                text: '${item.actor!}: ',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            TextSpan(text: item.body),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    // The card's rows have a fixed height, so their text is capped
    // at 1.5x, as a transient banner (D-099); the full item opens on a tap.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: SizedBox(
      height: height,
      child: Stack(
        children: [
          if (showDivider)
            Positioned(
              top: 0,
              left: 64,
              right: 18,
              child: Container(height: 1, color: colors.border),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 12, right: 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (item.variant == BannerVariant.activity)
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ActivityCoverImage(
                          seed: item.title,
                          size: 40,
                          borderRadius: 10,
                          coverImage: item.avatar,
                        ),
                        if (item.activityDate != null &&
                            item.activityDate!.isNotEmpty)
                          Positioned(
                            right: -6,
                            bottom: -4,
                            child: CalendarBadge(
                              date: item.activityDate,
                              size: CalendarBadgeSize.badge,
                              sentenceCaseMonth: false,
                              borderColor: colors.bgWhite,
                            ),
                          ),
                      ],
                    ),
                  )
                else
                  UserAvatar(
                    avatar: item.avatar,
                    size: 40,
                    name: item.title,
                    group: item.isGroup,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 14,
                                weight: FontWeight.w600,
                                height: 1.25,
                                letterSpacingEm: -0.005,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                          if (item.count > 1) ...[
                            const SizedBox(width: 6),
                            Container(
                              height: 18,
                              constraints: const BoxConstraints(minWidth: 18),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 5),
                              decoration: BoxDecoration(
                                color: colors.primaryInk,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '${item.count}',
                                style: MeetifyyFonts.interStyle(
                                  size: 10.88,
                                  weight: FontWeight.w700,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      bodyLine,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }
}
