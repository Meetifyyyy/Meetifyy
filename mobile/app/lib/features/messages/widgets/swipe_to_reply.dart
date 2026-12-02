import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Native-feel horizontal swipe-to-reply gesture (`MessageBubble.jsx`).
///
/// Both incoming (`!isMe`) and own (`isMe`) bubbles swipe right (`+dx`),
/// revealing the primary reply icon on the left at `48 px` threshold.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({
    super.key,
    required this.isMe,
    required this.enabled,
    required this.onReply,
    required this.child,
  });

  final bool isMe;
  final bool enabled;
  final VoidCallback onReply;
  final Widget child;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  static const double _triggerThreshold = 48.0;
  static const double _maxOffset = 64.0;

  final ValueNotifier<double> _offset = ValueNotifier<double>(0.0);
  AnimationController? _snapBack;
  double _snapStart = 0.0;
  double _rawDelta = 0.0;
  bool _triggered = false;

  @override
  void dispose() {
    _snapBack?.dispose();
    _offset.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _snapBack?.stop();
    _rawDelta = 0.0;
    _triggered = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    _rawDelta += details.delta.dx;
    final clampedRaw = math.max(0.0, _rawDelta);
    final visual = clampedRaw <= _maxOffset
        ? clampedRaw
        : _maxOffset + math.sqrt(clampedRaw - _maxOffset) * 2.2;
    if (!_triggered && clampedRaw >= _triggerThreshold) {
      _triggered = true;
      unawaited(HapticFeedback.lightImpact());
    }
    _offset.value = visual.clamp(0.0, _maxOffset + 12);
  }

  void _startSnapBack() {
    _snapStart = _offset.value;
    if (_snapStart <= 0.0) {
      _offset.value = 0.0;
      return;
    }
    final ctrl = _snapBack ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        _offset.value =
            _snapStart * (1.0 - Curves.easeOutQuart.transform(_snapBack!.value));
      });
    ctrl.forward(from: 0.0);
  }

  void _onDragEnd(DragEndDetails details) {
    _startSnapBack();
    if (_triggered && widget.enabled) {
      // A frame after the spring-back starts, so the composer's reply dock
      // and the bubble's return never land on the same frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReply();
      });
    }
  }

  void _onDragCancel() {
    _startSnapBack();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final colors = context.colors;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: _offset,
            builder: (context, offset, _) {
              final absOffset = offset.abs();
              if (absOffset <= 2) return const SizedBox.shrink();
              final progress = (absOffset / 40.0).clamp(0.0, 1.0);
              return Positioned(
                left: 10,
                child: Opacity(
                  opacity: progress,
                  child: Transform.scale(
                    scale: 0.7 + 0.3 * progress,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.reply,
                          size: 18,
                          color: colors.primaryInk,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          AnimatedBuilder(
            animation: _offset,
            // Its own layer: the swipe only moves the bubble, never repaints it.
            child: RepaintBoundary(child: widget.child),
            builder: (context, child) => Transform.translate(
              offset: Offset(_offset.value, 0),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}
