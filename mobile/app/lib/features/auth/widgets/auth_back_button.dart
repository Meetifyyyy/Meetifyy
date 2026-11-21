import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// `.topBack`: a 40 px circle with an 18 px chevron; translucent pill over the
/// hero image, plain translucent fill on solid auth surfaces.
///
/// Omits live [BackdropFilter] during route transitions to avoid Impeller
/// OpenGL ES transient blur FBO allocation stalls (R-03) on Frame #0.
class AuthBackButton extends StatelessWidget {
  const AuthBackButton({
    super.key,
    required this.onTap,
    required this.palette,
    this.frosted = false,
  });

  final VoidCallback onTap;
  final AuthPalette palette;
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Go back',
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) {
        final fill = pressed ? palette.backFillPressed : palette.backFill;
        final icon = MeetifyyIcon(MeetifyyIcons.chevronLeft, size: 18, color: palette.text);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
          ),
          child: SizedBox(width: 40, height: 40, child: Center(child: icon)),
        );
      },
    );
  }
}
