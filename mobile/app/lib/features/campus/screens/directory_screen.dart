import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/academics/academic_catalog.dart';
import '../../../shared/academics/academic_selection.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/directory_controller.dart';
import '../widgets/affiliation_gate.dart';
import '../widgets/campus_banner.dart';
import '../widgets/campus_skeleton.dart';
import '../widgets/campus_style.dart';

/// Student Directory (`/campus/directory`, `DirectoryPage.jsx`).
class DirectoryScreen extends ConsumerStatefulWidget {
  const DirectoryScreen({super.key});

  @override
  ConsumerState<DirectoryScreen> createState() => _DirectoryScreenState();
}

class _DirectoryScreenState extends ConsumerState<DirectoryScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(directoryProvider.notifier).ensureLoaded());
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(ref.read(directoryProvider.notifier).loadMore());
    }
  }

  void _goBack(BuildContext context) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.campus);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(directoryProvider);
    final courses =
        ref.watch(academicCatalogProvider).asData?.value ?? const <Course>[];
    final self = ref.watch(sessionControllerProvider.select((s) => s.user));
    final selfCard =
        ref.read(directoryProvider.notifier).selfCardMatchingFilters(self);

    final bottomPad = MediaQuery.paddingOf(context).bottom + 24;
    final gridCols = MediaQuery.sizeOf(context).width >= LayoutTokens.compactMaxWidth ? 4 : 3;
    final years = validPassingYears();
    final rows = <({DirectoryUser user, bool isSelf})>[
      if (selfCard != null) (user: selfCard, isSelf: true),
      for (final student in state.users)
        if (student.id != self?.id) (user: student, isSelf: false),
    ];

    return ColoredBox(
      color: CampusPalette.page(context.colors),
      child: CampusAffiliationGate(
        child: Column(
          children: [
            CampusCompactHeader(
              title: 'Student Directory',
              searchable: true,
              searchPlaceholder: 'Search students by name...',
              searchValue: state.search,
              onSearchChanged: (q) =>
                  ref.read(directoryProvider.notifier).setSearch(q),
              onBack: () => _goBack(context),
            ),
            Expanded(
              child: PullToRefresh(
                ringBackdrop: CampusPalette.pullBackdrop,
                ringTrack: CampusPalette.pullTrack,
                onRefresh: () => ref.read(directoryProvider.notifier).refresh(),
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                        child: Row(
                          children: [
                            Expanded(child: _DirectoryFilterSelect(
                              placeholder: 'Course',
                              value: state.course,
                              options: [
                                for (final c in courses)
                                  (value: c.id, label: c.name),
                              ],
                              emptyMessage: 'No courses found.',
                              onChanged: (v) => ref
                                  .read(directoryProvider.notifier)
                                  .setCourse(v),
                            )),
                            const SizedBox(width: 10),
                            Expanded(child: _DirectoryFilterSelect(
                              placeholder: 'Passing Year',
                              value: state.year,
                              options: [
                                for (final y in years)
                                  (value: '$y', label: '$y'),
                              ],
                              emptyMessage: 'No years found.',
                              onChanged: (v) =>
                                  ref.read(directoryProvider.notifier).setYear(v),
                            )),
                          ],
                        ),
                      ),
                    ),
                    if (state.loading && state.users.isEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(12, 2, 12, bottomPad),
                        sliver: SliverGrid.builder(
                          itemCount: gridCols * 2,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: gridCols,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            mainAxisExtent: 150 + _tileTextGrowth(context),
                          ),
                          itemBuilder: (_, _) => const DirectoryCardSkeleton(),
                        ),
                      )
                    else if (rows.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(
                              'No students found.',
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                        sliver: SliverGrid.builder(
                          itemCount: rows.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: gridCols,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            mainAxisExtent: 150 + _tileTextGrowth(context),
                          ),
                          itemBuilder: (context, index) {
                            final entry = rows[index];
                            return _DirectoryStudentTile(
                              user: entry.user,
                              isSelf: entry.isSelf,
                              courses: courses,
                              onTap: entry.user.blocked ||
                                      entry.user.username == null ||
                                      entry.user.username!.isEmpty
                                  ? null
                                  : () => unawaited(
                                        context.openPage<void>(
                                          Routes.userProfile(
                                            entry.user.username!,
                                          ),
                                        ),
                                      ),
                            );
                          },
                        ),
                      ),
                    if (state.loadingMore)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.only(bottom: bottomPad),
                          child: Center(
                            child: MeetifyySpinner(
                              size: 20,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      )
                    else
                      SliverToBoxAdapter(
                        child: SizedBox(height: bottomPad),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What a student tile's name and subtitle lines grow by at the person's font
/// size, added to the tile's 1.0x height so the lines are never clipped (D-099).
double _tileTextGrowth(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return MeetifyyFonts.scaledLine(scaler, size: 13.5, height: 1.2) - 13.5 * 1.2 +
      MeetifyyFonts.scaledLine(scaler, size: 11.5, height: 1.25) - 11.5 * 1.25 +
      MeetifyyFonts.scaledLine(scaler, size: 10.5, height: 1.2) - 10.5 * 1.2;
}

class _DirectoryStudentTile extends StatelessWidget {
  const _DirectoryStudentTile({
    required this.user,
    required this.courses,
    required this.onTap,
    this.isSelf = false,
  });

  final DirectoryUser user;
  final List<Course> courses;
  final VoidCallback? onTap;

  /// Your own card, drawn in the Campus crimson.
  final bool isSelf;

  String _subtitle() {
    if (user.blocked) return 'Unavailable';
    final courseName = user.course != null && user.course!.isNotEmpty
        ? (findCourse(courses, user.course!)?.name ?? user.course!)
        : null;
    return courseName != null && courseName.isNotEmpty ? courseName : 'Campus Member';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fg = colors.textMain;
    final muted = colors.textMuted;
    final chipBg = isSelf ? CampusPalette.accentSoft(colors) : CampusPalette.control(colors);
    final chipFg = isSelf ? CampusPalette.accent(colors) : fg;
    final baseName = user.displayName ?? user.username ?? 'Student';

    final content = Opacity(
      opacity: user.blocked ? 0.55 : 1.0,
      child: FloatingGlassCard(
        radius: 20,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
          decoration: isSelf
              ? BoxDecoration(
                  color: CampusPalette.accent(colors).withValues(alpha: colors.isDark ? 0.14 : 0.07),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: CampusPalette.accent(colors).withValues(alpha: colors.isDark ? 0.45 : 0.35),
                    width: 1.2,
                  ),
                )
              : null,
          child: Column(
            children: [
              _RepAvatar(
                isRep: user.isCampusRep,
                collegeName: user.collegeName,
                child: Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    color: isSelf
                        ? CampusPalette.accent(colors).withValues(alpha: 0.75)
                        : CampusPalette.control(colors),
                    shape: BoxShape.circle,
                  ),
                  child: UserAvatar(avatar: user.avatar, size: 58, name: baseName, thumbnail: true),
                ),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      baseName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textWidthBasis: TextWidthBasis.longestLine,
                      style: MeetifyyFonts.interStyle(size: 13.5, weight: FontWeight.w700, height: 1.2, color: fg),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                _subtitle(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 11.5, height: 1.25, color: muted),
              ),
              const SizedBox(height: 6),
              // Always one line tall, so every card's rows line up.
              Opacity(
                opacity: user.passingYear != null && !user.blocked ? 1 : 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(color: chipBg, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    user.passingYear != null ? '${user.passingYear}' : '—',
                    style: MeetifyyFonts.interStyle(size: 10.5, weight: FontWeight.w700, height: 1.2, color: chipFg),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (onTap == null) return content;
    return Pressable(onTap: onTap, pressedScale: 0.96, semanticLabel: user.shownName, child: content);
  }
}

/// The avatar with the campus rep badge on its bottom-right. A round notch
/// is cut out of the avatar (and its ring) around the badge, so the card's
/// own colour shows through the gap on any card, the crimson one included.
class _RepAvatar extends StatelessWidget {
  const _RepAvatar({required this.isRep, required this.collegeName, required this.child});

  final bool isRep;
  final String? collegeName;
  final Widget child;

  /// The avatar with its ring (58 + 2 × 2.5).
  static const double _size = 63;
  static const double _badge = 26;

  /// The badge's centre, and the notch around it (the badge plus a 3 px gap).
  static const Offset _centre = Offset(_size - 11, _size - 11);
  static const double _notch = _badge / 2 + 3;

  @override
  Widget build(BuildContext context) {
    if (!isRep) return child;
    return SizedBox.square(
      dimension: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipPath(clipper: const _NotchClipper(_centre, _notch), child: child),
          Positioned(
            left: _centre.dx - _badge / 2,
            top: _centre.dy - _badge / 2,
            child: CollegeRepresentativeBadge(collegeName: collegeName, size: _badge, inline: false, lift: false),
          ),
        ],
      ),
    );
  }
}

/// A circle with a round bite taken out at [centre].
class _NotchClipper extends CustomClipper<Path> {
  const _NotchClipper(this.centre, this.radius);

  final Offset centre;
  final double radius;

  @override
  Path getClip(Size size) => Path.combine(
        PathOperation.difference,
        Path()..addOval(Offset.zero & size),
        Path()..addOval(Rect.fromCircle(center: centre, radius: radius)),
      );

  @override
  bool shouldReclip(_NotchClipper old) => old.centre != centre || old.radius != radius;
}

typedef _FilterOption = ({String value, String label});

class _DirectoryFilterSelect extends StatefulWidget {
  const _DirectoryFilterSelect({
    required this.placeholder,
    required this.value,
    required this.options,
    required this.emptyMessage,
    required this.onChanged,
  });

  final String placeholder;
  final String value;
  final List<_FilterOption> options;
  final String emptyMessage;
  final ValueChanged<String> onChanged;

  @override
  State<_DirectoryFilterSelect> createState() => _DirectoryFilterSelectState();
}

class _DirectoryFilterSelectState extends State<_DirectoryFilterSelect> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  String _pinnedOnOpen = 'All';

  void _toggle() {
    if (_portal.isShowing) {
      _portal.hide();
    } else {
      _pinnedOnOpen = widget.value;
      _portal.show();
    }
    setState(() {});
  }

  List<_FilterOption> _listedOptions() {
    final items = widget.options;
    final idx = items.indexWhere((o) => o.value == _pinnedOnOpen);
    if (idx <= 0) return items;
    return [
      items[idx],
      ...items.sublist(0, idx),
      ...items.sublist(idx + 1),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selectedOption = widget.value == 'All'
        ? null
        : widget.options.cast<_FilterOption?>().firstWhere(
              (o) => o!.value == widget.value,
              orElse: () => null,
            );
    final displayLabel = selectedOption?.label ??
        (widget.value == 'All' ? widget.placeholder : widget.value);

    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (overlayCtx) {
        final listed = _listedOptions();
        // The menu is as wide as its pill.
        final trigger = context.findRenderObject();
        final menuWidth = trigger is RenderBox && trigger.hasSize ? trigger.size.width : 160.0;
        final menuBg = colors.isDark ? const Color(0xFF2C2C2E) : colors.bgWhite;
        final menuBorder =
            colors.isDark ? const Color(0xFF3A3A3C) : colors.border;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _toggle,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              targetAnchor: Alignment.bottomLeft,
              followerAnchor: Alignment.topLeft,
              offset: const Offset(0, 6),
              child: Container(
                width: menuWidth,
                constraints: const BoxConstraints(maxHeight: 300),
                decoration: BoxDecoration(
                  color: menuBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: menuBorder),
                  boxShadow: const [
                    BoxShadow(
                      color: Color.fromRGBO(0, 0, 0, 0.14),
                      blurRadius: 16,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: listed.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          widget.emptyMessage,
                          textAlign: TextAlign.center,
                          style: MeetifyyFonts.interStyle(
                            size: 13.8,
                            color: colors.textMuted,
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final opt in listed)
                              Builder(
                                builder: (context) {
                                  final selected = widget.value == opt.value;
                                  return Pressable(
                                    onTap: () {
                                      // Selecting the active option clears back to 'All'.
                                      widget.onChanged(
                                        selected ? 'All' : opt.value,
                                      );
                                      _portal.hide();
                                      setState(() {});
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      color: selected
                                          ? (colors.isDark
                                              ? const Color(0xFF3A3A3C)
                                              : colors.bgSoft)
                                          : null,
                                      child: Text(
                                        opt.label,
                                        style: MeetifyyFonts.interStyle(
                                          size: 14,
                                          weight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          height: 1.35,
                                          color: selected
                                              ? CampusPalette.accent(colors)
                                              : colors.textMain,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        );
      },
      child: CompositedTransformTarget(
        link: _link,
        child: Pressable(
          onTap: _toggle,
          semanticLabel: '${widget.placeholder}: $displayLabel',
          child: Container(
            height: 44,
            padding: const EdgeInsets.fromLTRB(16, 0, 14, 0),
            decoration: BoxDecoration(
              color: widget.value != 'All'
                  ? CampusPalette.accentStrongFor(colors)
                  : CampusPalette.card(colors),
              borderRadius: BorderRadius.circular(999),
              border: widget.value != 'All'
                  ? null
                  : Border.all(
                      color: colors.isDark
                          ? const Color.fromRGBO(255, 255, 255, 0.08)
                          : const Color.fromRGBO(41, 37, 36, 0.08),
                    ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    displayLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 14,
                      weight: FontWeight.w700,
                      color: widget.value != 'All' ? CampusPalette.onAccentStrong : colors.textMain,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                MeetifyyIcon(
                  MeetifyyIcons.chevronDown,
                  size: 14,
                  color: widget.value != 'All' ? CampusPalette.onAccentStrong : colors.textMain,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
