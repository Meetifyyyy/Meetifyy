import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../../../shared/badges/college_rep_badge.dart';
import 'campus_style.dart';


/// A round action in a Campus top bar. Kept under its old name so the
/// screens sharing the bar (Confessions included) keep one API.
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

  /// Ignored since the redesign: every bar button is the same 44 px circle.
  final bool compact;

  @override
  Widget build(BuildContext context) => CampusCircleButton(
        icon: icon,
        semanticLabel: semanticLabel,
        onTap: onTap,
        fill: CampusPalette.crimsonControl,
        iconColor: CampusPalette.onCrimson,
      );
}

/// The crimson block that opens the Campus hub: the college's name, the
/// create button, and optional [child] content below it.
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
  });

  final String collegeName;
  final bool isCampusRep;
  final VoidCallback onCreatePressed;
  final GlobalKey? createButtonKey;
  final Widget? child;
  final double bottomRadius;
  final double? bottomPadding;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final resolvedBottomPadding = bottomPadding ?? (child != null ? 20.0 : 14.0);
    return Container(
      width: double.infinity,
      // The same geometry as Crew's top box (16 in, 10 below the status bar),
      // so the corner button stays put when switching tabs.
      padding: EdgeInsets.fromLTRB(16, topInset + 10, 16, resolvedBottomPadding),
      // Joined to the top and both sides of the screen; only the bottom is rounded.
      decoration: BoxDecoration(
        color: CampusPalette.crimson,
        borderRadius: bottomRadius > 0
            ? BorderRadius.vertical(bottom: Radius.circular(bottomRadius))
            : BorderRadius.zero,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Padding(
                  // Changa One carries extra ascent above its cap height; a small
                  // optical lift centres the capitals with the circular + button.
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: collegeName.isEmpty ? 'Campus' : collegeName),
                        if (isCampusRep)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: CollegeRepresentativeBadge(collegeName: collegeName, size: 32, lift: false),
                            ),
                          ),
                      ],
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.changaOneStyle(
                      size: 32,
                      height: 1.05,
                      color: CampusPalette.onCrimson,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              CampusCircleButton(
                key: createButtonKey,
                icon: MeetifyyIcons.plus,
                semanticLabel: 'Create menu',
                fill: CampusPalette.crimsonControl,
                iconColor: CampusPalette.onCrimson,
                onTap: onCreatePressed,
              ),
            ],
          ),
          if (child != null) ...[const SizedBox(height: 18), child!],
        ],
      ),
    );
  }
}

/// The top bar of every Campus subpage (and Confessions): a round back
/// button, the title centred, round actions on the right. Search turns the
/// title into a rounded field.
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
    this.color = CampusPalette.crimson,
  });

  /// The header bar colour (defaults to the Campus hub's crimson).
  final Color color;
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
  static const double _button = 44;
  static const double _gap = 8;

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
    return Container(
      height: _button,
      padding: const EdgeInsets.only(left: 16, right: 4),
      decoration: BoxDecoration(color: const Color(0xF2FFFFFF), borderRadius: BorderRadius.circular(999)),
      child: Row(
        children: [
          const MeetifyyIcon(MeetifyyIcons.search, size: 18, color: CampusPalette.inkMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (_ctrl.text.isEmpty)
                  Text(
                    widget.searchPlaceholder ?? 'Search',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(size: 15.5, color: CampusPalette.inkMuted),
                  ),
                EditableText(
                  controller: _ctrl,
                  focusNode: _focus,
                  maxLines: 1,
                  style: MeetifyyFonts.interStyle(size: 15.5, color: CampusPalette.ink),
                  cursorColor: CampusPalette.ink,
                  backgroundCursorColor: CampusPalette.inkMuted,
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
              size: 36,
              fill: const Color(0x00000000),
              iconColor: CampusPalette.ink,
              onTap: () {
                _ctrl.clear();
                setState(() {});
                widget.onSearchChanged?.call('');
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final topInset = MediaQuery.paddingOf(context).top;

    final actions = <Widget>[
      if (widget.searchable)
        CampusHeaderSquareButton(icon: MeetifyyIcons.search, semanticLabel: 'Search', onTap: _openSearch),
      ...widget.trailing,
    ];
    final onlyIconButtons = actions.every((w) => w is CampusHeaderSquareButton);
    final rightWidth = actions.isEmpty ? 0.0 : actions.length * _button + (actions.length - 1) * _gap;
    // Balance both sides so the title sits in the true centre when trailing
    // contains only circular icon buttons.
    final side = rightWidth > _button ? rightWidth : _button;

    return SystemBarsRegion(
      dark: true,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(14, topInset + 8, 14, 14),
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
        ),
        child: SizedBox(
          height: _button,
          child: _searching
              ? Row(
                  children: [
                    CampusHeaderSquareButton(icon: MeetifyyIcons.chevronLeft, semanticLabel: 'Close Search', onTap: _closeSearch),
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
                            style: campusHeading(19, CampusPalette.onCrimson),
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
                            style: campusHeading(19, CampusPalette.onCrimson),
                          ),
                        ),
                        const SizedBox(width: 10),
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0) const SizedBox(width: _gap),
                          actions[i],
                        ],
                      ],
                    ),
        ),
      ),
    );
  }
}
