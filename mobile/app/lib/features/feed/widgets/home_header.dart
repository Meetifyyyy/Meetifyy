import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/chrome/chrome_controller.dart';
import '../../../shared/widgets/page_gradient.dart';
import '../../notifications/notifications.dart';

/// Home's header on a phone (layout/Header.jsx with `homeHeader`): 51 px below
/// the status bar (9 px top inset, 38 px button row, 4 px bottom inset so the
/// header buttons sit 8 px above `PostComposer`), 12 px side padding, the menu
/// circle on the left, the wordmark (15 px tall) centred, search and the bell
/// on the right 7.2 px apart; each a 38 px glass circle with a 22 px icon that
/// presses to 0.94.
///
/// The page gradient behind it is fixed to the screen
/// (`background-attachment: fixed`), not to the header, and the strip under
/// the status bar is one colour: the gradient at the header's top centre.
/// Strip and header slide away as one block, their full height, on the
/// shared chrome transition, the gradient staying put as they move.
class HomeHeader extends StatelessWidget {
  const HomeHeader({
    super.key,
    required this.onMenu,
    this.onMenuPressDown,
    required this.onSearch,
    required this.onNotifications,
    required this.onBrand,
    this.onBrandLongPress,
  });

  final VoidCallback onMenu;
  final VoidCallback? onMenuPressDown;
  final VoidCallback onSearch;
  final VoidCallback onNotifications;

  /// The wordmark: back to the top of the feed.
  final VoidCallback onBrand;

  /// A long press on the wordmark (development builds: the Component Lab).
  final VoidCallback? onBrandLongPress;

  static const double topInset = 9;
  static const double buttonSize = 38;
  static const double bottomInset = 4;
  static const double height = topInset + buttonSize + bottomInset;

  /// The rounded edge under the header (HeaderScrollEdge.module.css
  /// `--edge-radius`, `--radius-lg`).
  static const double edgeRadius = 16;

  /// Where the feed's cards start from the screen edge (Home's list padding).
  static const double edgeInset = 8;

  /// Cached corner-wedge paths keyed by `(width, top)` so scroll/chrome frames
  /// never recompute `Path.combine(PathOperation.difference)` CSG operations.
  static final _scrollEdgeCache = <(double, double), Path>{};

  /// The two corner wedges just below a header block [width] wide and [top]
  /// tall: inside each 16 px square, the area a 16 px corner radius would cut
  /// away from a card whose side is [edgeInset] from the screen edge.
  static Path scrollEdge(double width, double top) {
    final key = (width, top);
    final cached = _scrollEdgeCache[key];
    if (cached != null) return cached;
    const r = edgeRadius;
    Path wedge(double left, {required bool leftCorner}) {
      final square = Path()..addRect(Rect.fromLTWH(left, top, r, r));
      final cx = leftCorner ? left + r : left;
      final circle = Path()..addOval(Rect.fromCircle(center: Offset(cx, top + r), radius: r));
      return Path.combine(PathOperation.difference, square, circle);
    }

    final path = Path()
      ..addPath(wedge(edgeInset, leftCorner: true), Offset.zero)
      ..addPath(wedge(width - edgeInset - r, leftCorner: false), Offset.zero);
    if (_scrollEdgeCache.length >= 8) {
      _scrollEdgeCache.remove(_scrollEdgeCache.keys.first);
    }
    _scrollEdgeCache[key] = path;
    return path;
  }

  /// The gradient's colour at the header's top centre (installSystemBars
  /// samples the header's top edge).
  static Color stripColor(MeetifyyColors colors, Size screen, double inset) =>
      PageGradient.stripColor(colors, screen, inset);

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final padding = MediaQuery.paddingOf(context);
    final colors = context.colors;
    final inset = padding.top;
    final block = inset + height;
    final chrome = ChromeScope.read(context);

