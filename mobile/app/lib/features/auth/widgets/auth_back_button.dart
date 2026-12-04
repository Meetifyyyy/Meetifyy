import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// `.topBack`: a 40 px circular glass pill button with a crisp chevron.
///
/// Uses [GlassSurface] (cached custom-painted sheen + inset depth + hairline
/// rim) without live [BackdropFilter] to avoid Impeller OpenGL ES transient
/// blur FBO allocation stalls (R-03) on Frame #0.
class AuthBackButton extends StatelessWidget {
  const AuthBackButton({
    super.key,
    required this.onTap,
    required this.palette,
  });

  final VoidCallback onTap;
  final AuthPalette palette;

  @override
  Widget build(BuildContext context) {
    final icon = MeetifyyIcon(
      MeetifyyIcons.chevronLeft,
      size: 19,
      strokeWidth: 2.0,
      color: palette.text,
    );

    return Pressable(
      onTap: onTap,
      semanticLabel: 'Go back',
      pressedScale: 0.94,
      pressedOpacity: 1,
      child: SizedBox.square(
        dimension: 40,
        child: GlassSurface(
          tone: GlassTone.neutral,
          shape: GlassShape.circle,
          child: Center(child: icon),
        ),
      ),
    );
  }
}
