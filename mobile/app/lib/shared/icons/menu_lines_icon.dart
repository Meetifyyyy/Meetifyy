import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The app's options-menu glyph: two rounded lines, the second shorter (the
/// post card's menu, owner's choice 2026-11-27). Used for every "more" menu
/// in place of the three-dot icons.
const IconPathData menuLinesIcon = IconPathData(
  name: 'twoLineMenu',
  viewBox: Rect.fromLTWH(0, 0, 20, 20),
  defaultStrokeWidth: 2,
  elements: [
    IconElement(
      d: 'M3 7H17M3 13H11',
      stroke: IconPaint.current,
      strokeWidth: 2,
      inheritsStrokeWidth: true,
      cap: StrokeCap.round,
    ),
  ],
);
