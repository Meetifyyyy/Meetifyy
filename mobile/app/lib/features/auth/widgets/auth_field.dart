import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// A sign-in text field (AuthField.jsx / PasswordField.jsx with
/// authKit.module.css): 52 px, radius 12, the auth fill with a 1 px border;
/// focused it turns to the page colour with a brand border and a 1.5 px ring;
/// invalid it tints red. The label is the placeholder and the screen-reader
/// name. An error shows under the field with an alert icon.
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
    this.autofillHints = const [],
    this.inputFormatters = const [],
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? error;
  final bool obscure;
  final TextInputType keyboardType;
  final TextInputAction textInputAction;
  final Iterable<String> autofillHints;
  final List<TextInputFormatter> inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  FocusNode? _ownFocus;
  bool _visible = false;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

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
    final palette = AuthPalette.of(context.colors);
    final focused = _focus.hasFocus;
    final invalid = widget.error != null;
    final masked = widget.obscure && !_visible;
    final empty = widget.controller.text.isEmpty;

    final text = MeetifyyFonts.interStyle(size: 16, color: palette.text);
    // input[type=password]: 1.1rem with 0.1em tracking; its placeholder stays 1rem.
    final maskedText = MeetifyyFonts.interStyle(size: 17.6, letterSpacingEm: 0.1, height: 1, color: palette.text);
    final placeholder = MeetifyyFonts.interStyle(size: 16, color: palette.placeholder);

    final Color fill;
    final Color border;
    final List<BoxShadow> ring;
    if (invalid) {
      fill = AuthPalette.invalidFill;
      border = AuthPalette.danger;
      ring = focused ? [cssShadow(0, 0, 0, AuthPalette.invalidRing, spread: 1.5)] : const [];
    } else if (focused) {
      fill = palette.fieldFocused;
      border = AuthPalette.brand;
      ring = [cssShadow(0, 0, 0, palette.focusRing, spread: 1.5)];
    } else {
      fill = palette.field;
      border = palette.fieldBorder;
      ring = const [];
    }

    final editable = EditableText(
      controller: widget.controller,
      focusNode: _focus,
      readOnly: !widget.enabled,
      style: masked ? maskedText : text,
      cursorColor: palette.text,
      backgroundCursorColor: palette.placeholder,
      selectionColor: AuthPalette.brand.withValues(alpha: 0.28),
      selectionControls: materialTextSelectionHandleControls,
      contextMenuBuilder: (context, state) => AdaptiveTextSelectionToolbar.editableText(editableTextState: state),
      obscureText: masked,
      obscuringCharacter: '•',
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: widget.obscure ? TextInputType.visiblePassword : widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      inputFormatters: widget.inputFormatters,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      maxLines: 1,
      cursorWidth: 1.5,
      textCapitalization: TextCapitalization.none,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          textField: true,
          label: widget.label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _focus.requestFocus(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Motion.ease,
              height: 52,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: border),
                boxShadow: ring,
              ),
              padding: EdgeInsets.only(left: 16.8, right: widget.obscure ? 42.4 : 16.8),
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  if (empty) IgnorePointer(child: ExcludeSemantics(child: Text(widget.label, style: placeholder, maxLines: 1))),
                  editable,
                  if (widget.obscure)
                    Positioned(
                      right: 10.4 - 42.4,
                      top: 0,
                      bottom: 0,
                      child: Center(child: _EyeToggle(visible: _visible, color: palette.eye, onToggle: _toggle)),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (invalid) _FieldError(message: widget.error!, color: palette.messageError),
      ],
    );
  }

  /// Shows or hides the password, keeping the caret where it was
  /// (PasswordToggle.jsx restores the selection).
  void _toggle() {
    final selection = widget.controller.selection;
    setState(() => _visible = !_visible);
    widget.controller.selection = selection;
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
          dimension: 32,
          child: Center(child: MeetifyyIcon(visible ? MeetifyyIcons.eyeOff : MeetifyyIcons.eye, size: 18, color: color)),
        ),
      ),
    );
  }
}

/// `.messageSlot` + `.message.messageError`: 5.6 px below, 12.48 px text with
/// a 14 px alert icon, fading in over 0.18 s.
class _FieldError extends StatelessWidget {
  const _FieldError({required this.message, required this.color});

  final String message;
  final Color color;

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
    );
  }
}
