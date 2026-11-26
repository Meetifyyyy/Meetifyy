import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// The primary sign-in action (AuthButton.jsx): a 52 px brand pill, 15.36 px
/// bold white label with an optional trailing icon. Disabled it sits at half
/// opacity; loading, the label slides up and out while a spinner rises in
/// (0.32 s ease-out-quint, fades 0.2 s), and the button stays fully opaque.
class AuthButton extends StatefulWidget {
  const AuthButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.loadingLabel = 'Loading',
    this.raised = true,
    this.backgroundColor,
    this.foregroundColor,
    this.puckColor,
    this.puckIconColor,
    this.height = 52,
  });

  final String label;
  final IconPathData? icon;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final bool loading;

  /// Read by screen readers while loading ("Logging in...").
  final String loadingLabel;

  /// The violet lift under an enabled button (`.button`). Log in has none
  /// until it is busy (`.loginMain`); a busy button always keeps it.
  final bool raised;

  /// Optional custom pill background (e.g. Opening Screen dark/ivory pill).
  final Color? backgroundColor;

  /// Optional custom label/spinner foreground color.
  final Color? foregroundColor;

  /// When provided, renders the trailing [icon] inside a circular accent puck
  /// matching the Opening Screen CTA button!
  final Color? puckColor;
  final Color? puckIconColor;
  final double height;

  @override
  State<AuthButton> createState() => _AuthButtonState();
}

class _AuthButtonState extends State<AuthButton> with SingleTickerProviderStateMixin {
  static const _easeOutQuint = Cubic(0.22, 1, 0.36, 1);
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    if (widget.loading) _spin.repeat();
  }

  @override
  void didUpdateWidget(AuthButton old) {
    super.didUpdateWidget(old);
    if (widget.loading && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!widget.loading && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null && !widget.loading;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final slide = reduce ? Duration.zero : const Duration(milliseconds: 320);
    final fade = reduce ? Duration.zero : const Duration(milliseconds: 200);
    final fg = widget.foregroundColor ?? const Color(0xFFFFFFFF);
    final bg = widget.backgroundColor ?? AuthPalette.brand;
    final puck = widget.puckColor;
    final puckSize = widget.height - 10.0;
    final padding = puck != null && widget.icon != null
        ? EdgeInsets.only(left: puckSize + 13, right: 5)
        : const EdgeInsets.symmetric(horizontal: 24);
    final label = MeetifyyFonts.interStyle(
      size: puck != null ? 16.5 : 15.36,
      weight: FontWeight.w700,
      letterSpacingEm: puck != null ? -0.01 : 0.005,
      color: fg,
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.loading ? widget.loadingLabel : widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: enabled ? widget.onPressed : null,
        child: Opacity(
          // :disabled 0.5, except while busy (aria-busy keeps it at 1).
          opacity: widget.onPressed == null && !widget.loading ? 0.5 : 1,
          child: Transform.translate(
            offset: Offset(0, _pressed ? 1 : 0),
            child: Container(
              height: widget.height,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(Radii.full),
                boxShadow: widget.loading || (widget.raised && widget.onPressed != null) ? AuthPalette.buttonShadow : const [],
              ),
              clipBehavior: Clip.antiAlias,
              padding: padding,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedSlide(
                    offset: Offset(0, widget.loading ? -1 : 0),
                    duration: slide,
                    curve: _easeOutQuint,
                    child: AnimatedOpacity(
                      opacity: widget.loading ? 0 : 1,
                      duration: fade,
                      curve: Motion.ease,
                      child: puck != null && widget.icon != null
                          ? Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.label,
                                    textAlign: TextAlign.center,
                                    style: label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  width: puckSize,
                                  height: puckSize,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: puck,
                                  ),
                                  alignment: Alignment.center,
                                  child: MeetifyyIcon(
                                    widget.icon!,
                                    size: 18,
                                    color: widget.puckIconColor ?? const Color(0xFF0E1D11),
                                  ),
                                ),
                              ],
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(child: Text(widget.label, style: label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                if (widget.icon != null) ...[
                                  const SizedBox(width: 8),
                                  MeetifyyIcon(widget.icon!, size: 18, color: fg),
                                ],
                              ],
                            ),
                    ),
                  ),
                  AnimatedSlide(
                    offset: Offset(0, widget.loading ? 0 : widget.height / 20),
                    duration: slide,
                    curve: _easeOutQuint,
                    child: AnimatedOpacity(
                      opacity: widget.loading ? 1 : 0,
                      duration: fade,
                      curve: Motion.ease,
                      // Centred on the button, not on the padded label box
                      // (with the puck that box sits right of centre).
                      child: Transform.translate(
                        offset: Offset((padding.right - padding.left) / 2, 0),
                        child: RotationTransition(
                          turns: _spin,
                          child: MeetifyyIcon(MeetifyyIcons.loader2, size: 20, color: fg),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
