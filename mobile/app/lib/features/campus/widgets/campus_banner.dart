import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../../../shared/badges/college_rep_badge.dart';
import 'campus_style.dart';

/// A round frosted-glass action in a Campus top bar, matching HomeHeader's
/// circular glass controls.
class CampusHeaderSquareButton extends StatelessWidget {
  const CampusHeaderSquareButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.compact = false,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  /// Ignored: every bar button uses the same Home-aligned circular glass size.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      pressedScale: 0.94,
      pressedOpacity: 1,
      child: SizedBox.square(
        dimension: 40,
        child: DecoratedBox(
          decoration: CampusPalette.darkButtonDecoration(colors, circle: true),
          child: Center(
            child: MeetifyyIcon(icon, size: 19, color: CampusPalette.onDarkButton),
          ),
        ),
      ),
    );
  }
}

/// The top header block of the Campus hub: the college's name in white Changa
/// One, the glass create button, and optional [child] content below it.
class CampusBannerHeader extends StatelessWidget {
  const CampusBannerHeader({
    super.key,
    required this.collegeName,
    this.isCampusRep = false,
    required this.onCreatePressed,
    this.createButtonKey,
    this.child,
    this.bottomRadius = 24,
    this.bottomPadding,
    this.glowHeight,
    this.transparent = false,
  });

  final String collegeName;
  final bool isCampusRep;
  final VoidCallback onCreatePressed;
  final GlobalKey? createButtonKey;
  final Widget? child;
  final double bottomRadius;
  final double? bottomPadding;

  /// Optional explicit gradient height when painting the header's own glow.
  final double? glowHeight;

  /// When true, renders only the title/action content with no background so a
  /// parent layer can paint a single continuous edge-free top aura.
  final bool transparent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mediaPadding = MediaQuery.paddingOf(context);
    final resolvedBottomPadding = bottomPadding ?? (child != null ? 20.0 : 12.0);
    final content = Padding(
      padding: EdgeInsets.fromLTRB(
        16 + mediaPadding.left,
        mediaPadding.top + 10,
        16 + mediaPadding.right,
        resolvedBottomPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: collegeName.isEmpty ? 'Campus' : collegeName),
                          if (isCampusRep)
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: CollegeRepresentativeBadge(
                                  collegeName: collegeName,
                                  size: 30,
                                  lift: false,
                                ),
                              ),
                            ),
                        ],
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.changaOneStyle(
                        size: 32,
                        height: 1.05,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                CampusHeaderSquareButton(
                  key: createButtonKey,
                  icon: MeetifyyIcons.plus,
                  semanticLabel: 'Create menu',
                  onTap: onCreatePressed,
                ),
              ],
            ),
          ),
          if (child != null) ...[const SizedBox(height: 16), child!],
        ],
      ),
    );
    if (transparent) {
      return SizedBox(width: double.infinity, child: content);
    }
    return CustomPaint(
      painter: CampusTopGlowPainter(
        isDark: colors.isDark,
        glowHeight: glowHeight,
      ),
      child: SizedBox(width: double.infinity, child: content),
    );
  }
}

/// The top bar of every Campus subpage (and Confessions): a crisp rounded
/// crimson bar with white Changa One title and frosted glass actions.
class CampusCompactHeader extends StatefulWidget {
  const CampusCompactHeader({
    super.key,
    required this.title,
    required this.onBack,
    this.trailing = const <Widget>[],
    this.searchPlaceholder,
    this.searchValue = '',
    this.onSearchChanged,
    this.searchable = false,
    this.color,
  });

  /// Optional custom header background colour (defaults to Campus crimson).
  final Color? color;
  final String title;
  final VoidCallback onBack;
  final List<Widget> trailing;
  final String? searchPlaceholder;
  final String searchValue;
  final ValueChanged<String>? onSearchChanged;
  final bool searchable;

  @override
  State<CampusCompactHeader> createState() => _CampusCompactHeaderState();
}

class _CampusCompactHeaderState extends State<CampusCompactHeader> {
  static const double _button = 40;
  static const double _gap = 8;

  /// Matches CampusBannerHeader: 16 px side inset, 44 px row (button centred,
  /// so its top is 12 px under the status bar). Every Campus page's back,
  /// search and + buttons land on the same pixels, so switching is seamless.
  static const double _rowHeight = 44;
  static const double _side = 16;

