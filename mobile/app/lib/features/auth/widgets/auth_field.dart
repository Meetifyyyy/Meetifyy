import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/availability_check.dart';
import 'auth_palette.dart';

/// A sign-in text field (AuthField.jsx / PasswordField.jsx with
/// authKit.module.css): a filled box at rest, clear with a blue border while
/// it is active, and a red border while it is invalid. The label is the placeholder and the screen-reader
/// name. An error shows under the field with an alert icon, a [hint] when
/// there is no error. The line under the field is reserved even when empty
/// (`.messageSlot`, 1.3rem), so a message appearing moves nothing; Log in
/// turns that off ([reserveMessage]).
///
/// [obscure] makes it a password field with the eye toggle. Android autofill
/// (password managers) is offered through [autofillHints] (D-048).
class AuthField extends StatefulWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    this.focusNode,
    this.error,
    this.obscure = false,
    this.keyboardType = TextInputType.text,
    this.textInputAction = TextInputAction.next,
    this.textCapitalization = TextCapitalization.none,
    this.autofillHints = const [],
    this.inputFormatters = const [],
    this.maxLength,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.hint,
    this.reserveMessage = true,
    this.invalid = false,
    this.status,
    this.paletteOverride,
    this.borderRadius = 18,
    this.height = 54,
    this.scrollPadding = const EdgeInsets.all(20),
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? error;
  final bool obscure;
  final TextInputType keyboardType;
  final TextInputAction textInputAction;
  final TextCapitalization textCapitalization;
  final Iterable<String> autofillHints;
  final List<TextInputFormatter> inputFormatters;
  final int? maxLength;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;

  /// Muted guidance under the field while it has no error.
  final String? hint;

  /// Keeps the message line's height when there is no message.
  final bool reserveMessage;

  /// Marks the box red without rendering a per-field error message line.
  final bool invalid;

  /// Optional live availability indicator rendered inside the trailing edge.
  final AvailabilityStatus? status;

  /// Optional palette override (e.g. Campus Meadow login palette).
  final AuthPalette? paletteOverride;

  /// Field box corner radius (defaults to [Radii.md]).
  final double borderRadius;

  /// Field box height in logical pixels.
  final double height;

  /// Scroll margin used by [EditableText] when focused.
  final EdgeInsets scrollPadding;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  FocusNode? _ownFocus;
  bool _visible = false;
  final GlobalKey<EditableTextState> editableTextKey = GlobalKey<EditableTextState>();
  Offset? _pointerDownPos;
  Duration? _pointerDownTime;
  Duration? _lastPointerUpHandled;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _pointerDownPos = event.position;
    _pointerDownTime = event.timeStamp;
    editableTextKey.currentState?.renderEditable.handleTapDown(
      TapDownDetails(globalPosition: event.position),
    );
  }

  void _handlePointerUp(PointerUpEvent event) {
    final downPos = _pointerDownPos;
    final downTime = _pointerDownTime;
    _pointerDownPos = null;
    _pointerDownTime = null;
    if (!widget.enabled || downPos == null || downTime == null) return;
    if ((event.position - downPos).distance <= kTouchSlop &&
        event.timeStamp - downTime < kLongPressTimeout) {
      _lastPointerUpHandled = event.timeStamp;
      _requestKeyboard(selectAtTap: true);
    }
  }

  void _handlePointerCancel(PointerCancelEvent _) {
    _pointerDownPos = null;
    _pointerDownTime = null;
  }

  void _handleOuterTap() {
    if (!widget.enabled) return;
    // Avoid double-invoking TextInput.show when the inner Listener already
    // handled this exact pointer-up event.
    final last = _lastPointerUpHandled;
    _lastPointerUpHandled = null;
    if (last != null) return;
    _requestKeyboard(selectAtTap: true);
  }

  void _requestKeyboard({bool selectAtTap = false}) {
    if (!widget.enabled) return;
    final editable = editableTextKey.currentState;
    if (editable != null) {
      if (selectAtTap) {
        editable.renderEditable.selectPosition(cause: SelectionChangedCause.tap);
      }
      editable.requestKeyboard();
    } else {
      _focus.requestFocus();
    }
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_rebuild);
    widget.controller.addListener(_rebuild);
  }

  @override
  void didUpdateWidget(AuthField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_rebuild);
      widget.controller.addListener(_rebuild);
    }
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_rebuild);
      _focus.addListener(_rebuild);
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_rebuild);
    widget.controller.removeListener(_rebuild);
    _ownFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.colors.isDark;
    final palette = widget.paletteOverride ?? AuthPalette.of(context.colors);
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
    final focused = _focus.hasFocus;
    final hasError = widget.error != null;
    final statusInvalid = widget.status == AvailabilityStatus.rejected ||
        widget.status == AvailabilityStatus.invalid;
    final invalid = hasError || widget.invalid || statusInvalid;
    final masked = widget.obscure && !_visible;
    final empty = widget.controller.text.isEmpty;
    final showStatus = !widget.obscure && widget.status != null;
    final formatters = widget.maxLength == null
        ? widget.inputFormatters
        : <TextInputFormatter>[
            ...widget.inputFormatters,
            LengthLimitingTextInputFormatter(widget.maxLength),
          ];

    final text = MeetifyyFonts.interStyle(size: 16, color: palette.text);
    // input[type=password]: 1.1rem with 0.1em tracking; its placeholder stays 1rem.
    final maskedText = MeetifyyFonts.interStyle(size: 17.6, letterSpacingEm: 0.1, height: 1, color: palette.text);
    final placeholder = MeetifyyFonts.interStyle(size: 16, color: palette.placeholder);

    final border = invalid
        ? AuthPalette.danger
        : focused
        ? palette.fieldActiveBorder
        : const Color(0x00000000);
    final editable = EditableText(
      key: editableTextKey,
      controller: widget.controller,
      focusNode: _focus,
      readOnly: !widget.enabled,
      style: masked ? maskedText : text,
      cursorColor: palette.text,
      backgroundCursorColor: palette.placeholder,
      selectionColor: accent.withValues(alpha: 0.28),
      selectionControls: materialTextSelectionHandleControls,
      contextMenuBuilder: (context, state) => AdaptiveTextSelectionToolbar.editableText(editableTextState: state),
      obscureText: masked,
      obscuringCharacter: '•',
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: widget.obscure ? TextInputType.visiblePassword : widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      inputFormatters: formatters,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      maxLines: 1,
      cursorWidth: 1.5,
      scrollPadding: widget.scrollPadding,
      textCapitalization: widget.textCapitalization,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextFieldTapRegion(
          child: AnimatedOpacity(
            opacity: widget.enabled ? 1.0 : 0.55,
            duration: const Duration(milliseconds: 160),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Motion.ease,
              height: widget.height,
              decoration: BoxDecoration(
                color: focused ? palette.fieldFocused : palette.field,
                borderRadius: BorderRadius.circular(widget.borderRadius),
                // Always there, so the text never moves when it shows.
                border: Border.all(color: border, width: 1.5),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      textField: true,
                      label: widget.label,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) {
                          if (!widget.enabled) return;
                          editableTextKey.currentState?.renderEditable.handleTapDown(d);
                        },
                        onTap: _handleOuterTap,
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: 16.8,
                            right: (widget.obscure || showStatus) ? 4.0 : 16.8,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.centerLeft,
                              children: [
                                if (empty)
                                  IgnorePointer(
                                    child: ExcludeSemantics(
                                      child: Text(widget.label, style: placeholder, maxLines: 1),
                                    ),
                                  ),
                                Listener(
                                  behavior: HitTestBehavior.translucent,
                                  onPointerDown: _handlePointerDown,
                                  onPointerUp: _handlePointerUp,
                                  onPointerCancel: _handlePointerCancel,
                                  child: editable,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.obscure)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _EyeToggle(
                        visible: _visible,
                        color: palette.eye,
                        onToggle: _toggle,
                      ),
                    )
                  else if (showStatus)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _AvailabilityIcon(status: widget.status!, palette: palette),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (hasError)
          _FieldError(message: widget.error!, color: palette.messageError, reserve: widget.reserveMessage)
        else if (widget.hint != null)
          _FieldHint(message: widget.hint!, color: palette.placeholder)
        else if (widget.reserveMessage)
          // 0.35rem above an empty 1.3rem line.
          const SizedBox(height: 5.6 + 20.8),
      ],
    );
  }

  /// Shows or hides the password, keeping the caret where it was
  /// (PasswordToggle.jsx restores the selection).
  void _toggle() {
    final selection = widget.controller.selection;
    final hadFocus = _focus.hasFocus;
    setState(() => _visible = !_visible);
    widget.controller.selection = selection;
    if (hadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focus.hasFocus) _requestKeyboard();
      });
    }
  }
}

