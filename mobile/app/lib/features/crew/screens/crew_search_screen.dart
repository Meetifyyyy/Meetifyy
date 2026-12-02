import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/session/session_controller.dart';
import '../application/crew_controller.dart';
import '../application/crew_search_controller.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';
import '../widgets/crew_card.dart';
import '../widgets/crew_style.dart';
import '../../campus/campus.dart';
import '../../../core/network/retry_hint.dart';
import '../../../app/router/transitions/meetifyy_page.dart';

/// `/crew/search` — full-bleed activity search (`CrewSearchRoute.jsx`).
class CrewSearchScreen extends ConsumerStatefulWidget {
  const CrewSearchScreen({
    super.key,
    this.initialQuery,
    this.initialTabQuery,
  });

  final String? initialQuery;
  final String? initialTabQuery;

  @override
  ConsumerState<CrewSearchScreen> createState() => _CrewSearchScreenState();
}

class _CrewSearchScreenState extends ConsumerState<CrewSearchScreen> {
  late final TextEditingController _input =
      TextEditingController(text: widget.initialQuery ?? '');
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = ref.read(sessionControllerProvider).user;
      final hasCollege = user?.collegeName?.trim().isNotEmpty ?? false;
      final tab =
          CrewTab.fromQuery(widget.initialTabQuery, hasCollege: hasCollege);
      ref.read(crewSearchProvider.notifier).init(
            initialQuery: widget.initialQuery,
            initialTab: tab,
          );
      _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.crew);
    }
  }

  List<CrewActivity> _resolveItems(CrewSearchState search) {
    final q = search.query.trim();
    switch (search.tab) {
      case CrewTab.all:
        if (q.isNotEmpty) return search.remoteResults;
        return ref.watch(crewScopedFeedProvider('for_you')).items;
      case CrewTab.college:
        return filterActivitiesLocally(
          ref.watch(crewScopedFeedProvider('college')).items,
          q,
        );
      case CrewTab.oneOnOne:
        return filterActivitiesLocally(
          ref.watch(crewScopedFeedProvider('one_on_one')).items,
          q,
        );
      case CrewTab.myActivities:
        return filterActivitiesLocally(
          ref.watch(myActivitiesProvider).items,
          q,
        );
      case CrewTab.saved:
        ref.watch(savedActivitiesFeedProvider);
        ref.watch(savedActivitiesProvider);
        final merged = ref
            .read(savedActivitiesFeedProvider.notifier)
            .mergedWithLocalSaved();
        return filterActivitiesLocally(merged, q);
    }
  }

  bool _isTabLoading(CrewSearchState search) {
    if (search.tab == CrewTab.all && search.query.trim().isNotEmpty) {
      return search.loading;
    }
    return switch (search.tab) {
      CrewTab.all =>
        ref.watch(crewScopedFeedProvider('for_you').select((s) => s.loading && !s.loaded)),
      CrewTab.college =>
        ref.watch(crewScopedFeedProvider('college').select((s) => s.loading && !s.loaded)),
      CrewTab.oneOnOne =>
        ref.watch(crewScopedFeedProvider('one_on_one').select((s) => s.loading && !s.loaded)),
      CrewTab.myActivities =>
        ref.watch(myActivitiesProvider.select((s) => s.loading && !s.loaded)),
      CrewTab.saved =>
        ref.watch(savedActivitiesFeedProvider.select((s) => s.loading && !s.loaded)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final search = ref.watch(crewSearchProvider);
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final collegeName = user?.collegeName?.trim();
    final tabs = CrewTab.visibleTabs(
      hasCollege: collegeName != null && collegeName.isNotEmpty,
    );
    final items = _resolveItems(search);
    final loading = _isTabLoading(search);

    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final kbInset = KeyboardInset.of(context);

    final q = search.query.trim();
    final sectionLabel = q.isNotEmpty
        ? 'Results for “$q”'
        : (search.tab == CrewTab.all
            ? 'Activities for you'
            : search.tab.label(collegeName: collegeName));

    return CrewAccent(
      child: ColoredBox(
        color: CampusPalette.page(colors),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CrewTopBox(
            featherTail: 92.0,
            top: Row(
              children: [
                CrewBoxButton(icon: MeetifyyIcons.chevronLeft, semanticLabel: 'Back to Crew', onTap: _goBack),
                const SizedBox(width: 8),
                Expanded(
                  child: ListenableBuilder(
                    listenable: _focus,
                    builder: (context, child) => Container(
                      height: 40,
                      padding: const EdgeInsets.only(left: 14, right: 4),
                      decoration: BoxDecoration(
                        // Campus/Crew dark translucent background.
                        color: CampusPalette.darkButton,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: child,
                    ),
                    child: Row(
                      children: [
                        const MeetifyyIcon(MeetifyyIcons.search, size: 17, color: CampusPalette.onDarkButtonMuted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              if (_input.text.isEmpty)
                                IgnorePointer(
                                  child: Text(
                                    'Search activities',
                                    style: MeetifyyFonts.interStyle(size: 14.5, color: CampusPalette.onDarkButtonMuted),
                                  ),
                                ),
                              EditableText(
                                controller: _input,
                                focusNode: _focus,
                                style: MeetifyyFonts.interStyle(size: 14.5, color: CampusPalette.onDarkButton),
                                cursorColor: CampusPalette.onDarkButton,
                                selectionColor: const Color.fromRGBO(255, 255, 255, 0.30),
                                backgroundCursorColor: colors.bgSoft,
                                selectionControls: materialTextSelectionHandleControls,
                                contextMenuBuilder: (ctx, editable) =>
                                    AdaptiveTextSelectionToolbar.editableText(editableTextState: editable),
                                onChanged: (v) {
                                  setState(() {});
                                  ref.read(crewSearchProvider.notifier).setQuery(v);
                                },
                              ),
                            ],
                          ),
                        ),
                        if (search.updating)
                          const Padding(padding: EdgeInsets.only(right: 6), child: MeetifyySpinner(size: 15)),
                        if (_input.text.isNotEmpty)
                          CampusCircleButton(
                            icon: MeetifyyIcons.x,
                            semanticLabel: 'Clear search',
                            size: 32,
                            fill: const Color(0x00000000),
                            iconColor: CampusPalette.onDarkButtonMuted,
                            onTap: () {
                              _input.clear();
                              setState(() {});
                              ref.read(crewSearchProvider.notifier).setQuery('');
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottom: CrewTabPills<CrewTab>(
              items: tabs,
              selected: search.tab,
              label: (t) => t.label(collegeName: collegeName),
              onSelect: (t) => ref.read(crewSearchProvider.notifier).setTab(t),
            ),
          ),

          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                CrewSpace.gutter,
                CrewSpace.gutter + 4,
                CrewSpace.gutter,
                math.max(bottomInset, kbInset) + 24,
              ),
              children: [
                Text(sectionLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: campusHeading(20, colors.textMain)),
                const SizedBox(height: CrewSpace.titleToList),
                if (loading)
                  const Column(
                    children: [
                      CrewCardSkeleton(),
                      SizedBox(height: CrewSpace.item),
                      CrewCardSkeleton(),
                      SizedBox(height: CrewSpace.item),
                      CrewCardSkeleton(),
                    ],
                  )
                else if (search.error != null && items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Column(
                      children: [
                        MeetifyyIcon(
                          MeetifyyIcons.alertCircle,
                          size: 24,
                          color: colors.textMuted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Couldn’t search right now',
                          style: MeetifyyFonts.interStyle(
                            size: 15,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          retryHint(search.error),
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 14),
                        ActionButton(
                          label: 'Try again',
                          tone: ActionButtonTone.secondary,
                          onPressed: () =>
                              ref.read(crewSearchProvider.notifier).retry(),
                        ),
                      ],
                    ),
                  )
                else if (items.isEmpty)
                  CampusEmptyCard(
                    boxed: false,
                    icon: q.isNotEmpty ? MeetifyyIcons.search : MeetifyyIcons.activity,
                    text: q.isNotEmpty ? 'No activities match “$q”.' : 'Nothing here yet.',
                  )
                else
                  AnimatedOpacity(
                    opacity: search.updating ? 0.6 : 1.0,
                    duration: const Duration(milliseconds: 160),
                    child: Column(
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          if (i > 0) const SizedBox(height: CrewSpace.item),
                          CrewCard(
                            activity: items[i],
                            onTap: () => unawaited(
                              context.openPage(Routes.activity(items[i].id), effect: PageEffect.none),
                            ),
                          ),
                        ],
                        if (search.tab == CrewTab.all &&
                            q.isNotEmpty &&
                            search.hasMore) ...[
                          const SizedBox(height: 16),
                          Center(
                            child: ActionButton(
                              label: search.loadingMore
                                  ? 'Loading…'
                                  : 'Show more',
                              tone: ActionButtonTone.secondary,
                              onPressed: search.loadingMore
                                  ? null
                                  : () => unawaited(
                                        ref
                                            .read(crewSearchProvider.notifier)
                                            .loadMoreRemote(),
                                      ),
                            ),
                          ),
                        ],
                      ],
                    ),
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
