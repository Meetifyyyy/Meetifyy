import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../../../shared/badges/college_rep_badge.dart';

/// Shared `#8F0C13` crimson banner surface (`CampusShared.module.css` `.headerBanner`).
const Color campusCrimsonColor = Color(0xFF8F0C13);

/// Translucent square action button sitting inside [CampusBannerHeader] or
/// [CampusCompactHeader] (`headerSquareBtn`).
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
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dim = compact ? 32.0 : 36.0;
    final radius = compact ? 8.0 : 10.0;
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Container(
        width: dim,
        height: dim,
        decoration: BoxDecoration(
          color: const Color.fromRGBO(0, 0, 0, 0.25),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.08),
          ),
        ),
        alignment: Alignment.center,
        child: MeetifyyIcon(
          icon,
          size: compact ? 18 : 20,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

/// Sticky `#8F0C13` crimson hub header banner (`CampusPage.jsx` `.headerBanner`).
///
/// Extends cleanly beneath the transparent status bar with light system icons
/// in both light and dark themes.
class CampusBannerHeader extends StatelessWidget {
  const CampusBannerHeader({
    super.key,
    required this.collegeName,
    this.isCampusRep = false,
    required this.onCreatePressed,
    this.createButtonKey,
    required this.onOpenConfessions,
    required this.onOpenEvents,
    required this.onOpenDirectory,
    required this.onOpenCommunities,
  });

  final String collegeName;
  final bool isCampusRep;
  final VoidCallback onCreatePressed;
  final GlobalKey? createButtonKey;
  final VoidCallback onOpenConfessions;
  final VoidCallback onOpenEvents;
  final VoidCallback onOpenDirectory;
  final VoidCallback onOpenCommunities;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return SystemBarsRegion(
      dark: true,
      child: Container(
        width: double.infinity,
        color: campusCrimsonColor,
        padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          collegeName.isEmpty ? 'Campus' : collegeName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.changaOneStyle(
                            size: 28.8,
                            height: 1.05,
                            letterSpacingEm: -0.02,
                            color: const Color(0xFFFFFFFF),
                          ).copyWith(
                            shadows: const [
                              Shadow(
                                color: Color.fromRGBO(0, 0, 0, 0.45),
                                offset: Offset(0, 2),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (isCampusRep) ...[
                        const SizedBox(width: 6),
                        CollegeRepresentativeBadge(
                          collegeName: collegeName,
                          // `.inherit`: 1em of the 28.8 px title, no nudge.
                          size: 28.8,
                          lift: false,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                CampusHeaderSquareButton(
                  key: createButtonKey,
                  icon: MeetifyyIcons.plus,
                  semanticLabel: 'Create menu',
                  onTap: onCreatePressed,
                ),
              ],
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                children: [
                  _HubNavPill(
                    emoji: '🤫',
                    label: 'Confessions',
                    onTap: onOpenConfessions,
                  ),
                  const SizedBox(width: 10),
                  _HubNavPill(
                    emoji: '🎟️',
                    label: 'Events',
                    onTap: onOpenEvents,
                  ),
                  const SizedBox(width: 10),
                  _HubNavPill(
                    emoji: '🤩',
                    label: 'Directory',
                    onTap: onOpenDirectory,
                  ),
                  const SizedBox(width: 10),
                  _HubNavPill(
                    emoji: '🫧',
                    label: 'Communities',
                    onTap: onOpenCommunities,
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

class _HubNavPill extends StatelessWidget {
  const _HubNavPill({
    required this.emoji,
    required this.label,
    required this.onTap,
  });

  final String emoji;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: const Color.fromRGBO(0, 0, 0, 0.2),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.25),
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              emoji,
              style: MeetifyyFonts.interStyle(size: 13.6, height: 1.1),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 12,
                weight: FontWeight.w600,
                color: const Color.fromRGBO(255, 255, 255, 0.9),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact crimson header shared by Directory, Campus Communities, Events,
/// and Confessions (`CampusShared.module.css` `.compactHeader`).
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
  });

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
  bool _searching = false;
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.searchValue);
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

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return SystemBarsRegion(
      dark: true,
      child: Container(
        width: double.infinity,
        color: campusCrimsonColor,
        padding: EdgeInsets.fromLTRB(11.2, topInset + 8, 11.2, 8),
        child: SizedBox(
          height: 42,
          child: _searching
              ? Row(
                  children: [
                    CampusHeaderSquareButton(
                      icon: MeetifyyIcons.chevronLeft,
                      semanticLabel: 'Close Search',
                      compact: true,
                      onTap: _closeSearch,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          if (_ctrl.text.isEmpty)
                            Text(
                              widget.searchPlaceholder ?? 'Search...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 16,
                                color:
                                    const Color.fromRGBO(255, 255, 255, 0.8),
                              ),
                            ),
                          EditableText(
                            controller: _ctrl,
                            focusNode: _focus,
                            maxLines: 1,
                            style: MeetifyyFonts.interStyle(
                              size: 16,
                              color: const Color(0xFFFFFFFF),
                            ),
                            cursorColor: const Color(0xFFFFFFFF),
                            backgroundCursorColor: campusCrimsonColor,
                            onChanged: (v) {
                              setState(() {});
                              widget.onSearchChanged?.call(v);
                            },
                          ),
                        ],
                      ),
                    ),
                    if (_ctrl.text.isNotEmpty)
                      CampusHeaderSquareButton(
                        icon: MeetifyyIcons.x,
                        semanticLabel: 'Clear search',
                        compact: true,
                        onTap: () {
                          _ctrl.clear();
                          setState(() {});
                          widget.onSearchChanged?.call('');
                        },
                      ),
                  ],
                )
              : Row(
                  children: [
                    CampusHeaderSquareButton(
                      icon: MeetifyyIcons.chevronLeft,
                      semanticLabel: 'Back to Campus',
                      compact: true,
                      onTap: widget.onBack,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.changaOneStyle(
                          size: 26.4,
                          height: 1.05,
                          letterSpacingEm: -0.02,
                          color: const Color(0xFFFFFFFF),
                        ).copyWith(
                          shadows: const [
                            Shadow(
                              color: Color.fromRGBO(0, 0, 0, 0.45),
                              offset: Offset(0, 2),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.searchable) ...[
                      const SizedBox(width: 8),
                      CampusHeaderSquareButton(
                        icon: MeetifyyIcons.search,
                        semanticLabel: 'Search',
                        compact: true,
                        onTap: _openSearch,
                      ),
                    ],
                    for (final item in widget.trailing) ...[
                      const SizedBox(width: 8),
                      item,
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}
