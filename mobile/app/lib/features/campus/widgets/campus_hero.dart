import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Full-bleed "Find your campus" illustration sitting under the transparent
/// status bar on [CollegePicker] (`CampusHero.jsx` + `CampusAffiliation.module.css`).
class CampusHero extends StatelessWidget {
  const CampusHero({super.key});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final statusTop = MediaQuery.paddingOf(context).top;
    // Mirrors CSS:
    // max(min(67vw, clamp(210px, 36dvh, 440px) + statusBarInset), width * 0.495)
    final middle = (size.height * 0.36).clamp(210.0, 440.0) + statusTop;
    final capped = math.min(size.width * 0.67, middle);
    final height = math.max(capped, size.width * 0.495);

    return SizedBox(
      width: double.infinity,
      height: height,
      child: Semantics(
        header: true,
        label: 'Find your campus',
        child: Image.asset(
          'assets/images/campus/campus_hero.webp',
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}
