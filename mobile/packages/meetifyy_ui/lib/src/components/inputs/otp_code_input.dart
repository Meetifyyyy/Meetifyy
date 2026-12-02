import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../theme/theme_x.dart';
import '../../tokens/colors.dart';
import '../../tokens/layout.dart';
import '../../tokens/motion.dart';
import '../../tokens/shape.dart';
import '../../tokens/typography.dart';

/// Visual styling for [OtpCodeInput]. Defaults to [OtpCodeInputStyle.standard]
/// (`OtpCodeInput.module.css`); auth screens pass the auth-kit style.
@immutable
class OtpCodeInputStyle {
  const OtpCodeInputStyle({
    this.boxHeight,
    this.maxBoxWidth,
    this.maxGroupWidth = 360,
    this.gap = Space.x2,
    this.compactGap = Space.x1_5,
    this.compactBreakpoint = 420,
    this.borderRadius = Radii.md,
    this.fontSize = 20,
    this.compactFontSize = 17.6,
    this.fontWeight = TypeScale.semibold,
    this.borderWidth = 1.5,
    required this.background,
    required this.focusBackground,
    required this.invalidBackground,
    required this.borderColor,
    required this.focusBorderColor,
    required this.invalidBorderColor,
    required this.textColor,
    this.focusRingColor,
    this.focusRingWidth = 0,
  });

  factory OtpCodeInputStyle.standard(MeetifyyColors colors) => OtpCodeInputStyle(
        background: colors.bgSoft,
        focusBackground: colors.isDark ? colors.bgAlt : colors.bgWhite,
        invalidBackground: colors.bgSoft,
        borderColor: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : colors.border,
        focusBorderColor: colors.primaryInk,
        invalidBorderColor: colors.danger,
        textColor: colors.textMain,
      );

  final double? boxHeight;
  final double? maxBoxWidth;
  final double? maxGroupWidth;
  final double gap;
  final double compactGap;
  final double compactBreakpoint;
  final double borderRadius;
  final double fontSize;
  final double compactFontSize;
  final FontWeight fontWeight;
  final double borderWidth;
  final Color background;
  final Color focusBackground;
  final Color invalidBackground;
  final Color borderColor;
  final Color focusBorderColor;
  final Color invalidBorderColor;
  final Color textColor;
  final Color? focusRingColor;
  final double focusRingWidth;
}

