import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/user_avatar.dart';
import '../application/instant_match_controller.dart';
import '../application/searching_now_controller.dart';
import '../domain/match_constants.dart';
import '../domain/unread_rules.dart';
import 'art/campus_map.dart';
import 'art/im_icons.dart';

const List<String> _searchingLines = <String>[
  'Looking around campus',
  'Checking who is free',
  'Lining up the best fit',
  'Still looking',
];

/// Global Instant Match bottom sheet (`InstantMatchSheet.jsx`).
class InstantMatchSheetOverlay extends ConsumerStatefulWidget {
  const InstantMatchSheetOverlay({super.key});

  @override
  ConsumerState<InstantMatchSheetOverlay> createState() =>
      _InstantMatchSheetOverlayState();
}

class _InstantMatchSheetOverlayState
    extends ConsumerState<InstantMatchSheetOverlay> {
  bool _showRosterList = false;
  double _dragOffset = 0;
  bool _dragging = false;
  final TextEditingController _detailCtrl = TextEditingController();
  final FocusNode _detailFocus = FocusNode();

  @override
  void dispose() {
    _detailCtrl.dispose();
    _detailFocus.dispose();
    super.dispose();
  }

  void _onSheetDragStart(DragStartDetails _) {
    setState(() => _dragging = true);
  }

  void _onSheetDragUpdate(DragUpdateDetails details) {
    final next = (_dragOffset + details.delta.dy).clamp(0.0, 420.0);
    if (next != _dragOffset) {
      setState(() => _dragOffset = next);
    }
  }

  void _onSheetDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final shouldClose = _dragOffset > 110 || velocity > 550;
    setState(() {
      _dragging = false;
      _dragOffset = 0;
    });
    if (shouldClose) {
      unawaited(HapticFeedback.selectionClick());
      setState(() => _showRosterList = false);
      ref.read(instantMatchProvider.notifier).closeSheet();
    }
  }

  void _onSheetDragCancel() {
    if (_dragging || _dragOffset != 0) {
      setState(() {
        _dragging = false;
        _dragOffset = 0;
      });
    }
  }

  Future<void> _confirmRequestMatch(SearchingNowEntry person) async {
    final spec = getMatchActivity(person.activity);
    final handle = person.user.username.isNotEmpty
        ? '@${person.user.username}'
        : person.user.firstName;
    final ok = await showConfirmSheet(
      context: context,
      title: 'Send a match request to $handle?',
      description:
          "They want to ${spec.verb}. If they accept, you're matched. If not, your search carries on.",
      confirmText: 'Send request',
    );
    if (!ok || !mounted) return;
    final sent = await ref
        .read(instantMatchProvider.notifier)
        .requestDirectMatch(person);
    if (sent && mounted) {
      setState(() => _showRosterList = false);
    }
  }

  Future<void> _confirmLeaveMatch(InstantMatchState im) async {
    final name = im.matchedPartner?.firstName ?? 'your match';
    final ok = await showConfirmSheet(
      context: context,
      title: 'Leave this match?',
      description:
          'You and $name will no longer be connected, and this Instant Match chat will end for both of you.',
      confirmText: 'Leave & find someone new',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(instantMatchProvider.notifier).leaveMatch();
  }

  @override
  Widget build(BuildContext context) {
    final im = ref.watch(instantMatchProvider);
    if (!im.sheetOpen) return const SizedBox.shrink();

    final colors = context.colors;
    final media = MediaQuery.of(context);
    final topInset = media.viewPadding.top;
    final bottomInset = media.viewPadding.bottom;
    final kbInset = KeyboardInset.of(context);
    final maxHeight = math.min(
      media.size.height * 0.88,
      math.max(320.0, media.size.height - kbInset - topInset - 16),
    );

    if (_detailCtrl.text != im.optionalDetail && !_detailFocus.hasFocus) {
      _detailCtrl.text = im.optionalDetail;
    }

    final panel = im.sheetPanel;
    final showStepProgress = panel == InstantMatchSheetPanel.form &&
        im.step != InstantMatchStep.people &&
        im.step != InstantMatchStep.searching;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showRosterList) {
          setState(() => _showRosterList = false);
          return;
        }
        ref.read(instantMatchProvider.notifier).handleSheetBack();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Dimmed scrim.
          GestureDetector(
            onTap: () {
              setState(() => _showRosterList = false);
              ref.read(instantMatchProvider.notifier).closeSheet();
            },
            child: const ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.54)),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedContainer(
              duration: _dragging
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(0, _dragOffset - kbInset, 0),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 560,
                  maxHeight: maxHeight,
                ),
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: colors.bgWhite,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    border: Border(
                      top: BorderSide(color: colors.borderLight),
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color.fromRGBO(0, 0, 0, 0.22),
                        blurRadius: 28,
                        offset: Offset(0, -6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Native drag-to-dismiss handle + header gesture region.
                      GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onVerticalDragStart: _onSheetDragStart,
                        onVerticalDragUpdate: _onSheetDragUpdate,
                        onVerticalDragEnd: _onSheetDragEnd,
                        onVerticalDragCancel: _onSheetDragCancel,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                margin: const EdgeInsets.only(top: 10, bottom: 8),
                                decoration: BoxDecoration(
                                  color: colors.border,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                              child: Row(
                          children: [
                            if (_showRosterList || showStepProgress)
                              Pressable(
                                onTap: () {
                                  if (_showRosterList) {
                                    setState(() => _showRosterList = false);
                                  } else {
                                    ref
                                        .read(instantMatchProvider.notifier)
                                        .handleSheetBack();
                                  }
                                },
                                semanticLabel: 'Back',
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: colors.bgSoft,
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.chevronLeft,
                                    size: 18,
                                    color: colors.textMain,
                                  ),
                                ),
                              )
                            else
                              const SizedBox(width: 34),
                            const SizedBox(width: 10),
                            Expanded(
                              child: showStepProgress
                                  ? _StepProgressBar(
                                      step: im.step,
                                      hasDetails: getMatchActivity(
                                        im.selectedActivity,
                                      ).hasDetailStep,
                                    )
                                  : Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        MatchMark(
                                          size: 18,
                                          color: colors.primary,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          _showRosterList
                                              ? 'Searching now'
                                              : 'Instant Match',
                                          style: MeetifyyFonts.interStyle(
                                            size: 16,
                                            weight: FontWeight.w700,
                                            color: colors.textMain,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                            const SizedBox(width: 10),
                            Pressable(
                              onTap: () {
                                setState(() => _showRosterList = false);
                                ref
                                    .read(instantMatchProvider.notifier)
                                    .closeSheet();
                              },
                              semanticLabel: 'Close Instant Match',
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: colors.bgSoft,
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: MeetifyyIcon(
                                  MeetifyyIcons.x,
                                  size: 16,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (im.error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: colors.danger.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              im.error!,
                              style: MeetifyyFonts.interStyle(
                                size: 12.8,
                                weight: FontWeight.w500,
                                color: colors.danger,
                              ),
                            ),
                          ),
                        ),

                      Flexible(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            18,
                            0,
                            18,
                            (kbInset > 0 ? 16 : bottomInset + 20),
                          ),
                          child: _buildPanelBody(context, im, panel),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPanelBody(
    BuildContext context,
    InstantMatchState im,
    InstantMatchSheetPanel panel,
  ) {
    if (im.restoring &&
        im.step != InstantMatchStep.searching &&
        im.step != InstantMatchStep.people) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            Skeleton(width: double.infinity, height: 140, radius: 18),
            SizedBox(height: 14),
            Skeleton(width: 200, height: 18, radius: 8),
            SizedBox(height: 10),
            Skeleton(width: double.infinity, height: 48, radius: 999),
          ],
        ),
      );
    }

    if (panel == InstantMatchSheetPanel.matched) {
      return _MatchedHubPanel(
        im: im,
        onOpenChat: () =>
            ref.read(instantMatchProvider.notifier).openMatchChat(),
        onFindNew: () => unawaited(_confirmLeaveMatch(im)),
      );
    }

    if (panel == InstantMatchSheetPanel.ended) {
      return _EndedHubPanel(
        im: im,
        onFindNew: () => unawaited(
          ref
              .read(instantMatchProvider.notifier)
              .leaveMatch(alreadyEnded: true),
        ),
      );
    }

    if (_showRosterList) {
      return _PeopleRosterList(
        onRequest: (person) => unawaited(_confirmRequestMatch(person)),
        onEmptyAutoReturn: () {
          if (mounted && _showRosterList) {
            setState(() => _showRosterList = false);
          }
        },
      );
    }

    return switch (im.step) {
      InstantMatchStep.people => _PeopleEntryStep(
          onFindMatch: () =>
              ref.read(instantMatchProvider.notifier).startPlanningFromPeople(),
          onOpenList: () => setState(() => _showRosterList = true),
        ),
      InstantMatchStep.activity => _ActivityStep(
          selected: im.selectedActivity,
          onSelect: (id) =>
              ref.read(instantMatchProvider.notifier).selectActivity(id),
        ),
      InstantMatchStep.time => _TimeStep(
          activityId: im.selectedActivity,
          selected: im.selectedTime,
          onSelect: (id) =>
              ref.read(instantMatchProvider.notifier).selectTime(id),
        ),
      InstantMatchStep.details => _DetailsStep(
          activityId: im.selectedActivity,
          controller: _detailCtrl,
          focusNode: _detailFocus,
          onChanged: (v) =>
              ref.read(instantMatchProvider.notifier).setOptionalDetail(v),
          onNext: () =>
              ref.read(instantMatchProvider.notifier).nextFromDetails(),
        ),
      InstantMatchStep.location => _LocationStep(
          im: im,
          onSelectArea: (a) =>
              ref.read(instantMatchProvider.notifier).selectArea(a),
          onToggleGps: (v) => unawaited(
            ref.read(instantMatchProvider.notifier).toggleGps(v),
          ),
          onStartSearch: () => unawaited(
            ref.read(instantMatchProvider.notifier).startSearch(),
          ),
        ),
      InstantMatchStep.searching => _SearchingStep(
          im: im,
          onOpenList: () => setState(() => _showRosterList = true),
          onCancelSearch: () => unawaited(
            ref.read(instantMatchProvider.notifier).cancelSearch(),
          ),
          onBackground: () =>
              ref.read(instantMatchProvider.notifier).closeSheet(),
        ),
    };
  }
}

class _StepProgressBar extends StatelessWidget {
  const _StepProgressBar({required this.step, required this.hasDetails});

  final InstantMatchStep step;
  final bool hasDetails;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final total = hasDetails ? 4 : 3;
    final current = switch (step) {
      InstantMatchStep.activity => 1,
      InstantMatchStep.time => 2,
      InstantMatchStep.details => 3,
      InstantMatchStep.location => hasDetails ? 4 : 3,
      _ => 1,
    };
    return Row(
      children: [
        for (var i = 1; i <= total; i++) ...[
          if (i > 1) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              height: 4,
              decoration: BoxDecoration(
                color: i <= current ? colors.primary : colors.bgSoft,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PeopleEntryStep extends ConsumerWidget {
  const _PeopleEntryStep({
    required this.onFindMatch,
    required this.onOpenList,
  });

  final VoidCallback onFindMatch;
  final VoidCallback onOpenList;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final roster = ref.watch(searchingNowProvider);
    final count = roster.people.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CampusMapScene(
          mode: count > 0
              ? CampusMapSceneMode.roster
              : CampusMapSceneMode.empty,
          rosterAreas: [for (final p in roster.people) p.area],
          height: 168,
        ),
        const SizedBox(height: 16),
        Text(
          'Find someone free right now',
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Pick what you want to do and get paired with a verified student on campus.',
          style: MeetifyyFonts.interStyle(
            size: 13.5,
            height: 1.4,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 14),
        if (roster.loading && !roster.loaded)
          const Skeleton(width: double.infinity, height: 54, radius: 14)
        else if (roster.error != null && roster.people.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    roster.error!,
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      color: colors.textMuted,
                    ),
                  ),
                ),
                Pressable(
                  onTap: () => unawaited(
                    ref.read(searchingNowProvider.notifier).refresh(),
                  ),
                  semanticLabel: 'Refresh roster',
                  child: Text(
                    'Retry',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: FontWeight.w700,
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (count > 0)
          _PeopleSummaryRow(people: roster.people, onTap: onOpenList)
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              'Nobody yet — start a search and be first in line.',
              style: MeetifyyFonts.interStyle(
                size: 13.2,
                color: colors.textMuted,
              ),
            ),
          ),
        const SizedBox(height: 18),
        ActionButton(
          label: 'Find my match',
          tone: ActionButtonTone.primary,
          onPressed: onFindMatch,
        ),
      ],
    );
  }
}

class _PeopleSummaryRow extends StatelessWidget {
  const _PeopleSummaryRow({required this.people, required this.onTap});

  final List<SearchingNowEntry> people;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shown = people.take(5).toList();
    final who = people.length == 1
        ? '${people.first.user.firstName} is searching right now'
        : '${people.first.user.firstName} and ${people.length - 1} other${people.length - 1 == 1 ? '' : 's'} searching';
    const size = 28.0;
    const step = 20.0;
    return Pressable(
      onTap: onTap,
      semanticLabel: '$who. View list',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.bgSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.borderLight),
        ),
        child: Row(
          children: [
            SizedBox(
              width: size + (shown.length - 1) * step,
              height: size,
              child: Stack(
                children: [
                  for (var i = 0; i < shown.length; i++)
                    Positioned(
                      left: i * step,
                      child: Container(
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.bgSoft, width: 2),
                        ),
                        child: ClipOval(
                          child: UserAvatar(
                            avatar: shown[i].user.avatar,
                            name: shown[i].user.displayName,
                            size: size - 4,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                who,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(
                  size: 13.2,
                  weight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
            MeetifyyIcon(
              MeetifyyIcons.chevronRight,
              size: 17,
              color: colors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _PeopleRosterList extends ConsumerWidget {
  const _PeopleRosterList({
    required this.onRequest,
    required this.onEmptyAutoReturn,
  });

  final ValueChanged<SearchingNowEntry> onRequest;
  final VoidCallback onEmptyAutoReturn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final roster = ref.watch(searchingNowProvider);
    if (roster.loaded && roster.people.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onEmptyAutoReturn());
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < roster.people.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _RosterRow(
            entry: roster.people[i],
            onRequest: () => onRequest(roster.people[i]),
          ),
        ],
        if (roster.people.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(
              'No one else is searching right now.',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14,
                color: colors.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}

class _RosterRow extends StatelessWidget {
  const _RosterRow({required this.entry, required this.onRequest});

  final SearchingNowEntry entry;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final act = getMatchActivity(entry.activity);
    final area = getMatchAreaLabel(entry.area);
    final sub = [
      act.label,
      if (entry.optionalDetail != null && entry.optionalDetail!.isNotEmpty)
        entry.optionalDetail!,
      ?area,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.borderLight),
      ),
      child: Row(
        children: [
          UserAvatar(
            avatar: entry.user.avatar,
            name: entry.user.displayName,
            size: 42,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 14.5,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 12.4,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Pressable(
            onTap: onRequest,
            semanticLabel: 'Request match with ${entry.user.firstName}',
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primary,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const MatchMark(size: 18, color: Color(0xFFFFFFFF)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityStep extends StatelessWidget {
  const _ActivityStep({required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final cols = MediaQuery.sizeOf(context).width >= 420 ? 4 : 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What do you feel like doing?',
          style: MeetifyyFonts.interStyle(
            size: 18.5,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 14),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.05,
          ),
          itemCount: matchActivities.length,
          itemBuilder: (context, index) {
            final spec = matchActivities[index];
            final active = selected == spec.id;
            final ink = spec.ink(dark: colors.isDark);
            final wash = spec.wash(dark: colors.isDark);
            return Pressable(
              onTap: () => onSelect(spec.id),
              pressedScale: 0.96,
              semanticLabel: spec.label,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: active ? wash : colors.bgSoft,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active ? ink : colors.borderLight,
                    width: active ? 1.6 : 1,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: wash,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: ImActivityIcon(
                        activityId: spec.id,
                        size: 20,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      spec.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.6,
                        weight: FontWeight.w600,
                        color: active ? ink : colors.textMain,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _TimeStep extends StatelessWidget {
  const _TimeStep({
    required this.activityId,
    required this.selected,
    required this.onSelect,
  });

  final String? activityId;
  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CampusMapScene(
          mode: CampusMapSceneMode.plan,
          warmToday: selected == 'today',
          height: 128,
        ),
        const SizedBox(height: 14),
        Text(
          'When are you free?',
          style: MeetifyyFonts.interStyle(
            size: 18.5,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < matchTimePreferences.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          Builder(
            builder: (context) {
              final t = matchTimePreferences[i];
              final active = selected == t.id;
              return Pressable(
                onTap: () => onSelect(t.id),
                semanticLabel: '${t.label}. ${t.subtitle}',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: active
                        ? colors.primary.withValues(alpha: 0.10)
                        : colors.bgSoft,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active ? colors.primary : colors.borderLight,
                      width: active ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      MeetifyyIcon(
                        MeetifyyIcons.clock,
                        size: 18,
                        color: active ? colors.primary : colors.textMuted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.label,
                              style: MeetifyyFonts.interStyle(
                                size: 15,
                                weight: FontWeight.w700,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              t.subtitle,
                              style: MeetifyyFonts.interStyle(
                                size: 12.6,
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      MeetifyyIcon(
                        MeetifyyIcons.chevronRight,
                        size: 16,
                        color: colors.textMuted,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _DetailsStep extends StatelessWidget {
  const _DetailsStep({
    required this.activityId,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onNext,
  });

  final String? activityId;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spec = getMatchActivity(activityId);
    final remaining = optionalDetailMax - controller.text.length;
    final hasText = controller.text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          spec.detailPrompt ?? 'Any quick detail?',
          style: MeetifyyFonts.interStyle(
            size: 18.5,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Optional — helps pair you with someone looking for the same thing.',
          style: MeetifyyFonts.interStyle(
            size: 13.2,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.borderLight),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (controller.text.isEmpty)
                IgnorePointer(
                  child: Text(
                    spec.detailPlaceholder ?? 'Add a short note…',
                    style: MeetifyyFonts.interStyle(
                      size: 15,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              EditableText(
                controller: controller,
                focusNode: focusNode,
                style: MeetifyyFonts.interStyle(
                  size: 15,
                  color: colors.textMain,
                ),
                cursorColor: colors.primary,
                backgroundCursorColor: colors.bgSoft,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(optionalDetailMax),
                ],
                selectionControls: materialTextSelectionHandleControls,
                contextMenuBuilder: (ctx, editable) =>
                    AdaptiveTextSelectionToolbar.editableText(
                  editableTextState: editable,
                ),
                onChanged: onChanged,
                onSubmitted: (_) => onNext(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '$remaining left',
            style: MeetifyyFonts.interStyle(
              size: 11.8,
              weight: FontWeight.w600,
              color: remaining <= 10 ? colors.danger : colors.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 14),
        ActionButton(
          label: hasText ? 'Next' : 'Skip',
          tone: hasText ? ActionButtonTone.primary : ActionButtonTone.secondary,
          onPressed: onNext,
        ),
      ],
    );
  }
}

class _LocationStep extends StatelessWidget {
  const _LocationStep({
    required this.im,
    required this.onSelectArea,
    required this.onToggleGps,
    required this.onStartSearch,
  });

  final InstantMatchState im;
  final ValueChanged<String> onSelectArea;
  final ValueChanged<bool> onToggleGps;
  final VoidCallback onStartSearch;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isOutdoor =
        classifyMatchActivity(im.selectedActivity) == MatchActivityCategory.outdoor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CampusMapScene(
          mode: CampusMapSceneMode.plan,
          selectedArea: im.selectedArea,
          warmToday: im.selectedTime == 'today',
          height: 136,
        ),
        const SizedBox(height: 14),
        Text(
          'Where on campus?',
          style: MeetifyyFonts.interStyle(
            size: 18.5,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final area in matchCampusAreas)
              Pressable(
                onTap: () => onSelectArea(area.id),
                semanticLabel: area.label,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: im.selectedArea == area.id
                        ? colors.primary
                        : colors.bgSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: im.selectedArea == area.id
                          ? colors.primary
                          : colors.borderLight,
                    ),
                  ),
                  child: Text(
                    area.label,
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: FontWeight.w600,
                      color: im.selectedArea == area.id
                          ? const Color(0xFFFFFFFF)
                          : colors.textMain,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        // GPS proximity toggle row (highlighted when outdoor).
        Pressable(
          onTap: im.gpsLoading ? null : () => onToggleGps(!im.useGps),
          semanticLabel: 'Use my location for nearby matching',
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: (isOutdoor || im.useGps)
                    ? colors.primary
                    : colors.borderLight,
                width: (isOutdoor || im.useGps) ? 1.4 : 1,
              ),
            ),
            child: Row(
              children: [
                MeetifyyIcon(
                  MeetifyyIcons.mapPin,
                  size: 18,
                  color: im.useGps ? colors.primary : colors.textMuted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Use my location',
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                      Text(
                        im.gpsLoading
                            ? 'Locating…'
                            : (im.gpsCoords != null
                                ? 'Location ready for nearby matching'
                                : (im.gpsError ??
                                    'Prefer students close to you')),
                        maxLines: 2,
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          color: im.gpsError != null
                              ? colors.danger
                              : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 42,
                  height: 24,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: im.useGps ? colors.primary : colors.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment:
                      im.useGps ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        ActionButton(
          label: im.busy ? 'Starting…' : 'Find my match',
          tone: ActionButtonTone.primary,
          onPressed: im.busy ? null : onStartSearch,
        ),
      ],
    );
  }
}

class _SearchingStep extends ConsumerWidget {
  const _SearchingStep({
    required this.im,
    required this.onOpenList,
    required this.onCancelSearch,
    required this.onBackground,
  });

  final InstantMatchState im;
  final VoidCallback onOpenList;
  final VoidCallback onCancelSearch;
  final VoidCallback onBackground;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final roster = ref.watch(searchingNowProvider);
    final spec = getMatchActivity(im.selectedActivity);
    final time = getMatchTime(im.selectedTime);
    final area = getMatchAreaLabel(im.selectedArea);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CampusMapScene(mode: CampusMapSceneMode.search, height: 168),
        const SizedBox(height: 14),
        Text(
          'Finding someone for ${spec.label.toLowerCase()}',
          style: MeetifyyFonts.interStyle(
            size: 18.5,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: _RotatingStatusLine(
                reconnecting: !im.socketConnected,
              ),
            ),
            const SizedBox(width: 8),
            _ElapsedReadout(startedAtMs: im.queuedAtMs),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _SearchChip(label: spec.label),
            _SearchChip(label: time.label),
            if (area != null) _SearchChip(label: area),
            if (im.optionalDetail.trim().isNotEmpty)
              _SearchChip(label: im.optionalDetail.trim()),
          ],
        ),
        if (roster.people.isNotEmpty) ...[
          const SizedBox(height: 14),
          _PeopleSummaryRow(people: roster.people, onTap: onOpenList),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Pressable(
              onTap: im.busy ? null : onCancelSearch,
              semanticLabel: 'Cancel search',
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.border),
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(
                  MeetifyyIcons.x,
                  size: 18,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ActionButton(
                label: 'Search in background',
                tone: ActionButtonTone.primary,
                onPressed: onBackground,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SearchChip extends StatelessWidget {
  const _SearchChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.borderLight),
      ),
      child: Text(
        label,
        style: MeetifyyFonts.interStyle(
          size: 12.2,
          weight: FontWeight.w600,
          color: colors.textMain,
        ),
      ),
    );
  }
}

class _RotatingStatusLine extends StatefulWidget {
  const _RotatingStatusLine({required this.reconnecting});

  final bool reconnecting;

  @override
  State<_RotatingStatusLine> createState() => _RotatingStatusLineState();
}

class _RotatingStatusLineState extends State<_RotatingStatusLine> {
  Timer? _timer;
  int _idx = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 3200), (_) {
      if (mounted) setState(() => _idx = (_idx + 1) % _searchingLines.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Text(
      widget.reconnecting
          ? 'Reconnecting. Your place is held.'
          : _searchingLines[_idx],
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeetifyyFonts.interStyle(
        size: 13.8,
        weight: FontWeight.w600,
        color: colors.textMuted,
      ),
    );
  }
}

class _ElapsedReadout extends StatefulWidget {
  const _ElapsedReadout({required this.startedAtMs});

  final int? startedAtMs;

  @override
  State<_ElapsedReadout> createState() => _ElapsedReadoutState();
}

class _ElapsedReadoutState extends State<_ElapsedReadout> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final start = widget.startedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    final secs = math.max(
      0,
      (DateTime.now().millisecondsSinceEpoch - start) ~/ 1000,
    );
    final m = secs ~/ 60;
    final s = (secs % 60).toString().padLeft(2, '0');
    return Text(
      '$m:$s',
      style: MeetifyyFonts.interStyle(
        size: 13,
        weight: FontWeight.w600,
        color: context.colors.textMuted,
      ),
    );
  }
}

class _MatchedHubPanel extends StatelessWidget {
  const _MatchedHubPanel({
    required this.im,
    required this.onOpenChat,
    required this.onFindNew,
  });

  final InstantMatchState im;
  final VoidCallback onOpenChat;
  final VoidCallback onFindNew;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final partner = im.matchedPartner;
    final partnerName = partner?.firstName ?? 'your match';
    final act = getMatchActivity(im.chat?.activity ?? im.recentMatch?.activity);
    final exp = im.chat?.expiresAtMs ?? im.recentMatch?.expiresAtMs;
    final remaining = exp == null
        ? const Duration(hours: 24)
        : Duration(milliseconds: exp - DateTime.now().millisecondsSinceEpoch);
    final unreadLabel = im.unreadCount > 9 ? '9+' : '${im.unreadCount}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CampusMapScene(
          mode: CampusMapSceneMode.meet,
          height: 140,
          overlayChild: Center(
            child: UserAvatar(
              avatar: partner?.avatar,
              name: partner?.displayName ?? 'Match',
              size: 72,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'You and $partnerName',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${act.label} · ${formatMatchRemaining(remaining)} left',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 13.5,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 18),
        Pressable(
          onTap: onOpenChat,
          semanticLabel: 'Open chat',
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(999),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MeetifyyIcon(
                  MeetifyyIcons.messageCircle,
                  size: 18,
                  color: Color(0xFFFFFFFF),
                ),
                const SizedBox(width: 8),
                Text(
                  'Open chat',
                  style: MeetifyyFonts.interStyle(
                    size: 15,
                    weight: FontWeight.w700,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
                if (im.unreadCount > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      unreadLabel,
                      style: MeetifyyFonts.interStyle(
                        size: 11.5,
                        weight: FontWeight.w700,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        ActionButton(
          label: im.leaving ? 'Leaving…' : 'Find someone new',
          tone: ActionButtonTone.secondary,
          onPressed: im.leaving ? null : onFindNew,
        ),
      ],
    );
  }
}

class _EndedHubPanel extends StatelessWidget {
  const _EndedHubPanel({required this.im, required this.onFindNew});

  final InstantMatchState im;
  final VoidCallback onFindNew;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final reason = switch (im.chat?.endReason) {
      InstantMatchEndReason.theyLeft => 'The other student left this match.',
      InstantMatchEndReason.expired => 'Your 24-hour Instant Match window ended.',
      InstantMatchEndReason.youLeft => 'You left this match.',
      null => 'This Instant Match has ended.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CampusMapScene(mode: CampusMapSceneMode.ended, height: 136),
        const SizedBox(height: 14),
        Text(
          'Match ended',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          reason,
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 13.8,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 18),
        ActionButton(
          label: 'Find someone new',
          tone: ActionButtonTone.primary,
          onPressed: onFindNew,
        ),
      ],
    );
  }
}
