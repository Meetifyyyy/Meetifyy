import 'dart:async';

import 'package:flutter/rendering.dart';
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
///
/// Allocates zero [AnimationController]s, zero [Ticker]s, and zero compositing
/// layers while untouched; a single controller is created lazily on the first
/// press only when [pressedScale] or [pressedOpacity] differs from `1.0`.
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

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
  bool _pressed = false;
  bool _reduced = false;
  AnimationController? _controller;

  bool get _interactive => widget.enabled && widget.onTap != null;
  bool get _animatesMotion => widget.pressedScale != 1.0 || widget.pressedOpacity != 1.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(Pressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ctrl = _controller;
    if (ctrl != null && oldWidget.duration != widget.duration) {
      ctrl.duration = widget.duration;
      ctrl.reverseDuration = widget.duration;
    }
    if (!_interactive && _pressed) {
      _pressed = false;
      ctrl?.value = 0.0;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _set(bool pressed) {
    if (_pressed == pressed || !mounted) return;
    _pressed = pressed;
    var needsRebuild = widget.builder != null;

    if (_animatesMotion) {
      var ctrl = _controller;
      if (ctrl == null) {
        ctrl = AnimationController(
          vsync: this,
          duration: widget.duration,
          reverseDuration: widget.duration,
        );
        _controller = ctrl;
        needsRebuild = true;
      }
      if (_reduced || widget.duration == Duration.zero) {
        ctrl.value = pressed ? 1.0 : 0.0;
      } else if (pressed) {
        unawaited(ctrl.forward());
      } else {
        unawaited(ctrl.reverse());
      }
    }

    if (needsRebuild) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.builder?.call(context, _pressed) ?? widget.child!;
    final child = _controller == null
        ? content
        : _PressableMotion(
            controller: _controller!,
            curve: widget.curve,
            pressedScale: widget.pressedScale,
            pressedOpacity: widget.pressedOpacity,
            child: content,
          );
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
          child: child,
        ),
      ),
    );
  }
}

class _PressableMotion extends SingleChildRenderObjectWidget {
  const _PressableMotion({
    required this.controller,
    required this.curve,
    required this.pressedScale,
    required this.pressedOpacity,
    required super.child,
  });

  final AnimationController controller;
  final Curve curve;
  final double pressedScale;
  final double pressedOpacity;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPressableMotion(
        controller: controller,
        curve: curve,
        pressedScale: pressedScale,
        pressedOpacity: pressedOpacity,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderPressableMotion renderObject) => renderObject
    ..controller = controller
    ..curve = curve
    ..pressedScale = pressedScale
    ..pressedOpacity = pressedOpacity;
}

class _RenderPressableMotion extends RenderProxyBox {
  _RenderPressableMotion({
    required this._controller,
    required this._curve,
    required this._pressedScale,
    required this._pressedOpacity,
  });

  AnimationController _controller;
  set controller(AnimationController value) {
    if (identical(_controller, value)) return;
    if (attached) _controller.removeListener(_onTick);
    _controller = value;
    if (attached) _controller.addListener(_onTick);
    markNeedsPaint();
  }

  Curve _curve;
  set curve(Curve value) {
    if (_curve == value) return;
    _curve = value;
    markNeedsPaint();
  }

  double _pressedScale;
  set pressedScale(double value) {
    if (_pressedScale == value) return;
    _pressedScale = value;
    markNeedsPaint();
  }

  double _pressedOpacity;
  set pressedOpacity(double value) {
    if (_pressedOpacity == value) return;
    _pressedOpacity = value;
    markNeedsPaint();
  }

  final Matrix4 _matrix = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  final LayerHandle<OpacityLayer> _opacityLayer = LayerHandle<OpacityLayer>();
  bool _wasCompositing = false;

  void _onTick() {
    final nowCompositing = _needsLayers;
    if (nowCompositing != _wasCompositing) {
      _wasCompositing = nowCompositing;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  bool get _needsLayers {
    final v = _controller.value;
    return v > 1e-4 && (_pressedScale != 1.0 || _pressedOpacity != 1.0);
  }

  @override
  bool get alwaysNeedsCompositing => _needsLayers;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _wasCompositing = _needsLayers;
    _controller.addListener(_onTick);
  }

  @override
  void detach() {
    _controller.removeListener(_onTick);
    super.detach();
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    _opacityLayer.layer = null;
    super.dispose();
  }

  double _currentScale() {
    final v = _controller.value;
    if (v <= 1e-4 || _pressedScale == 1.0) return 1.0;
    final t = _curve.transform(v.clamp(0.0, 1.0));
    return 1.0 + (_pressedScale - 1.0) * t;
  }

  void _fillScaleMatrix(double scale) {
    _matrix.setIdentity();
    if ((scale - 1.0).abs() < 1e-4) return;
    final dx = (size.width - size.width * scale) * 0.5;
    final dy = (size.height - size.height * scale) * 0.5;
    _matrix
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final scale = _currentScale();
    if ((scale - 1.0).abs() >= 1e-4) {
      _fillScaleMatrix(scale);
      transform.multiply(_matrix);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final v = _controller.value;
    if (v <= 1e-4) {
      _transformLayer.layer = null;
      _opacityLayer.layer = null;
      context.paintChild(child, offset);
      return;
    }
    final t = _curve.transform(v.clamp(0.0, 1.0));
    final scale = 1.0 + (_pressedScale - 1.0) * t;
    final opacity = 1.0 + (_pressedOpacity - 1.0) * t;
    final alpha = Color.getAlphaFromOpacity(opacity.clamp(0.0, 1.0));
    if (alpha == 0) {
      _transformLayer.layer = null;
      _opacityLayer.layer = null;
      return;
    }

    final needsScale = (scale - 1.0).abs() >= 1e-4;
    final needsOpacity = alpha < 255;

    if (!needsScale && !needsOpacity) {
      _transformLayer.layer = null;
      _opacityLayer.layer = null;
      context.paintChild(child, offset);
      return;
    }

    void paintScaled(PaintingContext ctx, Offset off) {
      if (!needsScale) {
        _transformLayer.layer = null;
        ctx.paintChild(child, off);
        return;
      }
      _fillScaleMatrix(scale);
      _transformLayer.layer = ctx.pushTransform(
        needsCompositing,
        off,
        _matrix,
        (c, o) => c.paintChild(child, o),
        oldLayer: _transformLayer.layer,
      );
    }

    if (!needsOpacity) {
      _opacityLayer.layer = null;
      paintScaled(context, offset);
      return;
    }
    _opacityLayer.layer = context.pushOpacity(
      offset,
      alpha,
      paintScaled,
      oldLayer: _opacityLayer.layer,
    );
  }
}
