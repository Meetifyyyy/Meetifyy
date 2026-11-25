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
import '../domain/crew_tabs.dart';
import '../widgets/crew_card.dart';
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

    final topInset = MediaQuery.viewPaddingOf(context).top;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final kbInset = KeyboardInset.of(context);

    final q = search.query.trim();
    final sectionLabel = q.isNotEmpty
        ? 'Results for “$q”'
        : (search.tab == CrewTab.all
            ? 'Activities for you'
            : search.tab.label(collegeName: collegeName));

    final screenBg = colors.surfaceScreen(MediaQuery.sizeOf(context).width);
    return ColoredBox(
      color: screenBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sticky header.
          Container(
            padding: EdgeInsets.fromLTRB(12, topInset + 10, 12, 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.borderLight)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Back to Crew',
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 21,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: colors.borderLight),
                        ),
                        child: Row(
                          children: [
                            MeetifyyIcon(
                              MeetifyyIcons.search,
                              size: 18,
                              color: colors.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  if (_input.text.isEmpty)
                                    IgnorePointer(
                                      child: Text(
                                        'Search activities',
                                        style: MeetifyyFonts.interStyle(
                                          size: 14.5,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                    ),
                                  EditableText(
                                    controller: _input,
                                    focusNode: _focus,
                                    style: MeetifyyFonts.interStyle(
                                      size: 14.5,
                                      color: colors.textMain,
                                    ),
                                    cursorColor: colors.primary,
                                    backgroundCursorColor: colors.bgSoft,
                                    selectionControls:
                                        materialTextSelectionHandleControls,
                                    contextMenuBuilder: (ctx, editable) =>
                                        AdaptiveTextSelectionToolbar.editableText(
                                      editableTextState: editable,
                                    ),
                                    onChanged: (v) {
                                      setState(() {});
                                      ref
                                          .read(crewSearchProvider.notifier)
                                          .setQuery(v);
                                    },
                                  ),
                                ],
                              ),
                            ),
                            if (search.updating)
                              const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: MeetifyySpinner(size: 15),
                              ),
                            if (_input.text.isNotEmpty)
                              Pressable(
                                onTap: () {
                                  _input.clear();
                                  setState(() {});
                                  ref
                                      .read(crewSearchProvider.notifier)
                                      .setQuery('');
                                },
                                semanticLabel: 'Clear search',
                                child: SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: Center(
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.x,
                                      size: 16,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: tabs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, index) {
                      final t = tabs[index];
                      final active = search.tab == t;
                      return Pressable(
                        onTap: () =>
                            ref.read(crewSearchProvider.notifier).setTab(t),
                        semanticLabel: t.label(collegeName: collegeName),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          decoration: BoxDecoration(
                            color: active ? colors.primary : colors.bgSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            t.label(collegeName: collegeName),
                            style: MeetifyyFonts.interStyle(
                              size: 12.2,
                              weight: FontWeight.w600,
                              color: active
                                  ? const Color(0xFFFFFFFF)
                                  : colors.textMuted,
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

          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                math.max(bottomInset, kbInset) + 24,
              ),
              children: [
                Text(
                  sectionLabel,
                  style: MeetifyyFonts.interStyle(
                    size: 12.8,
                    weight: FontWeight.w600,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                if (loading)
                  const Column(
                    children: [
                      CrewCardSkeleton(),
                      SizedBox(height: 12),
                      CrewCardSkeleton(),
                      SizedBox(height: 12),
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
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 56),
                    child: Column(
                      children: [
                        MeetifyyIcon(
                          MeetifyyIcons.activity,
                          size: 24,
                          color: colors.textMuted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          q.isNotEmpty
                              ? 'No activities match'
                              : 'Nothing here yet',
                          style: MeetifyyFonts.interStyle(
                            size: 15,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  AnimatedOpacity(
                    opacity: search.updating ? 0.6 : 1.0,
                    duration: const Duration(milliseconds: 160),
                    child: Column(
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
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
    );
  }
}
