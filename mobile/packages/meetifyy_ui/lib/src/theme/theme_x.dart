import 'package:flutter/widgets.dart';

import '../tokens/colors.dart';
import '../tokens/layout.dart';
import '../tokens/typography.dart';
import 'meetifyy_theme.dart';

/// Short reads of the theme: `context.colors.textMain`, `context.text.body`.
extension MeetifyyThemeContext on BuildContext {
  MeetifyyThemeData get meetifyy => MeetifyyTheme.of(this);
  MeetifyyColors get colors => MeetifyyTheme.of(this).colors;
  MeetifyyTextStyles get text => MeetifyyTheme.of(this).text;

  /// The window class for the current width (compact/medium/expanded).
  WindowSize get windowSize => WindowSize.of(MediaQuery.sizeOf(this).width);
}
