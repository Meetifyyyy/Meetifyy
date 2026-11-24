import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../widgets/activity_cover.dart';
import '../widgets/calendar_badge.dart';
import '../widgets/user_avatar.dart';
import 'island_controller.dart';

/// Floating top Dynamic-Island alert overlay matching
/// `shared/notifications/island/NotificationIsland.jsx` + `.module.css`.
///
/// Phased animation sequence:
/// 1. `hidden → pill`: drops into top centre (`120 × 36`, logo + blue dot) for a `550 ms` beat.
/// 2. `pill → expanded`: springs to full width (`min(380, vw - 24)` × `rows * 64`).
/// 3. `gathering → hidden`: shrinks cleanly back to the pill, holds `200 ms`, then lifts out.
/// Supports horizontal swipe-to-dismiss (`|dx| > 72` or `|vx| > 500`) and pauses
/// timers automatically when touched or backgrounded.
class NotificationIsland extends ConsumerStatefulWidget {
  const NotificationIsland({super.key});

  @override
  ConsumerState<NotificationIsland> createState() =>
      _NotificationIslandState();
}

class _NotificationIslandState extends ConsumerState<NotificationIsland>
    with TickerProviderStateMixin {
  static const double _pillWidth = 120;
  static const double _pillHeight = 36;
  static const double _pillRadius = 18;
  static const double _expandedRadius = 24;
  static const double _rowHeight = 64;
  static const Duration _pillBeat = Duration(milliseconds: 550);
  static const Duration _gatherBeat = Duration(milliseconds: 200);

  static final SpringDescription _popSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 240, ratio: 0.77);
  static final SpringDescription _morphSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 230, ratio: 0.82);
  static final SpringDescription _gatherSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 220, ratio: 1.0);

  late final AnimationController _entryController =
      AnimationController.unbounded(vsync: this, value: 0);
  late final AnimationController _expandController =
      AnimationController.unbounded(vsync: this, value: 0);
  late final AppLifecycleListener _lifecycle;

  Timer? _beatTimer;
  Timer? _gatherTimer;
  IslandPhase _lastPhase = IslandPhase.hidden;
  double _wholeDragX = 0;
  bool _anyRowLifted = false;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onInactive: () =>
          ref.read(islandControllerProvider.notifier).pause('lifecycle'),
      onHide: () =>
          ref.read(islandControllerProvider.notifier).pause('lifecycle'),
      onPause: () =>
          ref.read(islandControllerProvider.notifier).pause('lifecycle'),
      onResume: () =>
          ref.read(islandControllerProvider.notifier).resume('lifecycle'),
    );
  }

  @override
  void dispose() {
    _beatTimer?.cancel();
    _gatherTimer?.cancel();
    _lifecycle.dispose();
    _entryController.dispose();
    _expandController.dispose();
    super.dispose();
  }

  void _syncPhaseTransition(IslandPhase nextPhase) {
    if (nextPhase == _lastPhase) return;
    _lastPhase = nextPhase;
    _beatTimer?.cancel();
    _gatherTimer?.cancel();

    final notifier = ref.read(islandControllerProvider.notifier);

    switch (nextPhase) {
      case IslandPhase.hidden:
        _wholeDragX = 0;
        _anyRowLifted = false;
        _entryController.value = 0;
        _expandController.value = 0;
        notifier.release('motion');
      case IslandPhase.pill:
        _wholeDragX = 0;
        _anyRowLifted = false;
        if (_reduceMotion) {
          _entryController.value = 1;
          _expandController.value = 1;
          notifier.markShown();
        } else {
          notifier.pause('motion');
          unawaited(
            _entryController.animateWith(
              SpringSimulation(_popSpring, _entryController.value, 1, 0),
            ),
          );
          _beatTimer = Timer(_pillBeat, () {
            if (!mounted) return;
            notifier.markShown();
          });
        }
      case IslandPhase.expanded:
        if (_reduceMotion) {
          _entryController.value = 1;
          _expandController.value = 1;
          notifier.resume('motion');
        } else {
          notifier.pause('motion');
          if (_entryController.value < 0.99) {
            unawaited(
              _entryController.animateWith(
                SpringSimulation(_popSpring, _entryController.value, 1, 0),
              ),
            );
          }
          if (_expandController.value < 0.99) {
            unawaited(
              _expandController
                  .animateWith(
                    SpringSimulation(_morphSpring, _expandController.value, 1, 0),
                  )
                  .whenComplete(() {
                if (mounted) notifier.resume('motion');
              }),
            );
          } else {
            notifier.resume('motion');
          }
        }
      case IslandPhase.gathering:
        if (_reduceMotion) {
          notifier.finish();
        } else {
          notifier.pause('motion');
          unawaited(
            _expandController
                .animateWith(
                  SpringSimulation(_gatherSpring, _expandController.value, 0, 0),
                )
                .whenComplete(() {
              if (!mounted || _lastPhase != IslandPhase.gathering) return;
              _gatherTimer = Timer(_gatherBeat, () {
                if (!mounted || _lastPhase != IslandPhase.gathering) return;
                unawaited(
                  _entryController
                      .animateWith(
                        SpringSimulation(
                          _gatherSpring,
                          _entryController.value,
                          0,
                          0,
                        ),
                      )
                      .whenComplete(() {
                    if (mounted && _lastPhase == IslandPhase.gathering) {
                      notifier.resume('motion');
                      notifier.finish();
                    }
                  }),
                );
              });
            }),
          );
        }
    }
  }

  void _onWholeSwipeUpdate(DragUpdateDetails d) {
    setState(() => _wholeDragX += d.delta.dx);
  }

  void _onWholeSwipeEnd(DragEndDetails d, String key) {
    final notifier = ref.read(islandControllerProvider.notifier);
    notifier.release('swipe');
    notifier.resume('press');
    final vx = d.velocity.pixelsPerSecond.dx;
    if (_wholeDragX.abs() > 72 || vx.abs() > 500) {
      notifier.dismissNow(key);
      _wholeDragX = 0;
    } else {
      setState(() => _wholeDragX = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(islandControllerProvider);
    ref.listen<IslandPhase>(
      islandControllerProvider.select((s) => s.phase),
      (_, next) => _syncPhaseTransition(next),
    );
    if (state.phase != _lastPhase) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPhaseTransition(state.phase);
      });
    }

    if (state.phase == IslandPhase.hidden && _entryController.value <= 0.001) {
      return const SizedBox.shrink();
    }

    final colors = context.colors;
    final dark = colors.isDark;
    final bg = dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final fg = dark ? const Color(0xFFFFFFFF) : const Color(0xFF0B1220);
    final muted = dark
        ? const Color.fromRGBO(255, 255, 255, 0.62)
        : const Color(0xFF5A6478);
    final border = dark
        ? const Color.fromRGBO(255, 255, 255, 0.18)
        : const Color.fromRGBO(15, 23, 42, 0.14);
    final divider = dark
        ? const Color.fromRGBO(255, 255, 255, 0.10)
        : const Color.fromRGBO(15, 23, 42, 0.08);
    final accent = dark ? const Color(0xFF7965FB) : const Color(0xFF5C47FA);
    final dropShadow = dark
        ? const Color.fromRGBO(0, 0, 0, 0.50)
        : const Color.fromRGBO(15, 23, 42, 0.12);

    final vw = MediaQuery.sizeOf(context).width;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final expandedWidth = math.min(380.0, vw - 24.0);
    final rowCount = math.max(1, state.visible.length);
    final expandedHeight = rowCount * _rowHeight;

    final notifier = ref.read(islandControllerProvider.notifier);

    final rawRows = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < state.visible.length; i++)
          _IslandRow(
            key: ValueKey('island-row-${state.visible[i].key}'),
            item: state.visible[i],
            showDivider: i > 0,
            multiRow: state.visible.length > 1,
            reduceMotion: _reduceMotion,
            bg: bg,
            fg: fg,
            muted: muted,
            divider: divider,
            accent: accent,
            border: border,
            onTap: () {
              final item = state.visible[i];
              notifier.dismiss(item.key);
              item.onOpen();
            },
            onRowSwipeDismiss: notifier.dismissNow,
            onHold: (hold) {
              if (mounted && _anyRowLifted != hold) {
                setState(() => _anyRowLifted = hold);
              }
              hold ? notifier.hold('lift') : notifier.release('lift');
            },
          ),
      ],
    );

    final rowsColumn = _reduceMotion
        ? rawRows
        : AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: const Cubic(0.22, 1, 0.36, 1),
            alignment: Alignment.topCenter,
            child: rawRows,
          );

    return Positioned(
      top: topInset + 6,
      left: 0,
      right: 0,
      child: Align(
        alignment: Alignment.topCenter,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: Listenable.merge([_entryController, _expandController]),
            child: rowsColumn,
            builder: (context, cachedRows) {
              final entry = _entryController.value.clamp(0.0, 1.15);
              final open = _expandController.value.clamp(0.0, 1.0);
              final curWidth = _pillWidth + (expandedWidth - _pillWidth) * open;
              final curHeight =
                  _pillHeight + (expandedHeight - _pillHeight) * open;
              final curRadius =
                  _pillRadius + (_expandedRadius - _pillRadius) * open;
              final entryScale = 0.55 + 0.45 * entry.clamp(0.0, 1.0);
              final entryDy = -14.0 * (1.0 - entry.clamp(0.0, 1.0));
              final entryOpacity = entry.clamp(0.0, 1.0);

              final logoOpacity = (1.0 - (open / 0.6)).clamp(0.0, 1.0);
              final logoScale = 1.0 - 0.7 * (open / 0.6).clamp(0.0, 1.0);
              final dotOpacity =
                  (1.0 - ((open - 0.14).clamp(0.0, 0.26) / 0.26)).clamp(0.0, 1.0);
              final contentOpacity = ((open - 0.15) / 0.85).clamp(0.0, 1.0);
              final contentScale = 0.94 + 0.06 * open;

              final singleItem =
                  state.visible.length == 1 ? state.visible.first : null;
              final unclipForLift =
                  _anyRowLifted && state.visible.length > 1 && open >= 0.99;

              return Transform.translate(
                offset: Offset(_wholeDragX, entryDy),
                child: Transform.scale(
                  scale: entryScale,
                  alignment: Alignment.topCenter,
                  child: Opacity(
                    opacity: entryOpacity,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) {
                        notifier.pause('press');
                        notifier.hold('press');
                      },
                      onPointerUp: (_) {
                        notifier.resume('press');
                        notifier.release('press');
                      },
                      onPointerCancel: (_) {
                        notifier.resume('press');
                        notifier.release('press');
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: singleItem != null
                            ? (_) {
                                notifier.hold('swipe');
                                notifier.pause('press');
                              }
                            : null,
                        onHorizontalDragUpdate:
                            singleItem != null ? _onWholeSwipeUpdate : null,
                        onHorizontalDragEnd: singleItem != null
                            ? (d) => _onWholeSwipeEnd(d, singleItem.key)
                            : null,
                        onHorizontalDragCancel: singleItem != null
                            ? () {
                                notifier.release('swipe');
                                notifier.resume('press');
                                setState(() => _wholeDragX = 0);
                              }
                            : null,
                        child: Container(
                          width: curWidth,
                          height: curHeight,
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(curRadius),
                            border: Border.all(color: border),
                            boxShadow: [
                              BoxShadow(
                                offset: const Offset(0, 2),
                                blurRadius: 5,
                                color: dropShadow,
                              ),
                            ],
                          ),
                          clipBehavior:
                              unclipForLift ? Clip.none : Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (logoOpacity > 0.01)
                                Positioned(
                                  left: 10 + 2 * open,
                                  top: 0,
                                  bottom: 0,
                                  child: Center(
                                    child: Opacity(
                                      opacity: logoOpacity,
                                      child: Transform.scale(
                                        scale: logoScale,
                                        child: Image.asset(
                                          'assets/images/brand/logo_mark.png',
                                          width: 24,
                                          height: 24,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, _, _) => const Icon(
                                            IconData(0),
                                            size: 0,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (dotOpacity > 0.01)
                                Positioned(
                                  right: 14,
                                  top: 0,
                                  bottom: 0,
                                  child: Center(
                                    child: Opacity(
                                      opacity: dotOpacity,
                                      child: Container(
                                        width: 8,
                                        height: 8,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFF2563EB),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (contentOpacity > 0.01 &&
                                  state.visible.isNotEmpty)
                                Opacity(
                                  opacity: contentOpacity,
                                  child: Transform.scale(
                                    scale: contentScale,
                                    alignment: Alignment.topCenter,
                                    child: SingleChildScrollView(
                                      physics:
                                          const NeverScrollableScrollPhysics(),
                                      child: cachedRows,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _IslandRow extends StatefulWidget {
  const _IslandRow({
    super.key,
    required this.item,
    required this.showDivider,
    required this.multiRow,
    required this.reduceMotion,
    required this.bg,
    required this.fg,
    required this.muted,
    required this.divider,
    required this.accent,
    required this.border,
    required this.onTap,
    required this.onRowSwipeDismiss,
    required this.onHold,
  });

  final IslandItem item;
  final bool showDivider;
  final bool multiRow;
  final bool reduceMotion;
  final Color bg;
  final Color fg;
  final Color muted;
  final Color divider;
  final Color accent;
  final Color border;
  final VoidCallback onTap;
  final ValueChanged<String> onRowSwipeDismiss;
  final ValueChanged<bool> onHold;

  @override
  State<_IslandRow> createState() => _IslandRowState();
}

class _IslandRowState extends State<_IslandRow> {
  double _dragX = 0;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final lifted = widget.multiRow && _dragX.abs() > 2;

    final bodyLine = TweenAnimationBuilder<double>(
      key: ValueKey('island-rev-${item.key}-${item.revision}'),
      tween: Tween<double>(begin: 1, end: 0),
      duration: widget.reduceMotion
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
            color: widget.muted,
          ),
          children: [
            if (item.actor != null && item.actor!.isNotEmpty)
              TextSpan(
                text: '${item.actor!}: ',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: widget.fg,
                ),
              ),
            TextSpan(text: item.body),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    // The island morphs between rows of a fixed height, so its text is capped
    // at 1.5x, as a transient banner (D-099); the full item opens on a tap.
    final rowContent = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: SizedBox(
      height: _NotificationIslandState._rowHeight,
      child: Stack(
        children: [
          if (widget.showDivider && !lifted)
            Positioned(
              top: 0,
              left: 64,
              right: 18,
              child: Container(height: 1, color: widget.divider),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 12, right: 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (item.variant == IslandVariant.activity)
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
                              borderColor: widget.bg,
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
                                color: widget.fg,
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
                                color: widget.accent,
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

    final decorated = lifted
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: widget.bg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: widget.border),
            ),
            child: rowContent,
          )
        : rowContent;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onHorizontalDragStart: widget.multiRow
          ? (_) => widget.onHold(true)
          : null,
      onHorizontalDragUpdate: widget.multiRow
          ? (d) => setState(() => _dragX += d.delta.dx)
          : null,
      onHorizontalDragEnd: widget.multiRow
          ? (d) {
              widget.onHold(false);
              final vx = d.velocity.pixelsPerSecond.dx;
              if (_dragX.abs() > 72 || vx.abs() > 500) {
                widget.onRowSwipeDismiss(item.key);
              } else {
                setState(() => _dragX = 0);
              }
            }
          : null,
      onHorizontalDragCancel: widget.multiRow
          ? () {
              widget.onHold(false);
              setState(() => _dragX = 0);
            }
          : null,
      child: Transform.translate(
        offset: Offset(_dragX, 0),
        child: decorated,
      ),
    );
  }
}