/// Six separate numeric boxes for emailed verification codes (`OtpCodeInput.jsx`).
///
/// Uses a zero-width-space sentinel in each box so soft-keyboard Backspace on an
/// empty box moves focus back to the previous digit reliably on Android IMEs.
class OtpCodeInput extends StatefulWidget {
  const OtpCodeInput({
    super.key,
    required this.value,
    required this.onChanged,
    this.onComplete,
    this.enabled = true,
    this.invalid = false,
    this.autofocus = false,
    this.style,
    this.length = 6,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onComplete;
  final bool enabled;
  final bool invalid;
  final bool autofocus;
  final OtpCodeInputStyle? style;
  final int length;

  @override
  State<OtpCodeInput> createState() => _OtpCodeInputState();
}

class _OtpCodeInputState extends State<OtpCodeInput> {
  static const _sentinel = '\u200B';
  static final _nonDigit = RegExp(r'\D');

  late List<TextEditingController> _controllers;
  late List<FocusNode> _focusNodes;
  late List<GlobalKey<EditableTextState>> _editableKeys;
  late List<String> _digits;
  String _lastCompleted = '';
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _digits = _normalize(widget.value);
    _focusNodes = List.generate(widget.length, _buildFocusNode);
    _editableKeys = List.generate(widget.length, (i) => GlobalKey<EditableTextState>(debugLabel: 'otp_edit_$i'));
    _controllers = List.generate(widget.length, (i) {
      final controller = TextEditingController(text: '$_sentinel${_digits[i]}');
      controller.selection = TextSelection.collapsed(offset: controller.text.length);
      controller.addListener(() => _onControllerChanged(i));
      return controller;
    });
    if (widget.autofocus && widget.enabled && _focusNodes.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.enabled) {
          _focusNodes.first.requestFocus();
          _editableKeys.first.currentState?.requestKeyboard();
        }
      });
    }
    _maybeComplete(widget.value);
  }

  FocusNode _buildFocusNode(int index) {
    final node = FocusNode(
      debugLabel: 'otp_$index',
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.backspace &&
            _digits[index].isEmpty &&
            index > 0) {
          _focusNodes[index - 1].requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    node.addListener(() {
      if (mounted) setState(() {});
    });
    return node;
  }

  List<String> _normalize(String raw) {
    final clean = raw.replaceAll(_nonDigit, '');
    return List<String>.generate(
      widget.length,
      (i) => i < clean.length ? clean[i] : '',
    );
  }

  String _joined(List<String> digits) {
    final raw = digits.join();
    return raw.length <= widget.length ? raw : raw.substring(0, widget.length);
  }

  void _setControllerText(int index, String digit) {
    final nextText = '$_sentinel$digit';
    final controller = _controllers[index];
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  void _syncControllersFromDigits() {
    _syncing = true;
    try {
      for (var i = 0; i < widget.length; i++) {
        final expected = '$_sentinel${_digits[i]}';
        final controller = _controllers[i];
        if (controller.text != expected) {
          controller.value = TextEditingValue(
            text: expected,
            selection: TextSelection.collapsed(offset: expected.length),
          );
        }
      }
    } finally {
      _syncing = false;
    }
  }

  @override
  void didUpdateWidget(OtpCodeInput old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      final incoming = _normalize(widget.value);
      final current = _joined(_digits);
      final target = _joined(incoming);
      if (current != target) {
        _digits = incoming;
        _syncControllersFromDigits();
      }
      if (widget.value.isEmpty) {
        final anySubFocus = _focusNodes.skip(1).any((n) => n.hasFocus);
        if (anySubFocus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _focusNodes.isNotEmpty) _focusNodes.first.requestFocus();
          });
        }
      }
      _maybeComplete(target);
    }
  }

  void _maybeComplete(String code) {
    if (code.length == widget.length && !_nonDigit.hasMatch(code)) {
      if (_lastCompleted != code) {
        _lastCompleted = code;
        widget.onComplete?.call(code);
      }
    } else {
      _lastCompleted = '';
    }
  }

  void _commitDigits(List<String> nextDigits) {
    _digits = nextDigits;
    _syncControllersFromDigits();
    final joined = _joined(nextDigits);
    if (joined.length < widget.length) _lastCompleted = '';
    widget.onChanged(joined);
    if (joined.length == widget.length && !_nonDigit.hasMatch(joined) && _lastCompleted != joined) {
      _lastCompleted = joined;
      widget.onComplete?.call(joined);
    }
  }

  void _onControllerChanged(int index) {
    if (_syncing || !widget.enabled) return;
    final controller = _controllers[index];
    final raw = controller.text;
    final hadSentinel = raw.contains(_sentinel);
    final oldDigit = _digits[index];
    final clean = raw.replaceAll(_nonDigit, '');

    // Soft-keyboard Backspace deleted the sentinel in an already-empty box.
    if (!hadSentinel && oldDigit.isEmpty && clean.isEmpty) {
      _syncing = true;
      try {
        _setControllerText(index, '');
      } finally {
        _syncing = false;
      }
      if (index > 0) _focusNodes[index - 1].requestFocus();
      return;
    }

    // Clamp selection past the leading sentinel if nothing changed structurally.
    if (hadSentinel && clean == oldDigit && raw == '$_sentinel$oldDigit') {
      final offset = controller.selection.extentOffset;
      if (offset < 1 && controller.selection.isCollapsed) {
        _syncing = true;
        try {
          controller.selection = TextSelection.collapsed(offset: raw.length);
        } finally {
          _syncing = false;
        }
      }
      return;
    }

    // Replaced single digit when box already held one (e.g. typing over filled box).
    if (hadSentinel && oldDigit.isNotEmpty && clean.length == 2 && clean.contains(oldDigit)) {
      final replacement = clean[0] == oldDigit ? clean[1] : clean[0];
      final next = List<String>.of(_digits);
      next[index] = replacement;
      _commitDigits(next);
      if (index < widget.length - 1) _focusNodes[index + 1].requestFocus();
      return;
    }

    if (clean.length > 1) {
      // Paste / SMS autofill: spread across all boxes if whole code or forward from index.
      final next = List<String>.of(_digits);
      final fromStart =
          clean.length >= widget.length && (index == 0 || _digits.every((d) => d.isEmpty));
      final start = fromStart ? 0 : index;
      for (var i = 0; i < clean.length && start + i < widget.length; i++) {
        next[start + i] = clean[i];
      }
      _commitDigits(next);
      final targetFocus = math.min(start + clean.length, widget.length - 1);
      _focusNodes[targetFocus].requestFocus();
      return;
    }

    if (clean.length == 1) {
      final next = List<String>.of(_digits);
      next[index] = clean;
      _commitDigits(next);
      if (index < widget.length - 1) _focusNodes[index + 1].requestFocus();
      return;
    }

    // Cleared non-empty box (delete key / test clear) or rejected non-digit input.
    if (oldDigit.isNotEmpty) {
      final next = List<String>.of(_digits);
      next[index] = '';
      _commitDigits(next);
      return;
    }

    _syncing = true;
    try {
      _setControllerText(index, oldDigit);
    } finally {
      _syncing = false;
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
    final style = widget.style ?? OtpCodeInputStyle.standard(colors);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final isCompact = viewportWidth <= style.compactBreakpoint;
    final gap = isCompact ? style.compactGap : style.gap;
    final fontSize = isCompact ? style.compactFontSize : style.fontSize;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 150);

    Widget grid = Row(
      children: [
        for (var i = 0; i < widget.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(
            child: _OtpDigitBox(
              editableKey: _editableKeys[i],
              controller: _controllers[i],
              focusNode: _focusNodes[i],
              enabled: widget.enabled,
              invalid: widget.invalid,
              style: style,
              fontSize: fontSize,
              duration: duration,
              semanticLabel: 'Digit ${i + 1}',
              onSubmitted: () {
                if (i < widget.length - 1) {
                  _focusNodes[i + 1].requestFocus();
                  _editableKeys[i + 1].currentState?.requestKeyboard();
                } else {
                  final code = _joined(_digits);
                  if (code.length == widget.length) widget.onComplete?.call(code);
                }
              },
            ),
          ),
        ],
      ],
    );

    if (style.maxGroupWidth != null) {
      grid = Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: style.maxGroupWidth!),
          child: grid,
        ),
      );
    }

    return Semantics(
      container: true,
      label: 'Verification code',
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.6,
        child: grid,
      ),
    );
  }
}

