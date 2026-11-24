import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/confession_rules.dart';

/// Vertical rolling odometer transition for reaction counters (`RollingCount.jsx`).
class RollingCount extends StatelessWidget {
  const RollingCount({
    super.key,
    required this.value,
    this.style,
  });

  final int value;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final resolvedStyle = style ??
        MeetifyyFonts.interStyle(
          size: 13.5,
          weight: FontWeight.w700,
          color: context.colors.textMain,
        );
    final label = formatCompactCount(value);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: const Cubic(0.22, 1, 0.36, 1),
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => ClipRect(
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.45),
            end: Offset.zero,
          ).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        ),
      ),
      child: Text(
        label,
        key: ValueKey<String>(label),
        style: resolvedStyle,
      ),
    );
  }
}