    final row = RepaintBoundary(
      child: SizedBox(
        height: block,
        child: Padding(
          padding: EdgeInsets.only(
            top: inset + topInset,
            bottom: bottomInset,
            left: 12 + padding.left,
            right: 12 + padding.right,
          ),
          child: SizedBox(
            height: buttonSize,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Center(
                  child: TouchTarget(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onBrand,
                      onLongPress: onBrandLongPress,
                      child: const Wordmark(height: 15),
                    ),
                  ),
                ),
                Row(
                  children: [
                    _HeaderCircle(
                      label: 'Open sidebar',
                      icon: MeetifyyIcons.menuSquare,
                      stroke: 1.5,
                      onTap: onMenu,
                      onPressDown: onMenuPressDown,
                    ),
                    const Spacer(),
                    _HeaderCircle(
                      label: 'Search',
                      icon: MeetifyyIcons.heroMagnifyingGlassOutline,
                      stroke: 1.75,
                      onTap: onSearch,
                    ),
                    const SizedBox(width: 7.2),
                    NotificationBell(onTap: onNotifications),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    Widget paint(double shift, Widget child) => CustomPaint(
          painter: _HeaderBackdrop(
            colors: colors,
            screen: screen,
            devicePixelRatio: devicePixelRatio,
            inset: inset,
            shift: shift,
          ),
          child: child,
        );

    if (chrome == null) return RepaintBoundary(child: paint(0, row));
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: chrome.progress,
        child: row,
        builder: (context, cachedRow) {
          final dy = -block * chrome.progress.value;
          return IgnorePointer(
            ignoring: chrome.hidden,
            child: Transform.translate(offset: Offset(0, dy), child: paint(dy, cachedRow!)),
          );
        },
      ),
    );
  }
}

/// The strip and the header's slice of the screen-fixed page gradient.
class _HeaderBackdrop extends CustomPainter {
  const _HeaderBackdrop({
    required this.colors,
    required this.screen,
    required this.devicePixelRatio,
    required this.inset,
    required this.shift,
  });

  final MeetifyyColors colors;
  final Size screen;
  final double devicePixelRatio;
  final double inset;

  /// How far the block has moved up (≤ 0); the gradient does not move.
  final double shift;

  @override
  void paint(Canvas canvas, Size size) {
    final page = PageGradient.paintOf(colors, screen, devicePixelRatio, origin: Offset(0, -shift));
    canvas.drawRect(Rect.fromLTWH(0, inset, size.width, size.height - inset), page);
    // HeaderScrollEdge: the page background painted back over the two corner
    // squares just below the header, so a card scrolling up under it meets a
    // rounded edge instead of a square cut. Painted with the header (it slides
    // away with it), outside the header's own box; no clip on the list.
    canvas.drawPath(HomeHeader.scrollEdge(size.width, size.height), page);
    if (inset > 0) {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, inset), Paint()..color = HomeHeader.stripColor(colors, screen, inset));
    }
  }

  @override
  bool shouldRepaint(_HeaderBackdrop old) =>
      old.colors != colors ||
      old.screen != screen ||
      old.devicePixelRatio != devicePixelRatio ||
      old.inset != inset ||
      (!colors.isDark && old.shift != shift);
}

class _HeaderCircle extends StatelessWidget {
  const _HeaderCircle({
    required this.label,
    required this.icon,
    required this.stroke,
    required this.onTap,
    this.onPressDown,
  });

  final String label;
  final IconPathData icon;
  final double stroke;
  final VoidCallback onTap;
  final VoidCallback? onPressDown;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      onPressDown: onPressDown,
      semanticLabel: label,
      pressedScale: 0.94,
      pressedOpacity: 1,
      child: SizedBox.square(
        dimension: 38,
        child: GlassSurface(
          shape: GlassShape.circle,
          child: Center(child: MeetifyyIcon(icon, size: 22, strokeWidth: stroke, color: context.colors.iconBase)),
        ),
      ),
    );
  }
}
