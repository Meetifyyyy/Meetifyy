import 'package:flutter/widgets.dart';

import '../../theme/theme_x.dart';
import '../../tokens/layout.dart';
import '../../tokens/shape.dart';
import '../../tokens/typography.dart';

/// Stands in for a screen that is not built yet (used only in the Component
/// Lab since every route was built, P12): names the screen, what is missing and the phase that
/// delivers it, so navigation, back and transitions can be exercised around it.
///
/// Every route using one is listed in mobile/docs/PROGRESS.md; none may ship
/// in a release build (enforced by a test at P12).
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({
    super.key,
    required this.title,
    required this.location,
    required this.missing,
    required this.phase,
  });

  /// The screen's name as the app shows it ("Home feed").
  final String title;

  /// The route this placeholder answers ("/home").
  final String location;

  /// What the real screen adds ("Composer, communities strip, ranked feed").
  final String missing;

  /// The phase that replaces it ("P4").
  final String phase;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final padding = MediaQuery.paddingOf(context);
    return ColoredBox(
      color: colors.surfaceScreen(MediaQuery.sizeOf(context).width),
      child: Padding(
        padding: EdgeInsets.fromLTRB(Space.x5, padding.top + Space.x6, Space.x5, padding.bottom + Space.x6),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: LayoutTokens.maxContentWidth),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: colors.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(Space.x5),
                child: Semantics(
                  container: true,
                  label: '$title, not built yet',
                  child: ExcludeSemantics(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: text.pageTitle),
                        const SizedBox(height: Space.x1_5),
                        Text(location, style: text.caption),
                        const SizedBox(height: Space.x4),
                        Text(missing, style: text.body),
                        const SizedBox(height: Space.x4),
                        Text(
                          'Placeholder · built in $phase',
                          style: text.label.inter(weight: TypeScale.semibold, color: colors.primaryInk),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
