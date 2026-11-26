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

  /// The crimson band across the full width (as before), with two equal
  /// glass pills under the title: Events and Confessions (owner, 2026-11-26).
  /// Directory and Communities are no longer here.
  static const double _sidePad = 16;
  static const double _pillGap = 12; // title row to the button row

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return SystemBarsRegion(
      dark: true,
      child: Container(
        width: double.infinity,
        color: campusCrimsonColor,
        padding: EdgeInsets.fromLTRB(_sidePad, topInset + 12, _sidePad, 12),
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
              const SizedBox(height: _pillGap),
              Row(
                children: [
                  Expanded(
                    child: _HubButton(emoji: '🎟️', label: 'Events', onTap: onOpenEvents),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _HubButton(emoji: '🤫', label: 'Confessions', onTap: onOpenConfessions),
                  ),
                ],
              ),
            ],
          ),
      ),
    );
  }
}

/// One of the two hub buttons: a glass pill filling its half, an emoji and
/// the label in white over the crimson.
class _HubButton extends StatelessWidget {
  const _HubButton({required this.emoji, required this.label, required this.onTap});

  static const double height = 42;

  final String emoji;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        height: height,
        child: GlassSurface(
          tone: GlassTone.translucent,
          drop: const [],
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(emoji, style: MeetifyyFonts.interStyle(size: 16, height: 1.1)),
              const SizedBox(width: 7),
              // Never cut: a long label or large text shrinks to fit.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: MeetifyyFonts.interStyle(
                      size: 14,
                      weight: FontWeight.w700,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ],
          ),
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
