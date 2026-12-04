import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

enum AppSelectPlacement { auto, top, bottom }

@immutable
class AppSelectOption {
  const AppSelectOption({required this.value, required this.label});

  final String value;
  final String label;
}

@immutable
class AppSelectStyle {
  const AppSelectStyle({
    required this.fill,
    required this.fillPressed,
    required this.border,
    required this.focusedBorder,
    required this.invalidFill,
    required this.invalidBorder,
    required this.text,
    required this.placeholder,
    required this.menuBg,
    required this.menuBorder,
    required this.rowActive,
    required this.searchBg,
    required this.focusRing,
    required this.invalidRing,
    required this.errorText,
    required this.accent,
    this.focusedFill,
    this.height = 52,
    this.fontSize = 16,
    this.borderRadius = Radii.md,
    this.borderless = false,
    this.plain = false,
  });

  factory AppSelectStyle.standard(MeetifyyColors colors) {
    final isDark = colors.isDark;
    return AppSelectStyle(
      fill: colors.bgSoft,
      fillPressed: colors.bgAlt,
      border: colors.border,
      focusedBorder: colors.primaryInk,
      invalidFill: colors.bgSoft,
      invalidBorder: colors.danger,
      text: colors.textMain,
      placeholder: colors.textLight,
      menuBg: isDark ? const Color(0xFF1F1E26) : colors.bgWhite,
      menuBorder: colors.border,
      rowActive: isDark ? const Color(0xFF383646) : const Color(0xFFE4E5EA),
      searchBg: isDark ? const Color(0xFF2C2A37) : const Color(0xFFF1F2F5),
      focusRing: colors.primaryInk.withValues(alpha: 0.35),
      invalidRing: AuthFillDefaults.invalidRing,
      errorText: colors.danger,
      accent: colors.primaryInk,
    );
  }

  /// The same field without outlines, small enough to sit beside its label in
  /// a row.
  AppSelectStyle compact(MeetifyyColors colors) => AppSelectStyle(
        // A step lighter than the dark card, which has the standard fill.
        fill: colors.isDark ? const Color(0xFF343437) : fill,
        fillPressed: fillPressed,
        border: const Color(0x00000000),
        focusedBorder: focusedBorder,
        invalidFill: invalidFill,
        invalidBorder: invalidBorder,
        text: text,
        placeholder: placeholder,
        menuBg: menuBg,
        menuBorder: const Color(0x00000000),
        rowActive: rowActive,
        searchBg: searchBg,
        focusRing: focusRing,
        invalidRing: invalidRing,
        errorText: errorText,
        accent: accent,
        focusedFill: focusedFill,
        borderRadius: borderRadius,
        borderless: borderless,
        height: 44,
        fontSize: 14,
        plain: true,
      );

  final Color fill;
  final Color fillPressed;
  final Color border;
  final Color focusedBorder;
  final Color invalidFill;
  final Color invalidBorder;
  final Color text;
  final Color placeholder;
  final Color menuBg;
  final Color menuBorder;
  final Color rowActive;
  final Color searchBg;
  final Color focusRing;
  final Color invalidRing;
  final Color errorText;
  final Color accent;
  final Color? focusedFill;
  final double height;
  final double fontSize;
  final double borderRadius;
  final bool borderless;

  /// No outline on the box or its menu, open or closed; only a ring for
  /// someone moving by keyboard.
  final bool plain;
}

abstract final class AuthFillDefaults {
  static final invalidFill = rgba(239, 68, 68, 0.07);
  static final invalidRing = rgba(239, 68, 68, 0.6);
}

/// Damerau-Levenshtein distance matching `CustomSelect.jsx`.
int damerauLevenshtein(String s1, String s2) {
  final len1 = s1.length;
  final len2 = s2.length;
  if (len1 == 0) return len2;
  if (len2 == 0) return len1;
  final matrix = List.generate(len1 + 1, (_) => List<int>.filled(len2 + 1, 0));
  for (var i = 0; i <= len1; i++) {
    matrix[i][0] = i;
  }
  for (var j = 0; j <= len2; j++) {
    matrix[0][j] = j;
  }
  for (var i = 1; i <= len1; i++) {
    for (var j = 1; j <= len2; j++) {
      final cost = s1.codeUnitAt(i - 1) == s2.codeUnitAt(j - 1) ? 0 : 1;
      var best = math.min(
        math.min(matrix[i - 1][j] + 1, matrix[i][j - 1] + 1),
        matrix[i - 1][j - 1] + cost,
      );
      if (i > 1 &&
          j > 1 &&
          s1.codeUnitAt(i - 1) == s2.codeUnitAt(j - 2) &&
          s1.codeUnitAt(i - 2) == s2.codeUnitAt(j - 1)) {
        best = math.min(best, matrix[i - 2][j - 2] + cost);
      }
      matrix[i][j] = best;
    }
  }
  return matrix[len1][len2];
}

