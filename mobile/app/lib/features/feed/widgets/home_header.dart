import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/chrome/chrome_controller.dart';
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
    required this.onSearch,
    required this.onNotifications,
    required this.onBrand,
    this.onBrandLongPress,
  });

  final VoidCallback onMenu;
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

  /// The gradient's colour at the header's top centre (installSystemBars
  /// samples the header's top edge).
  static Color stripColor(MeetifyyColors colors, Size screen, double inset) {
    if (colors.isDark) return colors.pageGradientMid;
    final centre = Offset(screen.width / 2, screen.height / 2);
    final farthest = Offset(screen.width / 2, screen.height / 2).distance;
    final t = (Offset(screen.width / 2, inset) - centre).distance / farthest;
    final stops = [colors.pageGradientCenter, colors.pageGradientMid, colors.pageGradientEdge];
    if (t <= 0.45) return Color.lerp(stops[0], stops[1], t / 0.45)!;
    return Color.lerp(stops[1], stops[2], ((t - 0.45) / 0.55).clamp(0.0, 1.0))!;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final colors = context.colors;
    final inset = media.padding.top;
    final block = inset + height;
    final chrome = ChromeScope.read(context);

    final row = Padding(
      padding: EdgeInsets.only(
        top: inset + topInset,
        bottom: bottomInset,
        left: 12 + media.padding.left,
        right: 12 + media.padding.right,
      ),
      child: SizedBox(
        height: buttonSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onBrand,
                onLongPress: onBrandLongPress,
                child: const Wordmark(height: 15),
              ),
            ),
            Row(
              children: [
                _HeaderCircle(label: 'Open sidebar', icon: MeetifyyIcons.menuSquare, stroke: 1.5, onTap: onMenu),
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
    );

    Widget paint(double shift) => CustomPaint(
          painter: _HeaderBackdrop(colors: colors, screen: media.size, inset: inset, shift: shift),
          child: SizedBox(height: block, child: row),
        );

    if (chrome == null) return paint(0);
    return AnimatedBuilder(
      animation: chrome.progress,
      builder: (context, _) {
        final dy = -block * chrome.progress.value;
        return IgnorePointer(
          ignoring: chrome.hidden,
          child: Transform.translate(offset: Offset(0, dy), child: paint(dy)),
        );
      },
    );
  }
}

/// The strip and the header's slice of the screen-fixed page gradient.
class _HeaderBackdrop extends CustomPainter {
  const _HeaderBackdrop({required this.colors, required this.screen, required this.inset, required this.shift});

  final MeetifyyColors colors;
  final Size screen;
  final double inset;

  /// How far the block has moved up (≤ 0); the gradient does not move.
  final double shift;

  @override
  void paint(Canvas canvas, Size size) {
    final gradient = Gradients.page(colors, screen);
    final screenRect = Rect.fromLTWH(0, -shift, screen.width, screen.height);
    canvas.drawRect(
      Rect.fromLTWH(0, inset, size.width, size.height - inset),
      Paint()..shader = gradient.createShader(screenRect),
    );
    if (inset > 0) {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, inset), Paint()..color = HomeHeader.stripColor(colors, screen, inset));
    }
  }

  @override
  bool shouldRepaint(_HeaderBackdrop old) =>
      old.colors != colors || old.screen != screen || old.inset != inset || old.shift != shift;
}

class _HeaderCircle extends StatelessWidget {
  const _HeaderCircle({required this.label, required this.icon, required this.stroke, required this.onTap});

  final String label;
  final IconPathData icon;
  final double stroke;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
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