/// The eye button: 32 px target, 18 px icon; never takes focus.
class _EyeToggle extends StatelessWidget {
  const _EyeToggle({required this.visible, required this.color, required this.onToggle});

  final bool visible;
  final Color color;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: visible,
      label: visible ? 'Hide password' : 'Show password',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        child: SizedBox.square(
          dimension: 40,
          child: Center(child: MeetifyyIcon(visible ? MeetifyyIcons.eyeOff : MeetifyyIcons.eye, size: 19, color: color)),
        ),
      ),
    );
  }
}

/// `.messageSlot` + `.message.messageError`: 5.6 px below, 12.48 px text with
/// a 14 px alert icon, fading in over 0.18 s.
/// `.messageHint`: muted, in the reserved line.
class _FieldHint extends StatelessWidget {
  const _FieldHint({required this.message, required this.color});

  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 5.6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 20.8),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text(message, style: MeetifyyFonts.interStyle(size: 12.48, height: 1.35, color: color)),
        ),
      ),
    );
  }
}

class _FieldError extends StatelessWidget {
  const _FieldError({required this.message, required this.color, required this.reserve});

  final String message;
  final Color color;

  /// Holds the reserved line's 20.8 px under a shorter message.
  final bool reserve;

  @override
  Widget build(BuildContext context) {
    final style = MeetifyyFonts.interStyle(size: 12.48, height: 1.35, color: color);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 180),
      curve: Motion.ease,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 2 * (1 - t)), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 5.6),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: reserve ? 20.8 : 0),
          child: Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 14, color: color),
                ),
                const SizedBox(width: 5.6),
                Expanded(child: Text(message, style: style)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AvailabilityIcon extends StatelessWidget {
  const _AvailabilityIcon({required this.status, required this.palette});

  final AvailabilityStatus status;
  final AuthPalette palette;

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      AvailabilityStatus.checking => const MeetifyySpinner(
          size: 16,
          color: AuthPalette.brand,
          semanticLabel: 'Checking availability',
        ),
      AvailabilityStatus.available => const MeetifyyIcon(
          MeetifyyIcons.check,
          size: 16,
          color: AuthPalette.success,
        ),
      AvailabilityStatus.rejected || AvailabilityStatus.invalid => MeetifyyIcon(
          MeetifyyIcons.x,
          size: 16,
          color: palette.messageError,
        ),
      AvailabilityStatus.error => MeetifyyIcon(
          MeetifyyIcons.alertCircle,
          size: 16,
          color: palette.messageError,
        ),
    };
  }
}
