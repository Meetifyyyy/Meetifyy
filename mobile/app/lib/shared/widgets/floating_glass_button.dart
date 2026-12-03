import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The round glass button floating over a tab's bottom corner: Instant Match on
/// Home, New message on Messages. One size, shadow and place, so switching
/// between the two tabs only changes the icon.
class FloatingGlassButton extends StatelessWidget {
  const FloatingGlassButton({
    super.key,
    required this.child,
    this.tone = GlassTone.primary,
    this.opacity = 1,
  });

  static const double size = 56;
  static const double iconSize = 24;

  /// From the right edge of the screen.
  static const double right = 22;

  /// Above the bottom navigation.
  static const double bottom = 16;

  /// The icon.
  final Widget child;
  final GlassTone tone;
  final double opacity;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: Color.fromRGBO(37, 99, 235, 0.30), blurRadius: 16, offset: Offset(0, 6)),
          ],
        ),
        child: Opacity(
          opacity: opacity,
          child: SizedBox.square(
            dimension: size,
            child: GlassSurface(tone: tone, shape: GlassShape.circle, child: Center(child: child)),
          ),
        ),
      );
}