List<AppSelectOption> filterSelectOptions(List<AppSelectOption> options, String rawQuery) {
  final query = rawQuery.trim().toLowerCase();
  if (query.isEmpty) return options;
  final qNorm = query.replaceAll('.', '');
  return [
    for (final opt in options)
      if (_matchesOption(opt.label.toLowerCase(), query, qNorm)) opt,
  ];
}

bool _matchesOption(String label, String query, String qNorm) {
  final lNorm = label.replaceAll('.', '');
  if (label.contains(query) || lNorm.contains(qNorm)) return true;
  if (qNorm.length >= 4) {
    final words = lNorm.split(RegExp(r'[\s/\-()]+')).where((w) => w.isNotEmpty);
    for (final word in words) {
      if ((word.length - qNorm.length).abs() <= 2 && damerauLevenshtein(word, qNorm) <= 2) {
        return true;
      }
    }
    if (lNorm.length >= qNorm.length && damerauLevenshtein(lNorm, qNorm) <= 2) {
      return true;
    }
  }
  return false;
}

/// Anchored, searchable dropdown selector (`CustomSelect.jsx`).
class AppSelect extends StatefulWidget {
  const AppSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.placeholder,
    this.label,
    this.error,
    this.reserveMessage = false,
    this.enabled = true,
    this.searchable,
    this.placement = AppSelectPlacement.auto,
    this.style,
    this.semanticLabel,
    this.minMenuWidth = 140,
  });

  final String value;
  final List<AppSelectOption> options;
  final ValueChanged<String> onChanged;
  final String placeholder;
  final String? label;
  final String? error;
  final bool reserveMessage;
  final bool enabled;
  final bool? searchable;
  final AppSelectPlacement placement;
  final AppSelectStyle? style;
  final String? semanticLabel;
  final double minMenuWidth;

  @override
  State<AppSelect> createState() => _AppSelectState();
}

/// Whether the last input was a key press, not a touch.
bool get _usingKeyboard =>
    FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

