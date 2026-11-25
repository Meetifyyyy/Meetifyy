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

  /// Owner's shape (2026-11-26): the crimson runs the full width down to
  /// just above the button row, then on the left steps down past the Events
  /// pill along a diagonal; every corner is rounded. Confessions sits beyond
  /// the step, on the page. Directory and Communities are no longer here.
  static const double _sidePad = 16;
  static const double _pillGap = 12; // title row to the button row
  static const double _stepAbovePills = 8; // the right edge ends this far above them
  static const double _belowPills = 10; // the left tab ends this far below Events
  static const double _stepRise = 40; // horizontal run of the diagonal
  static const double _afterEvents = 14; // Events to the foot of the diagonal

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final textScaler = MediaQuery.textScalerOf(context);
    final events = _HubNavPill.measure(emoji: '🎟️', label: 'Events', textScaler: textScaler);
    final footX = _sidePad + events.width + _afterEvents;
    final topX = footX + _stepRise;
    return SystemBarsRegion(
      dark: true,
      child: CustomPaint(
        painter: _BannerShapePainter(
          footX: footX,
          topX: topX,
          pillHeight: events.height,
          stepAbovePills: _stepAbovePills,
          belowPills: _belowPills,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(_sidePad, topInset + 12, _sidePad, _belowPills),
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
                  _HubNavPill(
                    emoji: '🎟️',
                    label: 'Events',
                    onTap: onOpenEvents,
                  ),
                  // Confessions at the right edge, on the page (the owner's
                  // circle); never closer to the step than a small gap.
                  SizedBox(width: topX - footX + _afterEvents + 6),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _HubNavPill(
                        emoji: '🤫',
                        label: 'Confessions',
                        onTap: onOpenConfessions,
                        onPage: true,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The banner's crimson: a full-width band over the title, then a tab on the
/// left that steps down past Events along a diagonal, every corner rounded.
class _BannerShapePainter extends CustomPainter {
  const _BannerShapePainter({
    required this.footX,
    required this.topX,
    required this.pillHeight,
    required this.stepAbovePills,
    required this.belowPills,
  });

  final double footX;
  final double topX;
  final double pillHeight;
  final double stepAbovePills;
  final double belowPills;

  static const double _outerRadius = 20;
  static const double _stepRadius = 14;

  /// The outline, for tests too.
  static Path outline(Size size, {
    required double footX,
    required double topX,
    required double pillHeight,
    required double stepAbovePills,
    required double belowPills,
  }) {
    final bottom = size.height;
    final step = bottom - belowPills - pillHeight - stepAbovePills;
    final w = size.width;
    final fx = footX.clamp(0.0, w).toDouble();
    final tx = topX.clamp(fx, w).toDouble();
    // Clockwise from the top-left (under the status bar, so square there).
    final points = <(Offset, double)>[
      (Offset.zero, 0),
      (Offset(w, 0), 0),
      (Offset(w, step), _outerRadius),
      (Offset(tx, step), _stepRadius),
      (Offset(fx, bottom), _stepRadius),
      (Offset(0, bottom), _outerRadius),
    ];
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final (p, r) = points[i];
      final prev = points[(i - 1 + points.length) % points.length].$1;
      final next = points[(i + 1) % points.length].$1;
      if (r == 0) {
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
        continue;
      }
      // Rounded: stop short of the corner by up to r along each side, then
      // curve through it.
      final inDir = p - prev;
      final outDir = next - p;
      final inLen = inDir.distance;
      final outLen = outDir.distance;
      final a = p - inDir / inLen * (r < inLen / 2 ? r : inLen / 2);
      final b = p + outDir / outLen * (r < outLen / 2 ? r : outLen / 2);
      if (i == 0) {
        path.moveTo(a.dx, a.dy);
      } else {
        path.lineTo(a.dx, a.dy);
      }
      path.quadraticBezierTo(p.dx, p.dy, b.dx, b.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      outline(
        size,
        footX: footX,
        topX: topX,
        pillHeight: pillHeight,
        stepAbovePills: stepAbovePills,
        belowPills: belowPills,
      ),
      Paint()..color = campusCrimsonColor,
    );
  }

  @override
  bool shouldRepaint(_BannerShapePainter old) =>
      old.footX != footX ||
      old.topX != topX ||
      old.pillHeight != pillHeight ||
      old.stepAbovePills != stepAbovePills ||
      old.belowPills != belowPills;
}

class _HubNavPill extends StatelessWidget {
  const _HubNavPill({
    required this.emoji,
    required this.label,
    required this.onTap,
    this.onPage = false,
  });

  final String emoji;
  final String label;
  final VoidCallback onTap;

  /// Off the crimson, on the page: a solid crimson pill so it reads in both
  /// themes.
  final bool onPage;

  static TextStyle _emojiStyle() => MeetifyyFonts.interStyle(size: 13.6, height: 1.1);
  static TextStyle _labelStyle() => MeetifyyFonts.interStyle(
        size: 12,
        weight: FontWeight.w600,
        color: const Color.fromRGBO(255, 255, 255, 0.9),
      );

  /// The pill's size for [label], as laid out below (padding 12 / 4, a 5 px
  /// gap, a 1.5 px border, at least 34 tall), at [textScaler].
  static Size measure({required String emoji, required String label, required TextScaler textScaler}) {
    TextPainter run(String text, TextStyle style) =>
        TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: textScaler)
          ..layout();
    final e = run(emoji, _emojiStyle());
    final l = run(label, _labelStyle());
    final width = 12 + e.width + 5 + l.width + 12 + 3;
    final height = [34.0, e.height + 8 + 3, l.height + 8 + 3].reduce((a, b) => a > b ? a : b);
    e.dispose();
    l.dispose();
    return Size(width.ceilToDouble(), height);
  }

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: onPage ? campusCrimsonColor : const Color.fromRGBO(0, 0, 0, 0.2),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.25),
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: _emojiStyle()),
            const SizedBox(width: 5),
            Text(label, style: _labelStyle()),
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
