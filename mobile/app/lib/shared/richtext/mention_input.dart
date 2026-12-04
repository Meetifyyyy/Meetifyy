import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/api_provider.dart';
import '../../core/utils/mentions.dart';
import '../widgets/user_avatar.dart';

/// Multiline/single-line text input with `@mention` detection and autocomplete
/// suggestions (`shared/components/MentionInput.jsx` + `MentionDropdown.jsx`).
///
/// Built directly on [EditableText] (no Material `TextField`), with the D-087
/// pointer-up keyboard re-assertion listener so tapping a focused field after
/// dismissing the system keyboard always re-opens the IME.
class MentionInput extends ConsumerStatefulWidget {
  const MentionInput({
    super.key,
    required this.controller,
    required this.focusNode,
    this.placeholder = "What's on your mind?",
    this.style,
    this.placeholderStyle,
    this.minLines = 1,
    this.maxLines = 8,
    this.maxLength,
    this.enabled = true,
    this.textInputAction = TextInputAction.newline,
    this.onChanged,
    this.onSubmitted,
    this.onMentionSelected,
    this.showSuggestionsAbove = false,
    this.contentPadding = EdgeInsets.zero,
    this.scrollPadding = const EdgeInsets.all(20),
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final TextStyle? style;
  final TextStyle? placeholderStyle;
  final int minLines;
  final int? maxLines;
  final int? maxLength;
  final bool enabled;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final ValueChanged<PostAuthor>? onMentionSelected;
  final bool showSuggestionsAbove;
  final EdgeInsetsGeometry contentPadding;

  /// Kept in view around the caret, as [EditableText.scrollPadding].
  final EdgeInsets scrollPadding;

  @override
  ConsumerState<MentionInput> createState() => _MentionInputState();
}

class _MentionInputState extends ConsumerState<MentionInput> {
  final GlobalKey<EditableTextState> _editableKey = GlobalKey<EditableTextState>();
  Timer? _debounce;
  List<PostAuthor> _suggestions = const [];
  String? _activeQuery;
  int _triggerIndex = -1;
  Offset? _downPosition;
  bool _wasEmpty = true;

  @override
  void initState() {
    super.initState();
    _wasEmpty = widget.controller.text.isEmpty;
    widget.controller.addListener(_handleControllerChange);
  }

  @override
  void didUpdateWidget(covariant MentionInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_handleControllerChange);
      widget.controller.addListener(_handleControllerChange);
      _wasEmpty = widget.controller.text.isEmpty;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_handleControllerChange);
    super.dispose();
  }

  void _handleControllerChange() {
    if (!mounted) return;
    final isEmpty = widget.controller.text.isEmpty;
    if (isEmpty != _wasEmpty) {
      _wasEmpty = isEmpty;
      setState(() {});
    }
    _detectMentionQuery();
  }