class _AppSelectState extends State<AppSelect> with SingleTickerProviderStateMixin {
  final LayerLink _link = LayerLink();
  final GlobalKey _triggerKey = GlobalKey();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );
  OverlayEntry? _entry;
  LocalHistoryEntry? _historyEntry;
  bool _open = false;

  /// The trigger, for someone using a keyboard.
  final FocusNode _triggerFocus = FocusNode(debugLabel: 'AppSelect');
  bool _keyFocused = false;

  bool get _isSearchable => widget.searchable ?? widget.options.length > 6;

  @override
  void didUpdateWidget(AppSelect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _open) {
      unawaited(_closeMenu());
    }
    if (_entry != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _entry?.markNeedsBuild();
      });
    }
  }

  @override
  void deactivate() {
    _detachHistory();
    super.deactivate();
  }

  @override
  void dispose() {
    _detachHistory();
    _removeOverlayImmediate();
    _triggerFocus.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _detachHistory() {
    final entry = _historyEntry;
    _historyEntry = null;
    entry?.remove();
  }

  void _removeOverlayImmediate() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
    _open = false;
  }

  Future<void> _closeMenu({bool fromHistory = false}) async {
    if (!_open && _entry == null) return;
    _open = false;
    if (!fromHistory) _detachHistory();
    if (mounted) setState(() {});
    if (mounted && _usingKeyboard) _triggerFocus.requestFocus();
    final reduce = mounted ? (MediaQuery.maybeDisableAnimationsOf(context) ?? false) : true;
    if (!reduce && _entry != null) {
      await _anim.reverse();
    }
    _removeOverlayImmediate();
  }

  void _openMenu() {
    if (!widget.enabled || _open) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final overlay = Overlay.of(context, rootOverlay: true);
    final renderBox = _triggerKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final origin = renderBox.localToGlobal(Offset.zero);
    final triggerSize = renderBox.size;
    final media = MediaQuery.of(context);
    final screen = media.size;
    final bottomReserved = math.max(media.padding.bottom, media.viewInsets.bottom) + 12;
    final topReserved = media.padding.top + 12;
    final spaceBelow = math.max(0.0, screen.height - bottomReserved - (origin.dy + triggerSize.height + 6));
    final spaceAbove = math.max(0.0, origin.dy - 6 - topReserved);

    final openUpward = switch (widget.placement) {
      AppSelectPlacement.top => spaceAbove >= 140 || spaceAbove > spaceBelow,
      AppSelectPlacement.bottom => spaceBelow < 140 && spaceAbove > spaceBelow,
      AppSelectPlacement.auto => spaceBelow < 220 && spaceAbove > spaceBelow,
    };

    final maxHeight = math.min(
      260.0,
      math.max(120.0, openUpward ? spaceAbove : spaceBelow),
    );
    final menuWidth = math.min(
      screen.width - 24,
      math.max(triggerSize.width, widget.minMenuWidth),
    );

    // Keep the menu inside the horizontal viewport even for narrow 3-column fields.
    var dx = 0.0;
    if (origin.dx + menuWidth > screen.width - 12) {
      dx = (screen.width - 12) - (origin.dx + menuWidth);
    }
    if (origin.dx + dx < 12) {
      dx = 12 - origin.dx;
    }

    // The menu's place above the bottom of the screen, and the room over it.
    final menuTop = openUpward ? origin.dy - 6 - maxHeight : origin.dy + triggerSize.height + 6;
    final below = screen.height - menuTop - maxHeight;
    final above = math.max(0.0, menuTop - topReserved);

    _open = true;
    setState(() {});
    final modalRoute = ModalRoute.of(context);
    if (modalRoute != null) {
      late final LocalHistoryEntry historyEntry;
      historyEntry = LocalHistoryEntry(
        onRemove: () {
          if (_historyEntry == historyEntry) {
            _historyEntry = null;
            if (_open || _entry != null) {
              unawaited(_closeMenu(fromHistory: true));
            }
          }
        },
      );
      _historyEntry = historyEntry;
      modalRoute.addLocalHistoryEntry(historyEntry);
    }
    final colors = context.colors;
    final style = widget.style ?? AppSelectStyle.standard(colors);
    final reduce = MediaQuery.disableAnimationsOf(context);
    _anim.value = reduce ? 1.0 : 0.0;

    _entry = OverlayEntry(
      builder: (overlayContext) => _SelectOverlay(
        link: _link,
        triggerSize: triggerSize,
        menuWidth: menuWidth,
        dxOffset: dx,
        maxHeight: maxHeight,
        openUpward: openUpward,
        below: below,
        above: above,
        animation: _anim,
        style: style,
        options: widget.options,
        selectedValue: widget.value,
        searchable: _isSearchable,
        onSelect: (value) {
          widget.onChanged(value);
          unawaited(_closeMenu());
        },
        onDismiss: () => unawaited(_closeMenu()),
      ),
    );
    overlay.insert(_entry!);
    if (!reduce) {
      unawaited(_anim.forward());
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = widget.style ?? AppSelectStyle.standard(colors);
    final selected = widget.options.where((o) => o.value == widget.value).firstOrNull;
    final display = selected?.label ?? widget.placeholder;
    final isPlaceholder = selected == null;
    final invalid = widget.error != null;

    final Color fill;
    final Border? boxBorder;
    final List<BoxShadow> ring;
    if (style.borderless) {
      ring = const [];
      final active = _open || _keyFocused;
      // Always there, so the text never moves when it shows.
      boxBorder = Border.all(
        color: invalid
            ? style.invalidBorder
            : active
            ? style.focusedBorder
            : const Color(0x00000000),
        width: 1.5,
      );
      fill = active ? (style.focusedFill ?? colors.bgWhite) : (invalid ? style.invalidFill : style.fill);
    } else if (invalid) {
      fill = style.invalidFill;
      boxBorder = Border.all(color: style.invalidBorder);
      ring = _open ? [cssShadow(0, 0, 0, style.invalidRing, spread: 1.5)] : const [];
    } else if (_keyFocused || (_open && !style.plain)) {
      fill = style.focusedFill ?? colors.bgWhite;
      boxBorder = Border.all(color: style.focusedBorder);
      ring = [cssShadow(0, 0, 0, style.focusRing, spread: 1.5)];
    } else {
      fill = style.fill;
      boxBorder = Border.all(color: style.border);
      ring = const [];
    }

    final trigger = CompositedTransformTarget(
      link: _link,
      child: Semantics(
        button: true,
        enabled: widget.enabled,
        label: widget.semanticLabel ?? widget.label ?? widget.placeholder,
        value: selected?.label,
        child: FocusableActionDetector(
          enabled: widget.enabled,
          focusNode: _triggerFocus,
          onShowFocusHighlight: (shown) => setState(() => _keyFocused = shown),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) => _open ? unawaited(_closeMenu()) : _openMenu(),
            ),
          },
          child: GestureDetector(
          key: _triggerKey,
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? (_open ? () => unawaited(_closeMenu()) : _openMenu) : null,
          child: Opacity(
            opacity: widget.enabled ? 1 : 0.55,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Motion.ease,
              height: style.height,
              padding: const EdgeInsets.symmetric(horizontal: 13.6),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(style.borderRadius),
                border: boxBorder,
                boxShadow: ring,
              ),
              child: Row(
                children: [
                  Expanded(
                    // Already read out as the field's value.
                    child: ExcludeSemantics(
                      child: Text(
                        display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: style.fontSize,
                          color: isPlaceholder ? style.placeholder : style.text,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    curve: Motion.ease,
                    child: MeetifyyIcon(
                      MeetifyyIcons.chevronDown,
                      size: 16,
                      color: isPlaceholder ? style.placeholder : style.text,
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

    if (widget.label == null && !invalid && !widget.reserveMessage) {
      return trigger;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null) ...[
          Padding(
            padding: const EdgeInsets.only(left: 1.6, bottom: 6.4),
            child: Text(
              widget.label!,
              style: MeetifyyFonts.interStyle(
                size: 12.48,
                weight: FontWeight.w500,
                letterSpacingEm: 0.01,
                color: invalid ? style.errorText : colors.textMuted,
              ),
            ),
          ),
        ],
        trigger,
        if (invalid)
          Padding(
            padding: const EdgeInsets.only(top: 5.6, left: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 13, color: style.errorText),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.error!,
                    style: MeetifyyFonts.interStyle(
                      size: 12.8,
                      height: 1.35,
                      color: style.errorText,
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (widget.reserveMessage)
          const SizedBox(height: 5.6 + 20.8),
      ],
    );
  }
}

class _SelectOverlay extends StatefulWidget {
  const _SelectOverlay({
    required this.link,
    required this.triggerSize,
    required this.menuWidth,
    required this.dxOffset,
    required this.maxHeight,
    required this.openUpward,
    required this.below,
    required this.above,
    required this.animation,
    required this.style,
    required this.options,
    required this.selectedValue,
    required this.searchable,
    required this.onSelect,
    required this.onDismiss,
  });

  final LayerLink link;
  final Size triggerSize;
  final double menuWidth;
  final double dxOffset;
  final double maxHeight;
  final bool openUpward;
  final double below;
  final double above;
  final Animation<double> animation;
  final AppSelectStyle style;
  final List<AppSelectOption> options;
  final String selectedValue;
  final bool searchable;
  final ValueChanged<String> onSelect;
  final VoidCallback onDismiss;

  @override
  State<_SelectOverlay> createState() => _SelectOverlayState();
}

class _SelectOverlayState extends State<_SelectOverlay> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'AppSelect menu');

  /// The option the keyboard is on.
  String? _focused;
  final GlobalKey<EditableTextState> _searchEditableKey = GlobalKey<EditableTextState>();

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (mounted) setState(() {});
    });
    if (_usingKeyboard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scope.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.searchable
        ? filterSelectOptions(widget.options, _search.text)
        : widget.options;
    final curve = CurvedAnimation(
      parent: widget.animation,
      curve: const Cubic(0.2, 0.8, 0.2, 1),
    );
    final alignment = widget.openUpward ? Alignment.bottomCenter : Alignment.topCenter;

    final menu = AnimatedBuilder(
      animation: curve,
      builder: (context, child) {
        final t = curve.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.scale(
            alignment: alignment,
            scale: 0.98 + 0.02 * t,
            child: child,
          ),
        );
      },
      child: Container(
        width: widget.menuWidth,
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        decoration: BoxDecoration(
          color: widget.style.menuBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: widget.style.menuBorder),
          boxShadow: [
            cssShadow(
              0,
              widget.openUpward ? -12 : 12,
              28,
              const Color(0xFF0F172A).withValues(alpha: 0.16),
              spread: -8,
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.searchable) ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    _searchFocus.requestFocus();
                    _searchEditableKey.currentState?.requestKeyboard();
                  },
                  child: ListenableBuilder(
                    listenable: _searchFocus,
                    builder: (context, child) {
                      final active = widget.style.borderless && _searchFocus.hasFocus;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: active ? widget.style.focusedFill : widget.style.searchBg,
                          borderRadius: BorderRadius.circular(Radii.sm),
                          border: widget.style.borderless
                              ? Border.all(
                                  color: active ? widget.style.focusedBorder : const Color(0x00000000),
                                  width: 1.5,
                                )
                              : null,
                        ),
                        child: child,
                      );
                    },
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (_search.text.isEmpty)
                          IgnorePointer(
                            child: Text(
                              'Search...',
                              style: MeetifyyFonts.interStyle(
                                size: 15,
                                color: widget.style.placeholder,
                              ),
                            ),
                          ),
                        EditableText(
                          key: _searchEditableKey,
                          controller: _search,
                          focusNode: _searchFocus,
                          style: MeetifyyFonts.interStyle(
                            size: 16,
                            color: widget.style.text,
                          ),
                          cursorColor: widget.style.accent,
                          backgroundCursorColor: widget.style.placeholder,
                          maxLines: 1,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  child: Text(
                    'No matches found',
                    style: MeetifyyFonts.interStyle(
                      size: 14,
                      color: widget.style.placeholder,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final option = filtered[idx];
                      final active = option.value == widget.selectedValue;
                      return Semantics(
                        button: true,
                        selected: active,
                        child: FocusableActionDetector(
                        autofocus: !widget.searchable &&
                            _usingKeyboard &&
                            (active || (idx == 0 && widget.selectedValue.isEmpty)),
                        onShowFocusHighlight: (shown) => setState(
                          () => _focused = shown
                              ? option.value
                              : (_focused == option.value ? null : _focused),
                        ),
                        actions: {
                          ActivateIntent: CallbackAction<ActivateIntent>(
                            onInvoke: (_) => widget.onSelect(option.value),
                          ),
                          DismissIntent: CallbackAction<DismissIntent>(
                            onInvoke: (_) => widget.onDismiss(),
                          ),
                        },
                        child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => widget.onSelect(option.value),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: BoxDecoration(
                            color: active ? widget.style.rowActive : const Color(0x00000000),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          foregroundDecoration: _focused == option.value
                              ? BoxDecoration(
                                  border: Border.all(color: widget.style.focusedBorder),
                                  borderRadius: BorderRadius.circular(10),
                                )
                              : null,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  option.label,
                                  style: MeetifyyFonts.interStyle(
                                    size: 15,
                                    weight: active ? TypeScale.semibold : TypeScale.regular,
                                    color: widget.style.text,
                                  ),
                                ),
                              ),
                              if (active) ...[
                                const SizedBox(width: 8),
                                MeetifyyIcon(
                                  MeetifyyIcons.check,
                                  size: 16,
                                  color: widget.style.accent,
                                ),
                              ],
                            ],
                          ),
                        ),
                        ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return FocusScope(
      node: _scope,
      child: Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onDismiss,
            child: const SizedBox.expand(),
          ),
        ),
        Builder(
          builder: (context) {
            // Typing in its search box: the menu stands on the keyboard.
            final covered = KeyboardInset.of(context) + 12 - widget.below;
            return CompositedTransformFollower(
              link: widget.link,
              showWhenUnlinked: false,
              targetAnchor: widget.openUpward ? Alignment.topLeft : Alignment.bottomLeft,
              followerAnchor: widget.openUpward ? Alignment.bottomLeft : Alignment.topLeft,
              offset: Offset(widget.dxOffset, (widget.openUpward ? -6 : 6) - covered.clamp(0.0, widget.above)),
              child: menu,
            );
          },
        ),
      ],
      ),
    );
  }
}
