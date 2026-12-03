import 'package:flutter/widgets.dart';

import '../../icons/icon_path_data.dart';
import '../../icons/meetifyy_icon.dart';
import '../../primitives/pressable.dart';
import '../../theme/theme_x.dart';
import '../../tokens/typography.dart';
import '../glass/glass_surface.dart';

/// The three looks of `.action-btn` (global.css), each drawn on the app's
/// glass (GlassPill.module.css) at the owner's request (D-070).
enum ActionButtonTone {
  /// `--primary`: the brand glass (blue to violet), white label, no
  /// shadow under it.
  primary,

  /// `--secondary`: the neutral glass (white; the raised surface in dark).
  secondary,

  /// `--danger`: red glass from `#DC2626` (keeps the white label above 4.5:1).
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
    final (foreground, glass) = switch (tone) {
      ActionButtonTone.primary => (const Color(0xFFFFFFFF), GlassTone.primary),
      ActionButtonTone.danger => (const Color(0xFFFFFFFF), GlassTone.danger),
      ActionButtonTone.secondary => (colors.textMain, GlassTone.neutral),
    };
    final style = MeetifyyFonts.interStyle(size: _fontSize, weight: TypeScale.semibold, height: 1.2, color: foreground)
        .copyWith(shadows: glass == GlassTone.neutral ? null : _labelShadow);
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
      child: GlassSurface(
        tone: glass,
        // No shadow under a coloured button, or under a disabled one.
        drop: enabled && tone == ActionButtonTone.secondary ? null : const <BoxShadow>[],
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

  /// GlassPill's `text-shadow: 0 1px 1px rgba(0, 0, 0, 0.1)` on coloured glass.
  static const _labelShadow = [Shadow(offset: Offset(0, 1), color: Color(0x1A000000))];
}