  void _detectMentionQuery() {
    final value = widget.controller.value;
    final text = value.text;
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      _clearSuggestions();
      return;
    }
    final caret = selection.baseOffset;
    if (caret <= 0 || caret > text.length) {
      _clearSuggestions();
      return;
    }
    final beforeCaret = text.substring(0, caret);
    final match = activeMentionQueryRegex.firstMatch(beforeCaret);
    if (match == null) {
      _clearSuggestions();
      return;
    }
    final query = match.group(1)!;
    final atIndex = beforeCaret.lastIndexOf('@$query');
    _triggerIndex = atIndex;
    if (query == _activeQuery) return;
    _activeQuery = query;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () => _search(query));
  }

  Future<void> _search(String query) async {
    if (!mounted || query.isEmpty) return;
    try {
      final results = await ref
          .read(apiProvider)
          .users
          .searchMentions(query: query, limit: 5);
      if (!mounted || _activeQuery != query) return;
      setState(() => _suggestions = results);
    } on Object {
      if (!mounted || _activeQuery != query) return;
      setState(() => _suggestions = const []);
    }
  }

  void _clearSuggestions() {
    _debounce?.cancel();
    _activeQuery = null;
    _triggerIndex = -1;
    if (_suggestions.isNotEmpty) {
      setState(() => _suggestions = const []);
    }
  }

  void _selectMention(PostAuthor user) {
    final value = widget.controller.value;
    final text = value.text;
    final caret = value.selection.isValid ? value.selection.baseOffset : text.length;
    final start = (_triggerIndex >= 0 && _triggerIndex <= caret) ? _triggerIndex : caret;
    final replacement = '@${user.username} ';
    final nextText = text.replaceRange(start, caret, replacement);
    final nextOffset = start + replacement.length;
    widget.controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
    widget.onMentionSelected?.call(user);
    widget.onChanged?.call(nextText);
    _clearSuggestions();
    widget.focusNode.requestFocus();
    _editableKey.currentState?.requestKeyboard();
  }

  void _handlePointerDown(PointerDownEvent event) {
    _downPosition = event.position;
  }

  void _handlePointerUp(PointerUpEvent event) {
    final down = _downPosition;
    _downPosition = null;
    if (!widget.enabled) return;
    if (down != null && (event.position - down).distance > 18) return;
    if (!widget.focusNode.hasFocus) {
      widget.focusNode.requestFocus();
    }
    _editableKey.currentState?.requestKeyboard();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textStyle = widget.style ??
        MeetifyyFonts.interStyle(
          size: 15.5,
          height: 1.5,
          color: colors.textMain,
        );
    final hintStyle = widget.placeholderStyle ??
        textStyle.copyWith(
          color: colors.textLight,
        );
    final isEmpty = widget.controller.text.isEmpty;

    final editor = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerUp: _handlePointerUp,
      child: Padding(
        padding: widget.contentPadding,
        child: Stack(
          alignment: Alignment.topLeft,
          children: [
            if (isEmpty)
              IgnorePointer(
                child: Text(
                  widget.placeholder,
                  style: hintStyle,
                  maxLines: widget.minLines,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            EditableText(
              key: _editableKey,
              controller: widget.controller,
              focusNode: widget.focusNode,
              style: textStyle,
              cursorColor: colors.primaryInk,
              backgroundCursorColor: colors.border,
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              scrollPadding: widget.scrollPadding,
              readOnly: !widget.enabled,
              textInputAction: widget.textInputAction,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [
                if (widget.maxLength != null)
                  LengthLimitingTextInputFormatter(widget.maxLength),
              ],
              onChanged: (value) {
                widget.onChanged?.call(value);
              },
              onSubmitted: (_) => widget.onSubmitted?.call(),
            ),
          ],
        ),
      ),
    );

    if (_suggestions.isEmpty) return editor;

    final dropdown = _MentionSuggestionsList(
      suggestions: _suggestions,
      onSelect: _selectMention,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showSuggestionsAbove) ...[
          dropdown,
          const SizedBox(height: 6),
        ],
        editor,
        if (!widget.showSuggestionsAbove) ...[
          const SizedBox(height: 6),
          dropdown,
        ],
      ],
    );
  }
}

class _MentionSuggestionsList extends StatelessWidget {
  const _MentionSuggestionsList({
    required this.suggestions,
    required this.onSelect,
  });

  final List<PostAuthor> suggestions;
  final ValueChanged<PostAuthor> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
        boxShadow: Shadows.md(colors),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < suggestions.length; i++) ...[
              if (i > 0)
                SizedBox(
                  height: 1,
                  child: ColoredBox(color: colors.borderLight),
                ),
              _MentionRow(
                user: suggestions[i],
                onTap: () => onSelect(suggestions[i]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MentionRow extends StatelessWidget {
  const _MentionRow({
    required this.user,
    required this.onTap,
  });

  final PostAuthor user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            UserAvatar(
              avatar: user.avatar,
              size: 30,
              name: user.shownName,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    user.shownName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 13.5,
                      weight: FontWeight.w600,
                      color: colors.textMain,
                    ),
                  ),
                  Text(
                    '@${user.username}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 12,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
