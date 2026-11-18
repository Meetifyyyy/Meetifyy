import 'package:flutter/widgets.dart';

import '../../icons/icon_path_data.dart';
import '../../icons/meetifyy_icon.dart';
import '../../primitives/pressable.dart';
import '../../theme/theme_x.dart';
import '../../tokens/colors.dart';
import '../../tokens/css.dart';
import '../../tokens/typography.dart';

/// The three looks of `.action-btn` (global.css).
enum ActionButtonTone {
  /// `--primary`: the primary colour, white label, a soft coloured shadow.
  primary,

  /// `--secondary`: a faint wash of the text colour; darker while held.
  secondary,

  /// `--danger`: `#DC2626` (keeps the white label above 4.5:1).
  danger,
}

/// A confirm / cancel / destructive button in a dialog or sheet
/// (global.css `.action-btn`): a pill at least 46 px tall, `0 1.35rem`
/// padding, Inter 0.92rem semibold. Held, it scales to 0.97 over 0.1 s.
/// Disabled, it is at half opacity without its shadow.
///
/// It is as wide as its label; give it a width (an `Expanded` in a row, as
/// ConfirmModal's `flex: 1`) to fill one. Large text grows it taller, never
/// clips the label.
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tone = ActionButtonTone.primary,
    this.icon,
    this.semanticLabel,
  });

  final String label;

  /// Null disables it.
  final VoidCallback? onPressed;
  final ActionButtonTone tone;

  /// An icon before the label, `0.45rem` from it.
  final IconPathData? icon;
  final String? semanticLabel;

  static const double minHeight = 46;
  static const double _paddingX = 21.6;
  static const double _gap = 7.2;
  static const double _fontSize = 14.72;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onPressed != null;
    final (foreground, shadow) = switch (tone) {
      ActionButtonTone.primary => (const Color(0xFFFFFFFF), _shadow(colors.primary, 0.28)),
      ActionButtonTone.danger => (const Color(0xFFFFFFFF), _shadow(colors.actionDangerBg, 0.26)),
      ActionButtonTone.secondary => (colors.textMain, null),
    };
    final style = MeetifyyFonts.interStyle(size: _fontSize, weight: TypeScale.semibold, height: 1.2, color: foreground);
    final icon = this.icon;
    final labelText = Text(label, style: style, textAlign: TextAlign.center);
    final content = icon == null
        ? labelText
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MeetifyyIcon(icon, size: 18, color: foreground),
              const SizedBox(width: _gap),
              Flexible(child: labelText),
            ],
          );

    final button = Pressable(
      onTap: onPressed,
      semanticLabel: semanticLabel,
      pressedScale: 0.97,
      pressedOpacity: 1,
      duration: const Duration(milliseconds: 100),
      builder: (context, pressed) => DecoratedBox(
        decoration: BoxDecoration(
          color: _background(colors, pressed && enabled),
          borderRadius: const BorderRadius.all(Radius.circular(9999)),
          boxShadow: enabled && shadow != null ? [shadow] : null,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _paddingX),
            child: Center(widthFactor: 1, heightFactor: 1, child: content),
          ),
        ),
      ),
    );
    return enabled ? button : Opacity(opacity: 0.5, child: button);
  }

  Color _background(MeetifyyColors colors, bool pressed) => switch (tone) {
    ActionButtonTone.primary => colors.primary,
    ActionButtonTone.danger => colors.actionDangerBg,
    ActionButtonTone.secondary => pressed ? colors.actionSecondaryBgActive : colors.actionSecondaryBg,
  };

  /// `0 4px 14px rgba(<tone>, alpha)`.
  static BoxShadow _shadow(Color color, double alpha) => cssShadow(0, 4, 14, color.withValues(alpha: alpha));
}
