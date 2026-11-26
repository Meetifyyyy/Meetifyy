import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../shared/errors/error_screens.dart';
import 'router/routes.dart';

/// What a widget that failed to build becomes in a release build
/// (ErrorWidget.builder, set by bootstrap).
///
/// Flutter swaps out only the failing widget, so the size decides: a page or
/// most of one gets the route error screen (Try Again rebuilds; Back to Home
/// goes home), a small piece of a screen a quiet "Couldn't show this". It may
/// be anywhere in the tree, even above the theme or the app's own
/// Directionality, so it supplies both when they are missing.
Widget errorFallback(FlutterErrorDetails details) => const _ErrorFallback();

class _ErrorFallback extends StatelessWidget {
  const _ErrorFallback();

  /// At least this much room makes it the screen-level error.
  static const _screenWidth = 240.0;
  static const _screenHeight = 360.0;

  @override
  Widget build(BuildContext context) {
    Widget view = LayoutBuilder(
      builder: (context, constraints) {
        final screen = constraints.hasBoundedHeight &&
            constraints.maxHeight >= _screenHeight &&
            constraints.maxWidth >= _screenWidth;
        if (!screen) return const InlineErrorView();
        return RouteErrorView(
          // Every widget builds again: a failure that came from a passing
          // state (data that has since loaded) clears.
          onRetry: () => SchedulerBinding.instance.addPostFrameCallback(
            (_) => WidgetsBinding.instance.reassembleApplication(),
          ),
          onHome: () => GoRouter.maybeOf(context)?.go(Routes.home),
        );
      },
    );
    if (MeetifyyTheme.maybeOf(context) == null) view = MeetifyyTheme(data: MeetifyyThemeData.light, child: view);
    if (Directionality.maybeOf(context) == null) view = Directionality(textDirection: TextDirection.ltr, child: view);
    return view;
  }
}
