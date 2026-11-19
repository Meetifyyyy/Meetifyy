import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// `.topBack`: a 40 px frosted circle with an 18 px chevron.
class AuthBackButton extends StatelessWidget {
  const AuthBackButton({super.key, required this.onTap, required this.palette});

  final VoidCallback onTap;
  final AuthPalette palette;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Go back',
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) => ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: cssFilterSigma(6), sigmaY: cssFilterSigma(6)),
          child: Container(
            width: 40,
            height: 40,
            color: pressed ? palette.backFillPressed : palette.backFill,
            alignment: Alignment.center,
            child: MeetifyyIcon(MeetifyyIcons.chevronLeft, size: 18, color: palette.text),
          ),
        ),
      ),
    );
  }
}
