import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/session/session_controller.dart';
import '../../core/theme/theme_reveal.dart';
import '../../features/communities/communities.dart';
import '../../shared/widgets/floating_glass_card.dart';
import '../../shared/widgets/user_avatar.dart';

/// Opens and closes the shell's drawer.
class AppDrawerController extends ChangeNotifier {
  bool _open = false;
  bool _instant = false;

  bool get isOpen => _open;

  /// The next change happens without motion (a page has covered the shell).
  bool get takeInstant {
    final value = _instant;
    _instant = false;
    return value;
  }

  void open() => _set(true);

  void close() => _set(false);

  /// Closes with no motion: the drawer was already hidden under a new page.
  void closeInstantly() {
    if (!_open) return;
    _instant = true;
    _set(false);
  }

  void _set(bool value) {
    if (_open == value) return;
    _open = value;
    notifyListeners();
  }
}

/// Gives Home's header the drawer to open.
class AppDrawerScope extends InheritedNotifier<AppDrawerController> {
  const AppDrawerScope({super.key, required AppDrawerController controller, required super.child})
    : super(notifier: controller);

  static AppDrawerController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppDrawerScope>()?.notifier;
}

/// Where the drawer's links go; the shell decides how (D-045 routes).
class AppDrawerActions {
  const AppDrawerActions({
    required this.onProfile,
    required this.onSettings,
    required this.onCommunity,
    required this.onAllCommunities,
    this.onComponentLab,
  });

  /// The profile card (null) or one of its counts (`followers`, `following`).
  final void Function(String? list) onProfile;
  final VoidCallback onSettings;
  final ValueChanged<String> onCommunity;
  final ValueChanged<bool> onAllCommunities;

  /// Opens the Component Lab; null hides its row. Development builds only, a
  /// temporary shortcut until the screens are reviewed (the owner's request,
  /// 2026-11-19).
  final VoidCallback? onComponentLab;
}

/// The phone navigation drawer (Header.jsx `mobileDrawer`, measured in the
/// shipped app): a `min(300, 84 %)` panel from the left with a 22 px rounded
/// edge over a scrim, opening in 0.34 s (`cubic(0.2, 0, 0, 1)`), closing in
/// 0.25 s (`cubic(0.4, 0, 1, 1)`, the scrim linear). It sits above the bottom
/// nav inside the shell's own page, so a page opened from it slides over the
/// screen with the drawer still on it, as the Capacitor app's window snapshot
/// does.
class AppDrawer extends StatefulWidget {
  const AppDrawer({
    super.key,
    required this.controller,
    required this.actions,
    this.onVisibilityChanged,
  });

  final AppDrawerController controller;
  final AppDrawerActions actions;

