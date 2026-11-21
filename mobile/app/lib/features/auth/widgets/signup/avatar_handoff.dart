import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../shared/widgets/user_avatar.dart';

/// Floats the 132 px avatar circle from Step 6 into SignupFinishing's 96 px orb
/// target over 360 ms (`signup/avatarHandoff.js`).
class AvatarHandoffController {
  OverlayEntry? _entry;
  final ValueNotifier<bool> targetHidden = ValueNotifier<bool>(false);
  AnimationController? _anim;

  static const Duration _duration = Duration(milliseconds: 360);
  static const Curve _curve = Cubic(0.22, 1, 0.36, 1);

  void start({
    required BuildContext context,
    required GlobalKey sourceKey,
    required GlobalKey targetKey,
    required String? avatarUrl,
    required TickerProvider vsync,
  }) {
    cancel();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;

    final sourceBox = sourceKey.currentContext?.findRenderObject() as RenderBox?;
    if (sourceBox == null || !sourceBox.hasSize) return;
    final fromRect = sourceBox.localToGlobal(Offset.zero) & sourceBox.size;

    final borderColor = context.colors.bgWhite;
    final bgColor = context.colors.bgAlt;
    targetHidden.value = true;

    late final OverlayState overlay;
    try {
      overlay = Overlay.of(context, rootOverlay: true);
    } catch (_) {
      targetHidden.value = false;
      return;
    }

    final controller = AnimationController(vsync: vsync, duration: _duration);
    _anim = controller;

    Rect? targetRect;
    var resolved = false;
    var waitFrames = 0;

    final entry = OverlayEntry(
      builder: (_) {
        final curved = _curve.transform(controller.value);
        final rect = targetRect == null ? fromRect : Rect.lerp(fromRect, targetRect, curved)!;
        final borderW = targetRect == null ? 3.5 : (lerpDouble(3.5, 0, curved) ?? 0);
        return IgnorePointer(
          child: Stack(
            children: [
              Positioned.fromRect(
                rect: rect,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: bgColor,
                    border: borderW > 0.1 ? Border.all(color: borderColor, width: borderW) : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: UserAvatar(
                    avatar: avatarUrl != null && avatarUrl.isNotEmpty ? avatarUrl : null,
                    size: rect.width,
                    thumbnail: false,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    _entry = entry;
    overlay.insert(entry);
    controller.addListener(entry.markNeedsBuild);

    void locateTarget([Duration? _]) {
      if (_entry != entry || resolved) return;
      final tBox = targetKey.currentContext?.findRenderObject() as RenderBox?;
      if (tBox != null && tBox.hasSize) {
        targetRect = tBox.localToGlobal(Offset.zero) & tBox.size;
        resolved = true;
        unawaited(
          controller.forward().whenComplete(() {
            targetHidden.value = false;
            if (_entry == entry) {
              entry.remove();
              entry.dispose();
              _entry = null;
            }
            controller.dispose();
            if (_anim == controller) _anim = null;
          }),
        );
        return;
      }
      waitFrames++;
      if (waitFrames > 18) {
        cancel();
        return;
      }
      SchedulerBinding.instance.addPostFrameCallback(locateTarget);
    }

    SchedulerBinding.instance.addPostFrameCallback(locateTarget);
  }

  void cancel() {
    targetHidden.value = false;
    _anim?.dispose();
    _anim = null;
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void dispose() {
    cancel();
    targetHidden.dispose();
  }
}
