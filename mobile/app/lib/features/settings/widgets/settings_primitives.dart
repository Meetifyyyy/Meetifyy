import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/app_select.dart';

/// Shared visual primitives matching `SettingsRoute.module.css` & `typography.css`:
/// - Sentence-case `.type-label` section & input labels (never uppercased)
/// - 6px phone card margins, 12px row gutter, full-width 1px dividers
/// - 40×40 liquid-glass circular back button (`GlassSurface(shape: GlassShape.circle)`)
/// - 50px liquid-glass primary submit pills (`GlassSurface(tone: GlassTone.primary)`)
/// - 48px filled rounded input boxes (`#F4F5F7` light / `#343437` dark)
/// - Lightweight allowlisted HTML renderer (`SimpleHtmlText`) preserving links,
///   bold, italic, and ordered/unordered lists.

const double settingsCardMargin = 6;
const double settingsGutter = 12;

/// Liquid-glass circular back button matching Capacitor `glass-btn circle` and
/// Flutter's `NotificationsScreen`.
class SettingsGlassBackButton extends StatelessWidget {
  const SettingsGlassBackButton({
    super.key,
    required this.onTap,
  });

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Go back',
      pressedScale: 0.94,
      pressedOpacity: 1,
      child: SizedBox.square(
        dimension: 40,
        child: GlassSurface(
          shape: GlassShape.circle,
          child: Center(
            child: MeetifyyIcon(
              MeetifyyIcons.chevronLeft,
              size: 20,
              color: colors.textMain,
            ),
          ),
        ),
      ),
    );
  }
}

/// Sentence-case `.type-label` section label (never uppercased).
class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(
    this.text, {
    super.key,
    this.topPadding = 16,
  });

  final String text;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(settingsGutter + 4, topPadding, settingsGutter + 4, 8),
      child: Text(
        text,
        style: MeetifyyFonts.interStyle(
          size: TypeScale.sizeSm,
          weight: TypeScale.medium,
          height: TypeScale.leadingSnug,
          color: colors.textMuted,
        ),
      ),
    );
  }
}

class SettingsCardGroup extends StatelessWidget {
  const SettingsCardGroup({
    super.key,
    required this.children,
    this.margin,
    this.padding,
    this.borderColor,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: margin ?? const EdgeInsets.fromLTRB(settingsCardMargin, 0, settingsCardMargin, 10),
      padding: padding,
      decoration: BoxDecoration(
        color: colors.isDark ? colors.bgAlt : colors.bgWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? colors.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

/// Full-width 1px hairline divider inside Settings cards (`SettingsRoute.module.css`).
class SettingsRowDivider extends StatelessWidget {
  const SettingsRowDivider({super.key, this.inset = false});

  final bool inset;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 1,
      margin: inset
          ? const EdgeInsets.only(left: settingsGutter + 48)
          : EdgeInsets.zero,
      color: colors.isDark
          ? const Color.fromRGBO(255, 255, 255, 0.08)
          : const Color.fromRGBO(15, 23, 42, 0.08),
    );
  }
}

class SettingsListRow extends StatelessWidget {
  const SettingsListRow({
    super.key,
    this.icon,
    required this.label,
    this.description,
    this.trailing,
    this.onTap,
    this.showChevron = false,
    this.danger = false,
    this.showActionDot = false,
    this.disabled = false,
  });

  final IconPathData? icon;
  final String label;
  final String? description;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final bool danger;
  final bool showActionDot;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final effectiveDisabled = disabled || onTap == null;
    final iconBg = danger
        ? colors.danger.withValues(alpha: 0.1)
        : colors.bgSoft;
    final iconFg = danger
        ? colors.danger
        : (effectiveDisabled ? colors.textLight : colors.textMain);
    final labelColor = danger
        ? colors.danger
        : (effectiveDisabled ? colors.textLight : colors.textMain);

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(icon!, size: 18, color: iconFg),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 14.7,
                          weight: TypeScale.medium,
                          color: labelColor,
                        ),
                      ),
                    ),
                    if (showActionDot) ...[
                      const SizedBox(width: 6),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors.primaryInk,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
                if (description != null && description!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    description!,
                    style: MeetifyyFonts.interStyle(
                      size: 12.2,
                      height: 1.35,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ] else if (showChevron && !effectiveDisabled) ...[
            const SizedBox(width: 8),
            MeetifyyIcon(
              MeetifyyIcons.chevronRight,
              size: 18,
              color: colors.textLight,
            ),
          ],
        ],
      ),
    );

    if (effectiveDisabled) {
      return Opacity(opacity: disabled ? 0.65 : 1, child: content);
    }
    return Pressable(
      onTap: onTap,
      child: content,
    );
  }
}

