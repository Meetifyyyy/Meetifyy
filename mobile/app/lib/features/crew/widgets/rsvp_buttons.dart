import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Two-button glass RSVP bar with overflowing 3D thumbs (`RsvpButtons.jsx`).
class RsvpButtons extends StatelessWidget {
  const RsvpButtons({
    super.key,
    required this.isIn,
    required this.isOut,
    required this.busy,
    required this.isFullOrBlocked,
    required this.onIn,
    required this.onOut,
  });

  final bool isIn;
  final bool isOut;
  final bool busy;
  final bool isFullOrBlocked;
  final VoidCallback onIn;
  final VoidCallback onOut;

  @override
  Widget build(BuildContext context) {
    final inDisabled = busy || (!isIn && isFullOrBlocked);
    final inLabel = (!isIn && isFullOrBlocked) ? 'Activity Full' : "I'm in";

    return Row(
      children: [
        Expanded(
          child: _RsvpPill(
            label: inLabel,
            selected: isIn,
            disabled: inDisabled,
            busy: busy,
            invertThumb: false,
            selectedBg: const Color.fromRGBO(13, 148, 136, 0.30),
            selectedBorder: const Color.fromRGBO(20, 184, 166, 0.50),
            onTap: inDisabled ? null : onIn,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _RsvpPill(
            label: "I'm out",
            selected: isOut,
            disabled: busy,
            busy: busy,
            invertThumb: true,
            selectedBg: const Color.fromRGBO(225, 29, 72, 0.28),
            selectedBorder: const Color.fromRGBO(244, 63, 94, 0.50),
            onTap: busy ? null : onOut,
          ),
        ),
      ],
    );
  }
}

class _RsvpPill extends StatelessWidget {
  const _RsvpPill({
    required this.label,
    required this.selected,
    required this.disabled,
    required this.busy,
    required this.invertThumb,
    required this.selectedBg,
    required this.selectedBorder,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool disabled;
  final bool busy;
  final bool invertThumb;
  final Color selectedBg;
  final Color selectedBorder;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final opacity = disabled ? (busy ? 0.82 : 0.55) : 1.0;
    final bg = selected ? selectedBg : const Color.fromRGBO(18, 18, 22, 0.78);
    final border = selected
        ? selectedBorder
        : const Color.fromRGBO(255, 255, 255, 0.14);

    return Opacity(
      opacity: opacity,
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.96,
        semanticLabel: label,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: const Cubic(0.22, 1, 0.36, 1),
              height: 64,
              width: double.infinity,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(100),
                border: Border.all(color: border, width: selected ? 1.4 : 1),
              ),
              padding: const EdgeInsets.only(top: 22, bottom: 8, left: 10, right: 10),
              alignment: Alignment.center,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  weight: FontWeight.w700,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
            Positioned(
              top: -20,
              child: AnimatedScale(
                scale: selected ? 1.24 : 1.0,
                duration: const Duration(milliseconds: 220),
                curve: const Cubic(0.22, 1, 0.36, 1),
                child: AnimatedSlide(
                  offset: Offset(
                    0,
                    selected ? (invertThumb ? 0.06 : -0.06) : 0,
                  ),
                  duration: const Duration(milliseconds: 220),
                  child: Transform.rotate(
                    angle: invertThumb ? math.pi : 0,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Image.asset(
                        'assets/images/crew/thumbs_up_3d.png',
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Center(
                          child: Text(
                            invertThumb ? '👎' : '👍',
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
