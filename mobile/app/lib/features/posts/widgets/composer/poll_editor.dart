import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../application/composer_controller.dart';

/// Below this many characters left, the counter shows; below the second, it warns
/// (`PollEditor.jsx`).
const int pollOptionCountVisibleAt = 30;
const int pollOptionCountWarningAt = 10;

/// Poll option builder inside the post composer (`features/feed/components/composer/PollEditor.jsx`).
class PollEditor extends StatefulWidget {
  const PollEditor({
    super.key,
    required this.options,
    required this.onOptionChanged,
    required this.onAddOption,
    required this.onRemoveOption,
    required this.onClosePoll,
    this.problem,
    this.enabled = true,
  });

  final List<String> options;
  final void Function(int index, String value) onOptionChanged;
  final VoidCallback onAddOption;
  final ValueChanged<int> onRemoveOption;
  final VoidCallback onClosePoll;
  final String? problem;
  final bool enabled;

  @override
  State<PollEditor> createState() => _PollEditorState();
}

class _PollEditorState extends State<PollEditor> {
  final List<TextEditingController> _controllers = <TextEditingController>[];
  final List<FocusNode> _focusNodes = <FocusNode>[];
  final List<GlobalKey<EditableTextState>> _editableKeys =
      <GlobalKey<EditableTextState>>[];

  @override
  void initState() {
    super.initState();
    _syncControllers();
  }

  @override
  void didUpdateWidget(covariant PollEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncControllers();
  }

  void _syncControllers() {
    while (_controllers.length < widget.options.length) {
      final idx = _controllers.length;
      _controllers.add(TextEditingController(text: widget.options[idx]));
      _focusNodes.add(FocusNode());
      _editableKeys.add(GlobalKey<EditableTextState>());
    }
    while (_controllers.length > widget.options.length) {
      _controllers.removeLast().dispose();
      _focusNodes.removeLast().dispose();
      _editableKeys.removeLast();
    }
    for (var i = 0; i < widget.options.length; i++) {
      if (_controllers[i].text != widget.options[i]) {
        _controllers[i].value = TextEditingValue(
          text: widget.options[i],
          selection: TextSelection.collapsed(offset: widget.options[i].length),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final canRemove = widget.options.length > minPollOptions;
    final canAdd = widget.options.length < maxPollOptions;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    MeetifyyIcon(
                      MeetifyyIcons.barChart2,
                      size: 16,
                      color: colors.primaryInk,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Poll',
                      style: MeetifyyFonts.interStyle(
                        size: 13,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                  ],
                ),
                Pressable(
                  enabled: widget.enabled,
                  onTap: widget.onClosePoll,
                  semanticLabel: 'Remove poll',
                  child: Text(
                    'Remove',
                    style: MeetifyyFonts.interStyle(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: colors.danger,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < widget.options.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final textLen = _controllers[i].text.length;
                  final left = maxPollOptionLength - textLen;
                  final showCount = left <= pollOptionCountVisibleAt;
                  final countColor = left <= 0
                      ? colors.danger
                      : (left <= pollOptionCountWarningAt
                          ? const Color(0xFFD97706)
                          : colors.textMuted);
                  return Row(
                    children: [
                      Expanded(
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerUp: (_) {
                            if (!widget.enabled) return;
                            if (!_focusNodes[i].hasFocus) {
                              _focusNodes[i].requestFocus();
                            }
                            _editableKeys[i].currentState?.requestKeyboard();
                          },
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: colors.border),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 9,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Stack(
                                      alignment: Alignment.centerLeft,
                                      children: [
                                        if (_controllers[i].text.isEmpty)
                                          IgnorePointer(
                                            child: Text(
                                              'Option ${i + 1}',
                                              style: MeetifyyFonts.interStyle(
                                                size: 13.5,
                                                color: colors.textLight,
                                              ),
                                            ),
                                          ),
                                        EditableText(
                                          key: _editableKeys[i],
                                          controller: _controllers[i],
                                          focusNode: _focusNodes[i],
                                          readOnly: !widget.enabled,
                                          style: MeetifyyFonts.interStyle(
                                            size: 13.5,
                                            color: colors.textMain,
                                          ),
                                          cursorColor: colors.primaryInk,
                                          backgroundCursorColor: colors.border,
                                          maxLines: 1,
                                          inputFormatters: [
                                            LengthLimitingTextInputFormatter(
                                              maxPollOptionLength,
                                            ),
                                          ],
                                          onChanged: (val) {
                                            setState(() {});
                                            widget.onOptionChanged(i, val);
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (showCount) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      '$left',
                                      style: MeetifyyFonts.interStyle(
                                        size: 11.5,
                                        weight: left <= pollOptionCountWarningAt
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        color: countColor,
                                      ).copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (canRemove) ...[
                        const SizedBox(width: 6),
                        Pressable(
                          enabled: widget.enabled,
                          onTap: () => widget.onRemoveOption(i),
                          semanticLabel: 'Remove option ${i + 1}',
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: Center(
                              child: MeetifyyIcon(
                                MeetifyyIcons.x,
                                size: 16,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
            if (canAdd) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Pressable(
                  enabled: widget.enabled,
                  onTap: widget.onAddOption,
                  semanticLabel: 'Add poll option',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MeetifyyIcon(
                        MeetifyyIcons.plus,
                        size: 15,
                        color: colors.primaryInk,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Add option',
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          weight: FontWeight.w600,
                          color: colors.primaryInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              widget.problem ?? 'Up to $maxPollOptions options · one vote each',
              style: MeetifyyFonts.interStyle(
                size: 12,
                weight: widget.problem != null ? FontWeight.w600 : FontWeight.w400,
                color: widget.problem != null ? colors.danger : colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