/// iOS-style animated switch (`44×24`, primary when on, matching `.toggle`).
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final active = enabled && onChanged != null;
    final trackColor = value
        ? colors.primary
        : (colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.16)
            : colors.borderDark.withValues(alpha: 0.45));

    return Semantics(
      toggled: value,
      enabled: active,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? () => onChanged!(!value) : null,
        child: Opacity(
          opacity: active ? 1.0 : 0.45,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: 44,
            height: 24,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: trackColor,
              borderRadius: BorderRadius.circular(999),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFFFFF),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    super.key,
    required this.label,
    required this.description,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.leftIndent = 0,
  });

  final String label;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final double leftIndent;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled && onChanged != null ? () => onChanged!(!value) : null,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          settingsGutter + leftIndent,
          12,
          settingsGutter,
          12,
        ),
        child: Row(
          children: [
            Expanded(child: _SettingText(label: label, description: description)),
            const SizedBox(width: 14),
            SettingsSwitch(
              value: value,
              onChanged: onChanged,
              enabled: enabled,
              semanticLabel: label,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingText extends StatelessWidget {
  const _SettingText({required this.label, required this.description});

  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: 14.5,
            weight: TypeScale.medium,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          description,
          style: MeetifyyFonts.interStyle(
            size: 12.5,
            height: 1.35,
            color: colors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// A setting with a choice instead of a switch. The choice sits beside the
/// text, and under it where the two do not fit (a narrow screen, large text).
class SettingsChoiceRow extends StatelessWidget {
  const SettingsChoiceRow({
    super.key,
    required this.label,
    required this.description,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String description;
  final String value;
  final List<AppSelectOption> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = _SettingText(label: label, description: description);
    final select = AppSelect(
      value: value,
      options: options,
      onChanged: onChanged,
      placeholder: '',
      semanticLabel: label,
      searchable: false,
      style: AppSelectStyle.standard(context.colors).compact(context.colors),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          final scaled = MediaQuery.textScalerOf(context).scale(100) / 100;
          if (box.maxWidth < 296 * scaled) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [text, const SizedBox(height: 8), select],
            );
          }
          return Row(
            children: [
              Expanded(child: text),
              const SizedBox(width: 12),
              SizedBox(width: 160 * scaled, child: select),
            ],
          );
        },
      ),
    );
  }
}

/// Liquid-glass primary pill submit button (`GlassSurface(tone: GlassTone.primary)`).
class SettingsPrimaryButton extends StatelessWidget {
  const SettingsPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.margin,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final enabled = !loading && onPressed != null;
    return Padding(
      padding: margin ?? const EdgeInsets.fromLTRB(settingsCardMargin, 4, settingsCardMargin, 12),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.5,
        child: Pressable(
          onTap: enabled ? onPressed : null,
          enabled: enabled,
          pressedScale: 0.985,
          child: SizedBox(
            height: 50,
            width: double.infinity,
            child: GlassSurface(
              tone: GlassTone.primary,
              shape: GlassShape.pill,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (loading) ...[
                      const MeetifyySpinner(size: 16, color: Color(0xFFFFFFFF)),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 15,
                          weight: TypeScale.semibold,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Filled rounded text input row matching `SettingsRoute.module.css`
/// (`48px` height, `12px` radius, `#F4F5F7` light / `#343437` dark, sentence-case `.type-label`).
class SettingsTextFieldRow extends StatefulWidget {
  const SettingsTextFieldRow({
    super.key,
    required this.label,
    required this.controller,
    this.placeholder,
    this.enabled = true,
    this.obscureText = false,
    this.maxLength,
    this.maxLines = 1,
    this.keyboardType = TextInputType.text,
    this.error,
    this.trailing,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? placeholder;
  final bool enabled;
  final bool obscureText;
  final int? maxLength;
  final int maxLines;
  final TextInputType keyboardType;
  final String? error;
  final Widget? trailing;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<SettingsTextFieldRow> createState() => _SettingsTextFieldRowState();
}

class _SettingsTextFieldRowState extends State<SettingsTextFieldRow> {
  final FocusNode _focus = FocusNode();
  final GlobalKey<EditableTextState> _editableKey = GlobalKey<EditableTextState>();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.label,
            style: MeetifyyFonts.interStyle(
              size: TypeScale.sizeSm,
              weight: TypeScale.medium,
              height: TypeScale.leadingSnug,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 7),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.enabled
                ? () {
                    final editable = _editableKey.currentState;
                    if (editable != null) {
                      editable.requestKeyboard();
                    } else {
                      _focus.requestFocus();
                    }
                  }
                : null,
            child: ListenableBuilder(
              listenable: Listenable.merge([widget.controller, _focus]),
              builder: (context, _) {
                final focused = _focus.hasFocus;
                final fillColor = !widget.enabled
                    ? (colors.isDark
                        ? const Color.fromRGBO(255, 255, 255, 0.04)
                        : const Color(0xFFF1F5F9))
                    : (focused
                        ? (colors.isDark ? colors.bgAlt : colors.bgWhite)
                        : (colors.isDark ? const Color(0xFF343437) : const Color(0xFFF4F5F7)));
                final borderColor = widget.error != null
                    ? colors.danger
                    : (focused
                        ? colors.primaryInk
                        : (colors.isDark
                            ? const Color.fromRGBO(255, 255, 255, 0.08)
                            : const Color.fromRGBO(15, 23, 42, 0.08)));

                return Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: fillColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: borderColor,
                      width: (focused || widget.error != null) ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            if (widget.controller.text.isEmpty && widget.placeholder != null)
                              IgnorePointer(
                                child: Text(
                                  widget.placeholder!,
                                  style: MeetifyyFonts.interStyle(
                                    size: 15,
                                    color: colors.textLight,
                                  ),
                                ),
                              ),
                            EditableText(
                              key: _editableKey,
                              controller: widget.controller,
                              focusNode: _focus,
                              readOnly: !widget.enabled,
                              obscureText: widget.obscureText,
                              obscuringCharacter: '•',
                              maxLines: widget.obscureText ? 1 : widget.maxLines,
                              keyboardType: widget.keyboardType,
                              style: MeetifyyFonts.interStyle(
                                size: 15,
                                color: widget.enabled ? colors.textMain : colors.textLight,
                              ),
                              cursorColor: colors.primaryInk,
                              backgroundCursorColor: colors.textLight,
                              selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                              selectionControls: materialTextSelectionHandleControls,
                              contextMenuBuilder: (ctx, state) =>
                                  AdaptiveTextSelectionToolbar.editableText(
                                editableTextState: state,
                              ),
                              onChanged: (value) {
                                var next = value;
                                if (widget.maxLength != null && next.length > widget.maxLength!) {
                                  next = next.substring(0, widget.maxLength!);
                                  widget.controller.value = TextEditingValue(
                                    text: next,
                                    selection: TextSelection.collapsed(offset: next.length),
                                  );
                                }
                                widget.onChanged?.call(next);
                              },
                              onSubmitted: widget.onSubmitted,
                            ),
                          ],
                        ),
                      ),
                      if (widget.trailing != null) ...[
                        const SizedBox(width: 8),
                        widget.trailing!,
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          if (widget.error != null) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 13, color: colors.danger),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    widget.error!,
                    style: MeetifyyFonts.interStyle(
                      size: 12.5,
                      height: 1.35,
                      color: colors.danger,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Rounded skeleton bar used while Settings panels fetch data.
class SettingsSkeletonBox extends StatelessWidget {
  const SettingsSkeletonBox({
    super.key,
    required this.height,
    this.width,
    this.radius = 12,
  });

  final double height;
  final double? width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.08)
            : colors.bgSoft,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Lightweight allowlisted HTML renderer (`SafeHtml.jsx` parity) for Help FAQ
/// answers and Support admin replies: preserves `<a href>`, `<strong>`/`<b>`,
/// `<em>`/`<i>`, `<ol>` numbered steps, `<ul>` bullets, and `<p>`/`<br>` breaks.
class SimpleHtmlText extends StatefulWidget {
  const SimpleHtmlText({
    super.key,
    required this.html,
    required this.style,
    required this.linkColor,
    this.onTapLink,
  });

  final String html;
  final TextStyle style;
  final Color linkColor;
  final FutureOr<void> Function(String href)? onTapLink;

  @override
  State<SimpleHtmlText> createState() => _SimpleHtmlTextState();
}

class _SimpleHtmlTextState extends State<SimpleHtmlText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final rec in _recognizers) {
      rec.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final rec in _recognizers) {
      rec.dispose();
    }
    _recognizers.clear();

    final spans = _parseHtml(widget.html);
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }

  List<InlineSpan> _parseHtml(String raw) {
    // Normalize block boundaries & ordered/unordered lists before inline tokenization.
    var text = raw.replaceAll('\r\n', '\n');
    // Convert <ol>...</ol> items to numbered lines
    text = text.replaceAllMapped(
      RegExp(r'<ol[^>]*>(.*?)</ol>', caseSensitive: false, dotAll: true),
      (m) {
        var idx = 0;
        final inner = (m.group(1) ?? '').replaceAllMapped(
          RegExp(r'<li[^>]*>(.*?)</li>', caseSensitive: false, dotAll: true),
          (li) {
            idx++;
            return '$idx. ${(li.group(1) ?? '').trim()}\n';
          },
        );
        return '\n$inner\n';
      },
    );
    text = text.replaceAllMapped(
      RegExp(r'<ul[^>]*>(.*?)</ul>', caseSensitive: false, dotAll: true),
      (m) {
        final inner = (m.group(1) ?? '').replaceAllMapped(
          RegExp(r'<li[^>]*>(.*?)</li>', caseSensitive: false, dotAll: true),
          (li) => '• ${(li.group(1) ?? '').trim()}\n',
        );
        return '\n$inner\n';
      },
    );
    text = text
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<p[^>]*>', caseSensitive: false), '')
        .replaceAll(RegExp(r'</div\s*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<div[^>]*>', caseSensitive: false), '');

    final tokenRe = RegExp(
      r'<(/?)(a|strong|b|em|i)\b([^>]*)>|<[^>]+>',
      caseSensitive: false,
    );
    final hrefRe = RegExp(r'''href\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false);

    final spans = <InlineSpan>[];
    var cursor = 0;
    var boldDepth = 0;
    var italicDepth = 0;
    String? activeHref;

    void pushText(String slice) {
      final decoded = _decodeEntities(slice);
      if (decoded.isEmpty) return;
      var style = widget.style;
      if (boldDepth > 0) style = style.copyWith(fontWeight: FontWeight.w600);
      if (italicDepth > 0) style = style.copyWith(fontStyle: FontStyle.italic);
      final href = activeHref;
      if (href != null && href.isNotEmpty) {
        final rec = TapGestureRecognizer()
          ..onTap = () {
            final handler = widget.onTapLink;
            if (handler != null) {
              unawaited(Future.sync(() => handler(href)));
            }
          };
        _recognizers.add(rec);
        spans.add(
          TextSpan(
            text: decoded,
            recognizer: rec,
            style: style.copyWith(
              color: widget.linkColor,
              fontWeight: TypeScale.semibold,
              decoration: TextDecoration.underline,
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: decoded, style: style));
      }
    }

    final trimmed = text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    for (final match in tokenRe.allMatches(trimmed)) {
      if (match.start > cursor) {
        pushText(trimmed.substring(cursor, match.start));
      }
      final closing = match.group(1) == '/';
      final tag = match.group(2)?.toLowerCase();
      final attrs = match.group(3) ?? '';
      if (tag == 'strong' || tag == 'b') {
        boldDepth = closing ? (boldDepth > 0 ? boldDepth - 1 : 0) : boldDepth + 1;
      } else if (tag == 'em' || tag == 'i') {
        italicDepth = closing ? (italicDepth > 0 ? italicDepth - 1 : 0) : italicDepth + 1;
      } else if (tag == 'a') {
        if (closing) {
          activeHref = null;
        } else {
          final hrefMatch = hrefRe.firstMatch(attrs);
          final candidate = (hrefMatch?.group(1) ?? hrefMatch?.group(2) ?? '').trim();
          if (candidate.startsWith('https://') ||
              candidate.startsWith('http://') ||
              candidate.startsWith('mailto:') ||
              candidate.startsWith('tel:') ||
              candidate.startsWith('/')) {
            activeHref = candidate;
          }
        }
      }
      cursor = match.end;
    }
    if (cursor < trimmed.length) {
      pushText(trimmed.substring(cursor));
    }
    return spans;
  }

  String _decodeEntities(String input) => input
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&rsquo;', '’')
      .replaceAll('&lsquo;', '‘')
      .replaceAll('&mdash;', '—')
      .replaceAll('&ndash;', '–');
}