class _OtpDigitBox extends StatelessWidget {
  const _OtpDigitBox({
    required this.editableKey,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.invalid,
    required this.style,
    required this.fontSize,
    required this.duration,
    required this.semanticLabel,
    required this.onSubmitted,
  });

  final GlobalKey<EditableTextState> editableKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool invalid;
  final OtpCodeInputStyle style;
  final double fontSize;
  final Duration duration;
  final String semanticLabel;
  final VoidCallback onSubmitted;

  void _handleTap() {
    if (!enabled) return;
    focusNode.requestFocus();
    editableKey.currentState?.requestKeyboard();
    controller.selection = TextSelection.collapsed(offset: controller.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final focused = focusNode.hasFocus && enabled;
    final bg = invalid
        ? style.invalidBackground
        : focused
            ? style.focusBackground
            : style.background;
    final borderColor = invalid
        ? style.invalidBorderColor
        : focused
            ? style.focusBorderColor
            : style.borderColor;
    final textStyle = MeetifyyFonts.interStyle(
      size: fontSize,
      weight: style.fontWeight,
      height: 1.0,
      color: style.textColor,
    );

    Widget box = GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? _handleTap : null,
      child: AnimatedContainer(
        duration: duration,
        curve: Motion.ease,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(style.borderRadius),
          border: Border.all(color: borderColor, width: style.borderWidth),
          boxShadow: focused && style.focusRingColor != null && style.focusRingWidth > 0
              ? [BoxShadow(color: style.focusRingColor!, spreadRadius: style.focusRingWidth)]
              : const [],
        ),
        alignment: Alignment.center,
        child: ExcludeSemantics(
          child: EditableText(
            key: editableKey,
            controller: controller,
            focusNode: focusNode,
            style: textStyle,
            cursorColor: style.focusBorderColor,
            backgroundCursorColor: style.borderColor,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d\u200B]')),
            ],
            readOnly: !enabled,
            rendererIgnoresPointer: true,
            showCursor: true,
            onSubmitted: (_) => onSubmitted(),
          ),
        ),
      ),
    );

    if (style.boxHeight != null) {
      box = SizedBox(height: style.boxHeight, child: box);
    } else {
      box = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: AspectRatio(aspectRatio: 1, child: box),
      );
    }
    if (style.maxBoxWidth != null) {
      box = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: style.maxBoxWidth!),
        child: box,
      );
    }
    return Semantics(
      textField: true,
      enabled: enabled,
      label: semanticLabel,
      child: Center(child: box),
    );
  }
}
