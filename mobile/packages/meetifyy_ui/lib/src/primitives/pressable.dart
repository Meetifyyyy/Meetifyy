import 'package:flutter/widgets.dart';

import '../tokens/motion.dart';
import 'touch_target.dart';

export 'touch_target.dart';

/// A tappable surface with the web's `:active` feedback: it scales and dims
/// while held (no ripple, D-018). [builder] gets the pressed state for visuals
/// that change too (a pressed background).
///
/// Announced as a button with [semanticLabel] (or its child's text). It
/// answers touches across at least 48×48 dp ([TouchTarget]) whatever size it
/// is drawn.
/// [onPressDown] fires as the finger lands (the web's `pointerdown`), for
/// warming up what a tap will open.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onTap,
    this.child,
    this.builder,
    this.pressedScale = 0.98,
    this.pressedOpacity = 0.92,
    this.duration = const Duration(milliseconds: 120),
    this.curve = Motion.ease,
    this.semanticLabel,
    this.enabled = true,
    this.onPressDown,
  }) : assert(child != null || builder != null, 'Pressable needs a child or a builder');

  final VoidCallback? onTap;
  final Widget? child;
  final Widget Function(BuildContext context, bool pressed)? builder;
  final double pressedScale;
  final double pressedOpacity;
  final Duration duration;
  final Curve curve;
  final String? semanticLabel;
  final bool enabled;
  final VoidCallback? onPressDown;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;

  bool get _interactive => widget.enabled && widget.onTap != null;

  void _set(bool pressed) {
    if (_pressed != pressed && mounted) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : widget.duration;
    final content = widget.builder?.call(context, _pressed) ?? widget.child!;
    return TouchTarget(
      child: Semantics(
        button: true,
        enabled: _interactive,
        label: widget.semanticLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _interactive
              ? (_) {
                  _set(true);
                  widget.onPressDown?.call();
                }
              : null,
          onTapUp: _interactive ? (_) => _set(false) : null,
          onTapCancel: _interactive ? () => _set(false) : null,
          onTap: _interactive ? widget.onTap : null,
          child: AnimatedScale(
            scale: _pressed ? widget.pressedScale : 1,
            duration: duration,
            curve: widget.curve,
            child: AnimatedOpacity(
              opacity: _pressed ? widget.pressedOpacity : 1,
              duration: duration,
              curve: widget.curve,
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