  /// Fired when the drawer enters or completely leaves the screen (including
  /// its slide animation) so the shell can freeze the static background tab.
  final ValueChanged<bool>? onVisibilityChanged;

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends State<AppDrawer> with SingleTickerProviderStateMixin {
  static const _openCurve = Cubic(0.2, 0, 0, 1);
  static const _closeCurve = Cubic(0.4, 0, 1, 1);

  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    reverseDuration: const Duration(milliseconds: 250),
  );
  late final Animation<double> _panel =
      CurvedAnimation(parent: _motion, curve: _openCurve, reverseCurve: _closeCurve.flipped);
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(-1, 0),
    end: Offset.zero,
  ).animate(_panel);
  late final Animation<double> _scrim = CurvedAnimation(parent: _motion, curve: _openCurve);

  final SnapshotController _panelSnapshot = SnapshotController();
  PerformanceModeRequestHandle? _perfHandle;
  bool _visible = false;
  bool _everOpened = false;

  /// The panel has been fully open once, so its content is built and painted.
  bool _settledOpenOnce = false;

  /// A finger is sliding the open panel (owner, 2026-11-25: slide to close).
  bool _dragging = false;
  double _panelWidth = 300;

  void _onSlideStart(DragStartDetails _) {
    if (!widget.controller.isOpen) return;
    _dragging = true;
    _motion.stop();
    if (_settledOpenOnce && !_panelSnapshot.allowSnapshotting) _panelSnapshot.allowSnapshotting = true;
    _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
  }

  void _onSlideUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    // Follows the finger leftwards only; the panel never opens past rest.
    _motion.value = (_motion.value + d.delta.dx / _panelWidth).clamp(0.0, 1.0);
  }

  void _onSlideEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final v = d.velocity.pixelsPerSecond.dx;
    if (v < -350 || (_motion.value < 0.65 && v <= 350)) {
      widget.controller.close();
    } else {
      unawaited(_motion.forward());
    }
  }

  @override
  void initState() {
    super.initState();
    _visible = !_motion.isDismissed;
    _everOpened = _visible;
    _motion.addStatusListener(_onMotionStatus);
    widget.controller.addListener(_sync);
  }

  void _syncPerfAndSnapshot(AnimationStatus status) {
    final sliding = status == AnimationStatus.forward || status == AnimationStatus.reverse;
    // Slide the panel as one texture (no re-rasterising its shadow, glass
    // card and lists every frame; Impeller has no raster cache). Always on the
    // way out; on the way in once it has been fully open before (it is kept
    // built offstage after that), so only the very first open stays live for
    // the avatars and communities filling in.
    final shouldSnap = status == AnimationStatus.reverse ||
        (status == AnimationStatus.forward && _settledOpenOnce);
    if (_panelSnapshot.allowSnapshotting != shouldSnap) {
      _panelSnapshot.allowSnapshotting = shouldSnap;
    }
    if (sliding) {
      _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    } else {
      _perfHandle?.dispose();
      _perfHandle = null;
    }
  }

  void _onMotionStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _settledOpenOnce = true;
    _syncPerfAndSnapshot(status);
    final nextVisible = status != AnimationStatus.dismissed;
    if (nextVisible != _visible && mounted) {
      setState(() => _visible = nextVisible);
      widget.onVisibilityChanged?.call(nextVisible);
    }
  }

  @override
  void didUpdateWidget(AppDrawer old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
  }

  void _sync() {
    final instant = widget.controller.takeInstant || MediaQuery.disableAnimationsOf(context);
    if (widget.controller.isOpen) {
      _everOpened = true;
      if (!_visible) {
        _visible = true;
        widget.onVisibilityChanged?.call(true);
      }
      if (instant) {
        _motion.value = 1;
      } else {
        unawaited(_motion.forward());
      }
    } else {
      if (instant) {
        _motion.value = 0;
        if (_visible) {
          _visible = false;
          widget.onVisibilityChanged?.call(false);
        }
      } else {
        unawaited(_motion.reverse());
      }
    }
    _syncPerfAndSnapshot(_motion.status);
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _perfHandle?.dispose();
    _perfHandle = null;
    _panelSnapshot.dispose();
    _motion
      ..removeStatusListener(_onMotionStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Never inflate the drawer at app launch before the user opens it once.
    if (!_everOpened) return const SizedBox.shrink();
    final colors = context.colors;
    final width = math.min(300.0, MediaQuery.sizeOf(context).width * 0.84);
    _panelWidth = width;
    final open = widget.controller.isOpen;

    // Keep the panel warm offstage after first open so subsequent opens skip
    // full widget/render tree inflation (0 ms build spike, 0 paint when closed).
    return Offstage(
      offstage: !_visible,
      child: TickerMode(
        enabled: _visible,
        child: GestureDetector(
          // Slide the panel (or the dim) left to close it.
          onHorizontalDragStart: open ? _onSlideStart : null,
          onHorizontalDragUpdate: open ? _onSlideUpdate : null,
          onHorizontalDragEnd: open ? _onSlideEnd : null,
          onHorizontalDragCancel: open ? () => _onSlideEnd(DragEndDetails()) : null,
          child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: open ? widget.controller.close : null,
                child: CustomPaint(
                  painter: _DrawerScrimPainter(progress: _scrim, isDark: colors.isDark),
                ),
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              width: width,
              child: SlideTransition(
                position: _slide,
                child: RepaintBoundary(
                  child: SnapshotWidget(
                    controller: _panelSnapshot,
                    mode: SnapshotMode.permissive,
                    child: IgnorePointer(
                      ignoring: !open,
                      child: _Panel(controller: widget.controller, actions: widget.actions),
                    ),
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

class _DrawerScrimPainter extends CustomPainter {
  _DrawerScrimPainter({required this.progress, required this.isDark}) : super(repaint: progress);

  final Animation<double> progress;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final v = progress.value;
    if (v <= 0.001) return;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = isDark ? rgba(0, 0, 0, 0.58 * v) : rgba(15, 23, 42, 0.4 * v),
    );
  }

  @override
  bool shouldRepaint(_DrawerScrimPainter old) => old.isDark != isDark || !identical(old.progress, progress);
}

/// Paints the drawer's analytic uniform-radius drop shadow, rounded panel
/// fill, and 1 px right hairline without non-uniform BoxShadow offscreen FBOs.
class _DrawerPanelShellPainter extends CustomPainter {
  const _DrawerPanelShellPainter({
    required this.fill,
    required this.border,
    required this.isDark,
    this.pageColors,
    this.screen,
  });

  final Color fill;
  final Color border;
  final bool isDark;

  /// Light mode: the panel is Home's own page gradient ([PageGradient]),
  /// laid over the same screen-sized field, so the sidebar and the page it
  /// opens over are one background. Null: [fill].
  final MeetifyyColors? pageColors;
  final Size? screen;

  static final _shadowsDark = [
    cssShadow(0, 12, 32, rgba(0, 0, 0, 0.6)),
    cssShadow(0, 2, 6, rgba(0, 0, 0, 0.4)),
  ];
  static final _shadowsLight = [
    cssShadow(0, 12, 32, rgba(15, 23, 42, 0.08)),
    cssShadow(0, 2, 6, rgba(15, 23, 42, 0.04)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // Extend left by 22 px off-screen so all 4 corners share uniform radius 22,
    // allowing Impeller to use its single-pass analytic RRect blur shader.
    final uniformShadow = RRect.fromRectAndRadius(
      Rect.fromLTWH(-22, 0, size.width + 22, size.height),
      const Radius.circular(22),
    );
    for (final s in (isDark ? _shadowsDark : _shadowsLight)) {
      canvas.drawRRect(
        uniformShadow.shift(s.offset).inflate(s.spreadRadius),
        Paint()
          ..color = s.color
          ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null,
      );
    }
    final panelRRect = RRect.fromRectAndCorners(
      Offset.zero & size,
      topRight: const Radius.circular(22),
      bottomRight: const Radius.circular(22),
    );
    final page = pageColors;
    final field = screen;
    canvas.drawRRect(
      panelRRect,
      page != null && field != null
          ? (Paint()..shader = Gradients.page(page, field).createShader(Offset.zero & field))
          : (Paint()..color = fill),
    );
    canvas.drawLine(
      Offset(size.width - 0.5, 22),
      Offset(size.width - 0.5, size.height - 22),
      Paint()
        ..color = border
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_DrawerPanelShellPainter old) =>
      old.fill != fill || old.border != border || old.isDark != isDark || old.pageColors != pageColors || old.screen != screen;
}

class _Panel extends ConsumerWidget {
  const _Panel({required this.controller, required this.actions});

  final AppDrawerController controller;
  final AppDrawerActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final json = user?.json ?? const {};
    int count(String key, String list) {
      final value = json[key];
      if (value is num) return value.toInt();
      final items = json[list];
      return items is List ? items.length : 0;
    }

    final followers = count('followersCount', 'followersList');
    final following = count('followingCount', 'followingList');

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Menu',
      // 1 px right padding mirrors CSS's 1 px right border inset (299 px
      // content inside a 300 px panel).
      child: CustomPaint(
        painter: _DrawerPanelShellPainter(
          // White in light mode; the compact surface in dark.
          fill: colors.isDark ? colors.surfaceScreenCompact : const Color(0xFFFFFFFF),
          border: colors.borderLight,
          isDark: colors.isDark,
          pageColors: null,
          screen: MediaQuery.sizeOf(context),
        ),
        child: Padding(
          padding: const EdgeInsets.only(right: 1),
          child: ClipRRect(
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(21)),
            child: Padding(
              padding: EdgeInsets.only(top: padding.top),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 56,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 20, right: 8),
                      child: Row(
                        children: [
                          Pressable(
                            // Closes the menu only; it no longer refreshes the
                            // feed (owner, 2026-11-25).
                            onTap: controller.close,
                            semanticLabel: 'Meetifyy, close menu',
                            pressedScale: 1,
                            pressedOpacity: 0.7,
                            // The brand gradient Ys in both themes, as the header draws it.
                            child: const Wordmark(height: 16, semanticLabel: null),
                          ),
                          const Spacer(),
                          Pressable(
                            onTap: controller.close,
                            semanticLabel: 'Close menu',
                            pressedScale: 1,
                            pressedOpacity: 1,
                            builder: (context, pressed) => Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: pressed ? colors.borderLight : const Color(0x00000000),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: MeetifyyIcon(MeetifyyIcons.x, size: 18, strokeWidth: 2, color: colors.iconBase),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      children: [
                        _ProfileCard(
                          name: user?.displayName ?? '',
                          username: user?.username ?? '',
                          avatar: user?.avatar,
                          followers: followers,
                          following: following,
                          onOpen: actions.onProfile,
                        ),
                        const SizedBox(height: 16),
                        CommunitiesBox(
                          onCommunity: (c) => actions.onCommunity(c.id),
                          onAll: actions.onAllCommunities,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: EdgeInsets.fromLTRB(12, 8, 12, 12 + padding.bottom),
                    decoration: BoxDecoration(
                      color: colors.isDark ? colors.surfaceScreenCompact : const Color(0xFFFFFFFF),
                      border: Border(top: BorderSide(color: colors.borderLight)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (actions.onComponentLab case final openLab?)
                          _FooterRow(icon: MeetifyyIcons.grid, label: 'Component Lab', onTap: openLab),
                        Row(
                          children: [
                            Expanded(
                              child: _FooterRow(
                                icon: MeetifyyIcons.heroCog6ToothOutline,
                                label: 'Settings',
                                onTap: actions.onSettings,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const _ThemeToggle(),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A link in the drawer's footer (Settings; the Component Lab in development
/// builds): a 52 px row, its icon and label in the icon colour, a light wash
/// while held.
class _FooterRow extends StatelessWidget {
  const _FooterRow({required this.icon, required this.label, required this.onTap});

  final IconPathData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      pressedScale: 1,
      pressedOpacity: 1,
      duration: const Duration(milliseconds: 60),
      builder: (context, pressed) => Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: pressed ? colors.borderLight : const Color(0x00000000),
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: MeetifyyIcon(icon, size: 22, color: colors.iconBase),
            ),
            const SizedBox(width: 14),
            Flexible(child: Text(label, style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w500, color: colors.iconBase))),
          ],
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.name,
    required this.username,
    required this.avatar,
    required this.followers,
    required this.following,
    required this.onOpen,
  });

  final String name;
  final String username;
  final String? avatar;
  final int followers;
  final int following;
  final void Function(String? list) onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget stat(int value, String label, String list) => Expanded(
          child: Pressable(
            onTap: () => onOpen(list),
            semanticLabel: '$value $label',
            pressedScale: 1,
            pressedOpacity: 1,
            // No pressed look on a phone (only a desktop :hover).
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _grouped(value),
                    style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w600, height: 1.2, color: colors.textMain),
                  ),
                  const SizedBox(height: 1),
                  Text(label, style: MeetifyyFonts.interStyle(size: 12, height: 1.2, color: colors.textLight)),
                ],
              ),
            ),
          ),
        );

    final pressedTint = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.04)
        : const Color.fromRGBO(41, 37, 36, 0.04);
    final content = Padding(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              UserAvatar(avatar: avatar, size: 48, name: name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 15,
                        weight: FontWeight.w600,
                        height: 1.2,
                        letterSpacingEm: -0.02,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@$username',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(size: 13, height: 1.2, color: colors.textLight),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(children: [stat(followers, 'Followers', 'followers'), stat(following, 'Following', 'following')]),
        ],
      ),
    );

    // RepaintBoundary isolates this glass pill card from CommunitiesBox below;
    // hoisting `content` + `GlassPainter` outside Pressable.builder ensures
    // press feedback never rebuilds the avatar, stats, or glass painter.
    return RepaintBoundary(
      child: Pressable(
        onTap: () => onOpen(null),
        semanticLabel: 'View profile',
        pressedScale: 0.99,
        pressedOpacity: 1,
        // The post card's own surface and 24 px corners, no glass (owner,
        // 2026-11-25): no blurred bake, so it costs nothing on the slide.
        builder: (context, pressed) => FloatingGlassCard(
          clipChild: false,
          showShadow: false,
          child: DecoratedBox(
            decoration: pressed
                ? BoxDecoration(
                    color: pressedTint,
                    borderRadius: BorderRadius.circular(24),
                  )
                : const BoxDecoration(),
            child: content,
          ),
        ),
      ),
    );
  }

  /// `toLocaleString()` in English: thousands grouped with commas.
  static String _grouped(int value) {
    final digits = value.abs().toString();
    final out = StringBuffer(value < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }
}

/// The 40 px round theme switch: the moon in light mode, the sun in dark; the
/// leaving glyph turns 120° and shrinks to 0.55 as it fades (0.12 s), the
/// arriving one turns back over 0.6 s and fades in after 0.12 s. Presses to
/// 0.9.
class _ThemeToggle extends ConsumerWidget {
  const _ThemeToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final dark = colors.isDark;

    // RepaintBoundary isolates the 600 ms rotating moon/sun icon so it never
    // dirties the drawer or root RepaintBoundary during the 800 ms theme reveal.
    return RepaintBoundary(
      child: Pressable(
        // The reveal grows from the toggle's centre; pass a live 40 × 40 disc
        // overlay so the moon/sun spin plays smoothly at 120 Hz over the
        // single-pass dual-snapshot reveal shader.
        onTap: () {
          final box = context.findRenderObject();
          final origin = box is RenderBox ? box.localToGlobal(box.size.center(Offset.zero)) : Offset.zero;
          ref.read(themeRevealProvider).toggle(
                origin: origin,
                platformBrightness: MediaQuery.platformBrightnessOf(context),
                originOverlaySize: const Size(40, 40),
                originOverlay: (ctx, from, target) => _ThemeToggleDisc(
                  initialDark: from == Brightness.dark,
                  dark: target == Brightness.dark,
                  opaqueFill: true,
                ),
              );
        },
        semanticLabel: dark ? 'Switch to light mode' : 'Switch to dark mode',
        pressedScale: 0.9,
        pressedOpacity: 1,
        duration: const Duration(milliseconds: 180),
        curve: const Cubic(0.22, 0.9, 0.3, 1),
        child: _ThemeToggleDisc(dark: dark, opaqueFill: false),
      ),
    );
  }
}

/// The 40 × 40 animated moon/sun disc shared by [_ThemeToggle] and its live
/// reveal overlay. Driven by a single [AnimationController] with compositor
/// transitions (zero per-frame widget rebuilds).
class _ThemeToggleDisc extends StatefulWidget {
  const _ThemeToggleDisc({
    required this.dark,
    required this.opaqueFill,
    this.initialDark,
  });

  final bool dark;
  final bool opaqueFill;

  /// Starting brightness when mounted mid-transition (e.g. inside the
  /// dual-snapshot reveal overlay), so the 600 ms moon↔sun spin plays from the
  /// previous icon to [dark] instead of jumping straight to [dark].
  final bool? initialDark;

  @override
  State<_ThemeToggleDisc> createState() => _ThemeToggleDiscState();
}

class _ThemeToggleDiscState extends State<_ThemeToggleDisc> with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 600);
  static const _motionCurve = Cubic(0.22, 0.9, 0.3, 1);

  late final AnimationController _controller;
  late final CurvedAnimation _motion;
  late final CurvedAnimation _moonOpacityCurve;
  late final CurvedAnimation _sunOpacityCurve;

  late final Animation<double> _moonTurns;
  late final Animation<double> _moonScale;
  late final Animation<double> _moonOpacity;
  late final Animation<double> _sunTurns;
  late final Animation<double> _sunScale;
  late final Animation<double> _sunOpacity;

  @override
  void initState() {
    super.initState();
    final startDark = widget.initialDark ?? widget.dark;
    _controller = AnimationController(
      vsync: this,
      duration: _duration,
      value: startDark ? 1.0 : 0.0,
    );
    _motion = CurvedAnimation(
      parent: _controller,
      curve: _motionCurve,
      reverseCurve: _motionCurve.flipped,
    );
    _moonOpacityCurve = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.2, curve: Curves.easeIn),
      reverseCurve: const Interval(0.2, 0.5, curve: Curves.easeOut).flipped,
    );
    _sunOpacityCurve = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.2, 0.5, curve: Curves.easeOut),
      reverseCurve: const Interval(0.0, 0.2, curve: Curves.easeIn).flipped,
    );

    _moonTurns = Tween<double>(begin: 0.0, end: -1 / 3).animate(_motion);
    _moonScale = Tween<double>(begin: 1.0, end: 0.55).animate(_motion);
    _moonOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(_moonOpacityCurve);

    _sunTurns = Tween<double>(begin: 1 / 3, end: 0.0).animate(_motion);
    _sunScale = Tween<double>(begin: 0.55, end: 1.0).animate(_motion);
    _sunOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(_sunOpacityCurve);

    if (widget.dark != startDark) {
      if (widget.dark) {
        unawaited(_controller.forward());
      } else {
        unawaited(_controller.reverse());
      }
    }
  }

  @override
  void didUpdateWidget(_ThemeToggleDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dark != widget.dark) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = widget.dark ? 1.0 : 0.0;
      } else if (widget.dark) {
        unawaited(_controller.forward());
      } else {
        unawaited(_controller.reverse());
      }
    }
  }

  @override
  void dispose() {
    _sunOpacityCurve.dispose();
    _moonOpacityCurve.dispose();
    _motion.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: widget.opaqueFill ? colors.surfaceScreenCompact : null,
        shape: BoxShape.circle,
        border: Border.all(color: colors.border),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          RotationTransition(
            turns: _moonTurns,
            child: ScaleTransition(
              scale: _moonScale,
              child: AnimatedBuilder(
                animation: _moonOpacity,
                builder: (context, _) {
                  final alpha = _moonOpacity.value;
                  if (alpha <= 0.001) return const SizedBox.shrink();
                  return MeetifyyIcon(
                    MeetifyyIcons.moon,
                    size: 20,
                    color: colors.iconBase.withValues(alpha: colors.iconBase.a * alpha),
                  );
                },
              ),
            ),
          ),
          RotationTransition(
            turns: _sunTurns,
            child: ScaleTransition(
              scale: _sunScale,
              child: AnimatedBuilder(
                animation: _sunOpacity,
                builder: (context, _) {
                  final alpha = _sunOpacity.value;
                  if (alpha <= 0.001) return const SizedBox.shrink();
                  return MeetifyyIcon(
                    MeetifyyIcons.sun,
                    size: 20,
                    color: colors.iconBase.withValues(alpha: colors.iconBase.a * alpha),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
