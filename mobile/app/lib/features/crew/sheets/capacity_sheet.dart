import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Capacity modal (`CapacityModal` in `CreateActivityPage.jsx`):
/// `null` / empty = Unlimited (`999`), `2` = One-on-one, or custom integer >= 2.
Future<({int? maxMembers})?> showActivityCapacitySheet({
  required BuildContext context,
  required int? initialMaxMembers,
}) {
  return showDragSheet<({int? maxMembers})>(
    context: context,
    semanticLabel: 'Activity capacity',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 24, 20, 0),
      bottomPadding: 22,
    ),
    builder: (ctx) => _CapacitySheetBody(initialMaxMembers: initialMaxMembers),
  );
}

class _CapacitySheetBody extends StatefulWidget {
  const _CapacitySheetBody({required this.initialMaxMembers});

  final int? initialMaxMembers;

  @override
  State<_CapacitySheetBody> createState() => _CapacitySheetBodyState();
}

class _CapacitySheetBodyState extends State<_CapacitySheetBody> {
  late final TextEditingController _ctrl = TextEditingController(
    text: (widget.initialMaxMembers == null || widget.initialMaxMembers == 999)
        ? ''
        : '${widget.initialMaxMembers}',
  );
  final FocusNode _focus = FocusNode();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save() {
    final raw = _ctrl.text.trim();
    if (raw.isEmpty) {
      DragSheet.of(context).close((maxMembers: null));
      return;
    }
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 2) {
      setState(() => _error = 'Enter at least 2 people, or leave blank for unlimited.');
      return;
    }
    DragSheet.of(context).close((maxMembers: parsed > 999 ? 999 : parsed));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Capacity',
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Leave blank for unlimited spots, or set a maximum headcount including you.',
          style: MeetifyyFonts.interStyle(
            size: 13.2,
            height: 1.4,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 14),
        FieldTapArea(focusNode: _focus, child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _error != null ? colors.danger : colors.borderLight,
            ),
          ),
          alignment: Alignment.centerLeft,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _ctrl,
                builder: (context, value, child) =>
                    value.text.isEmpty ? child! : const SizedBox.shrink(),
                child: IgnorePointer(
                  child: Text(
                    '∞ Unlimited',
                    style: MeetifyyFonts.interStyle(
                      size: 16,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
              EditableText(
                controller: _ctrl,
                focusNode: _focus,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(3),
                ],
                style: MeetifyyFonts.interStyle(
                  size: 16,
                  weight: FontWeight.w600,
                  color: colors.textMain,
                ),
                cursorColor: colors.primaryInk,
                backgroundCursorColor: colors.bgSoft,
                selectionControls: materialTextSelectionHandleControls,
                contextMenuBuilder: (ctx, editable) =>
                    AdaptiveTextSelectionToolbar.editableText(
                  editableTextState: editable,
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _save(),
              ),
            ],
          ),
        )),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            style: MeetifyyFonts.interStyle(
              size: 12.2,
              color: colors.danger,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: ActionButton(
                label: 'One-on-one',
                tone: ActionButtonTone.secondary,
                onPressed: () => DragSheet.of(context).close((maxMembers: 2)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ActionButton(
                label: 'Save',
                tone: ActionButtonTone.primary,
                onPressed: _save,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
