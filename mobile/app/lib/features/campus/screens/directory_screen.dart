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
import '../../../shared/widgets/user_avatar.dart';
import '../application/directory_controller.dart';
import '../widgets/affiliation_gate.dart';
import '../widgets/campus_banner.dart';
import '../widgets/campus_skeleton.dart';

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
    final years = validPassingYears();
    final rows = <({DirectoryUser user, bool isSelf})>[
      if (selfCard != null) (user: selfCard, isSelf: true),
      for (final student in state.users)
        if (student.id != self?.id) (user: student, isSelf: false),
    ];

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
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
                onRefresh: () => ref.read(directoryProvider.notifier).refresh(),
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          children: [
                            _DirectoryFilterSelect(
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
                            ),
                            _DirectoryFilterSelect(
                              placeholder: 'Passing Year',
                              value: state.year,
                              options: [
                                for (final y in years)
                                  (value: '$y', label: '$y'),
                              ],
                              emptyMessage: 'No years found.',
                              onChanged: (v) =>
                                  ref.read(directoryProvider.notifier).setYear(v),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (state.loading && state.users.isEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(8, 2, 8, bottomPad),
                        sliver: SliverGrid.builder(
                          itemCount: 6,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 17.6,
                            crossAxisSpacing: 12,
                            mainAxisExtent: 140 + _tileTextGrowth(context),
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
                        padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
                        sliver: SliverGrid.builder(
                          itemCount: rows.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 17.6,
                            crossAxisSpacing: 12,
                            mainAxisExtent: 142 + _tileTextGrowth(context),
                          ),
                          itemBuilder: (context, index) {
                            final entry = rows[index];
                            return _DirectoryStudentTile(
                              user: entry.user,
                              courses: courses,
                              onTap: entry.user.blocked ||
                                      entry.user.username == null ||
                                      entry.user.username!.isEmpty
                                  ? null
                                  : () => unawaited(
                                        context.push<void>(
                                          Routes.userProfile(
                                            entry.user.username!,
                                          ),
                                          extra: const PageOpen(),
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
  return MeetifyyFonts.scaledLine(scaler, size: 12, height: 1.2) - 12 * 1.2 +
      MeetifyyFonts.scaledLine(scaler, size: 10.9, height: 1.25) - 10.9 * 1.25;
}

class _DirectoryStudentTile extends StatelessWidget {
  const _DirectoryStudentTile({
    required this.user,
    required this.courses,
    required this.onTap,
  });

  final DirectoryUser user;
  final List<Course> courses;
  final VoidCallback? onTap;

  String _subtitle() {
    if (user.blocked) return 'Unavailable';
    final courseName = user.course != null && user.course!.isNotEmpty
        ? (findCourse(courses, user.course!)?.name ?? user.course!)
        : null;
    final parts = <String>[
      if (courseName != null && courseName.isNotEmpty) courseName,
      if (user.passingYear != null) '${user.passingYear}',
    ];
    return parts.isEmpty ? 'Campus Member' : parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final baseName = user.displayName ?? user.username ?? 'Student';
    final avatar = UserAvatar(
      avatar: user.avatar,
      size: 88,
      name: baseName,
      thumbnail: true,
    );

    final avatarWithBadge = SizedBox.square(
      dimension: 88,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (user.isCampusRep)
            ClipPath(clipper: const _RepBadgeNotchClipper(), child: avatar)
          else
            avatar,
          if (user.isCampusRep)
            Positioned(
              right: -1,
              bottom: 1,
              child: CollegeRepresentativeBadge(
                collegeName: user.collegeName,
                size: CollegeRepresentativeBadge.lg,
                inline: false,
              ),
            ),
        ],
      ),
    );

    final content = Opacity(
      opacity: user.blocked ? 0.62 : 1.0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          avatarWithBadge,
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  baseName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w500,
                    height: 1.2,
                    color: colors.textMain,
                  ),
                ),
              ),
              if (user.isSelf) ...[
                const SizedBox(width: 3),
                Text(
                  '(You)',
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w500,
                    height: 1.2,
                    color: colors.textMain,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 2.4),
          Text(
            _subtitle(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 10.9,
              height: 1.25,
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return content;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.95,
      semanticLabel: user.shownName,
      child: content,
    );
  }
}

/// Cuts a 16.5 px circular notch around the lower-right `28×28` rep badge so
/// the background surface shows cleanly in both themes (`.avatarWrapRep`).
class _RepBadgeNotchClipper extends CustomClipper<Path> {
  const _RepBadgeNotchClipper();

  @override
  Path getClip(Size size) {
    final full = Path()..addOval(Offset.zero & size);
    final hole = Path()
      ..addOval(
        Rect.fromCircle(
          center: Offset(size.width - 13, size.height - 15),
          radius: 16.5,
        ),
      );
    return Path.combine(PathOperation.difference, full, hole);
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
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
                width: 160,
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
                                              ? colors.primary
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
            width: 160,
            padding: const EdgeInsets.fromLTRB(14, 9.6, 12, 9.6),
            decoration: BoxDecoration(
              color: colors.isDark ? const Color(0xFF2C2C2E) : colors.bgWhite,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colors.isDark ? const Color(0xFF3A3A3C) : colors.border,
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
                      size: 14.8,
                      weight: FontWeight.w500,
                      color: colors.isDark
                          ? const Color(0xFFFFFFFF)
                          : colors.textMain,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                MeetifyyIcon(
                  MeetifyyIcons.chevronDown,
                  size: 14,
                  color: colors.isDark
                      ? const Color(0xFFFFFFFF)
                      : colors.textMain,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