  bool _searching = false;
  late final TextEditingController _ctrl = TextEditingController(text: widget.searchValue);
  final FocusNode _focus = FocusNode();

  @override
  void didUpdateWidget(CampusCompactHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchValue != _ctrl.text && !_focus.hasFocus) {
      _ctrl.text = widget.searchValue;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _closeSearch() {
    setState(() => _searching = false);
    _ctrl.clear();
    widget.onSearchChanged?.call('');
  }

  Widget _searchField(MeetifyyColors colors) {
    return SizedBox(
      height: _button,
      child: Container(
        decoration: CampusPalette.darkButtonDecoration(colors),
        padding: const EdgeInsets.only(left: 14, right: 4),
        child: Row(
          children: [
            const MeetifyyIcon(MeetifyyIcons.search, size: 17, color: CampusPalette.onDarkButtonMuted),
            const SizedBox(width: 9),
            Expanded(
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (_ctrl.text.isEmpty)
                    Text(
                      widget.searchPlaceholder ?? 'Search',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(size: 14.5, color: CampusPalette.onDarkButtonMuted),
                    ),
                  EditableText(
                    controller: _ctrl,
                    focusNode: _focus,
                    maxLines: 1,
                    style: MeetifyyFonts.interStyle(size: 14.5, color: CampusPalette.onDarkButton),
                    cursorColor: CampusPalette.onDarkButton,
                    backgroundCursorColor: colors.bgSoft,
                    onChanged: (v) {
                      setState(() {});
                      widget.onSearchChanged?.call(v);
                    },
                  ),
                ],
              ),
            ),
            if (_ctrl.text.isNotEmpty)
              CampusCircleButton(
                icon: MeetifyyIcons.x,
                semanticLabel: 'Clear search',
                size: 32,
                fill: const Color(0x00000000),
                iconColor: CampusPalette.onDarkButtonMuted,
                onTap: () {
                  _ctrl.clear();
                  setState(() {});
                  widget.onSearchChanged?.call('');
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final topInset = MediaQuery.paddingOf(context).top;
    final customColor = widget.color;
    final titleStyle = MeetifyyFonts.changaOneStyle(
      size: 24,
      height: 1.08,
      color: const Color(0xFFFFFFFF),
    );

    final actions = <Widget>[
      if (widget.searchable)
        CampusHeaderSquareButton(icon: MeetifyyIcons.search, semanticLabel: 'Search', onTap: _openSearch),
      ...widget.trailing,
    ];
    final onlyIconButtons = actions.every((w) => w is CampusHeaderSquareButton);
    final rightWidth = actions.isEmpty ? 0.0 : actions.length * _button + (actions.length - 1) * _gap;
    final side = rightWidth > _button ? rightWidth : _button;

    final rowChild = SizedBox(
      height: _rowHeight,
      child: _searching
          ? Row(
              children: [
                CampusHeaderSquareButton(
                  icon: MeetifyyIcons.chevronLeft,
                  semanticLabel: 'Close Search',
                  onTap: _closeSearch,
                ),
                const SizedBox(width: _gap),
                Expanded(child: _searchField(colors)),
              ],
            )
          : onlyIconButtons
              ? Row(
                  children: [
                    SizedBox(
                      width: side,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: CampusHeaderSquareButton(
                          icon: MeetifyyIcons.chevronLeft,
                          semanticLabel: 'Back to Campus',
                          onTap: widget.onBack,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: titleStyle,
                      ),
                    ),
                    SizedBox(
                      width: side,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          for (var i = 0; i < actions.length; i++) ...[
                            if (i > 0) const SizedBox(width: _gap),
                            actions[i],
                          ],
                        ],
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    CampusHeaderSquareButton(
                      icon: MeetifyyIcons.chevronLeft,
                      semanticLabel: 'Back to Campus',
                      onTap: widget.onBack,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: _gap),
                      actions[i],
                    ],
                  ],
                ),
    );

    final bgFill = customColor ??
        (colors.isDark ? const Color(0xFF9F161C) : CampusPalette.crimson);

    return SystemBarsRegion(
      dark: true,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(_side, topInset + 10, _side, 12),
        decoration: BoxDecoration(
          color: bgFill,
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
        ),
        child: rowChild,
      ),
    );
  }
}
