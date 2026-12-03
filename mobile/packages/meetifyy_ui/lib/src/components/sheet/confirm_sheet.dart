import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../icons/icon_path_data.dart';
import '../../icons/meetifyy_icon.dart';
import '../../icons/meetifyy_icons.g.dart';
import '../../theme/theme_x.dart';
import '../../tokens/typography.dart';
import '../buttons/action_button.dart';
import 'drag_sheet.dart';

/// Asks to confirm something (shared/components/modals/ConfirmModal.jsx):
/// an icon disc, the title, an optional [description], then Cancel and the
/// confirm button side by side. Completes with true for the confirm button,
/// false for Cancel, Back, a tap outside or a drag, once the sheet has left.
///
/// A bottom sheet on a phone; a 350 px dialog on a wide screen, or anywhere
/// with [centered].
Future<bool> showConfirmSheet({
  required BuildContext context,
  required String title,
  String? description,
  String? cancelText = 'Cancel',
  String confirmText = 'Confirm',
  bool destructive = false,
  IconPathData? icon,
  bool centered = false,
}) async {
  final confirmed = await showDragSheet<bool>(
    context: context,
    centered: centered,
    semanticLabel: title,
    style: DragSheetStyle(
      // `padding-top: 1.75rem; padding-left/right: 1.25rem` on phones.
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
      dialogWidth: 350,
      dialogMaxWidthFactor: 0.9,
      dialogPadding: const EdgeInsets.all(32),
      dialogMargin: centered ? _centredMargin : null,
    ),
    builder: (context) => ConfirmSheetBody(
      title: title,
      description: description,
      cancelText: cancelText,
      confirmText: confirmText,
      destructive: destructive,
      icon: icon,
      onCancel: () => DragSheet.of(context).close(false),
      onConfirm: () => DragSheet.of(context).close(true),
    ),
  );
  return confirmed ?? false;
}

/// `.centeredOverlay`: clear of the bars and the keyboard, at least
/// `1.25rem` above and below and `1rem` at the sides.
EdgeInsets _centredMargin(EdgeInsets safe, double keyboard) => EdgeInsets.fromLTRB(
  math.max(16, safe.left),
  math.max(20, safe.top),
  math.max(16, safe.right),
  math.max(20, math.max(safe.bottom, keyboard)),
);

/// The confirmation's content, for a sheet that shows it in its own way.
class ConfirmSheetBody extends StatelessWidget {
  const ConfirmSheetBody({
    super.key,
    required this.title,
    this.description,
    this.cancelText = 'Cancel',
    this.confirmText = 'Confirm',
    this.destructive = false,
    this.icon,
    required this.onCancel,
    required this.onConfirm,
  });

  final String title;
  final String? description;
  /// Null for something only to read, with one button.
  final String? cancelText;
  final String confirmText;
  final bool destructive;
  final IconPathData? icon;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final cancelText = this.cancelText;
    final description = this.description;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ExcludeSemantics(
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: destructive ? colors.confirmIconDangerBg : colors.confirmIconPrimaryBg,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                icon ?? (destructive ? MeetifyyIcons.alertTriangle : MeetifyyIcons.info),
                size: 24,
                strokeWidth: 2,
                color: destructive ? colors.confirmIconDanger : colors.confirmIconPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text(title, textAlign: TextAlign.center, style: context.text.sectionTitle),
        ),
        const SizedBox(height: 8),
        if (description != null) ...[
          Text(
            description,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: 14.08, height: 1.45, color: colors.textMuted),
          ),
          const SizedBox(height: 24),
        ],
        // `display: flex`: both buttons as tall as the taller when text scales
        // up or labels wrap; at standard scale with short labels both buttons
        // share `ActionButton.minHeight` (46 px), avoiding IntrinsicHeight's
        // double speculative layout pass.
        Builder(
          builder: (context) {
            final row = Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cancelText != null) ...[
                  Expanded(
                    child: ActionButton(label: cancelText, tone: ActionButtonTone.secondary, onPressed: onCancel),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: ActionButton(
                    label: confirmText,
                    tone: destructive ? ActionButtonTone.danger : ActionButtonTone.primary,
                    onPressed: onConfirm,
                  ),
                ),
              ],
            );
            final scaled = MediaQuery.textScalerOf(context).scale(14.72);
            final mayWrap = scaled > 15.5 || (cancelText ?? '').length > 14 || confirmText.length > 14;
            if (mayWrap) return IntrinsicHeight(child: row);
            return SizedBox(height: ActionButton.minHeight, child: row);
          },
        ),
      ],
    );
  }
}
