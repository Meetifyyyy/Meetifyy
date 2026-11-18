import 'package:flutter/widgets.dart';

/// Scrolling as the Capacitor app's WebView does it on Android 12 and later:
/// pulling past an edge stretches the content (Chrome's stretch overscroll),
/// never the old glow; no scrollbars on a phone. Physics stay Android's
/// clamping fling.
class MeetifyyScrollBehavior extends ScrollBehavior {
  const MeetifyyScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    return StretchingOverscrollIndicator(
      axisDirection: details.direction,
      clipBehavior: details.decorationClipBehavior ?? Clip.hardEdge,
      child: child,
    );
  }

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}
