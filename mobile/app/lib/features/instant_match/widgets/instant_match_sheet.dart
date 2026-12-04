import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/app_router.dart' show rootNavigatorKey;
import '../../../shared/widgets/user_avatar.dart';
import '../application/instant_match_controller.dart';
import '../application/searching_now_controller.dart';
import '../domain/match_constants.dart';
import '../domain/unread_rules.dart';
import '../../../core/session/session_controller.dart';
import '../../campus/campus.dart';
import 'art/im_icons.dart';
import 'im_style.dart';

/// The Instant Match sheet (redesign, 2026-11-27): a violet hero where the
/// Meetifyy mascot hosts each step with a speech bubble (radar rings while
/// searching), and the choices as Campus-style colour blocks and cards.
///
/// It opens as the app's DragSheet (drag to close, dimmed and blurred
/// backdrop, keyboard handling, Back). The controller's `sheetOpen` stays the
/// one source of truth: this widget, mounted in the app-root host, shows the
/// sheet when it turns true and closes it when it turns false; a drag or a
/// tap on the dim calls `closeSheet`, and Back steps back with
/// `handleSheetBack`.
class InstantMatchSheetOverlay extends ConsumerStatefulWidget {
  const InstantMatchSheetOverlay({super.key});

  @override
  ConsumerState<InstantMatchSheetOverlay> createState() => _InstantMatchSheetOverlayState();
}

class _InstantMatchSheetOverlayState extends ConsumerState<InstantMatchSheetOverlay> {
  /// The "Searching now" list is open inside the sheet (shared with Back).
  final ValueNotifier<bool> _roster = ValueNotifier<bool>(false);
  DragSheetController? _sheet;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(instantMatchProvider).sheetOpen) _show();
    });
  }

  @override
  void dispose() {
    _sheet?.close();
    _roster.dispose();
    super.dispose();
  }

  void _show() {
    final nav = rootNavigatorKey.currentContext;
    if (nav == null || _open) return;
    _open = true;
    _roster.value = false;
    unawaited(
      showDragSheet<void>(
        context: nav,
        handle: false,
        scrollable: false,
        semanticLabel: 'Instant Match',
        style: DragSheetStyle(
          padding: EdgeInsets.zero,
          bottomPadding: 0,
          topRadius: 28,
          dialogWidth: 500,
          dialogPadding: EdgeInsets.zero,
          color: CampusPalette.page(nav.colors),
        ),
        onBack: _onBack,
        builder: (ctx) {
          _sheet = DragSheet.of(ctx);
          return _InstantMatchSheetContent(roster: _roster);
        },
      ).then((_) {
        _open = false;
        _sheet = null;
        // Closed by a drag or a tap on the dim.
        if (mounted && ref.read(instantMatchProvider).sheetOpen) {
          ref.read(instantMatchProvider.notifier).closeSheet();
        }
      }),
    );
  }

  /// Back closes the people list, then unwinds the steps; on the first step
  /// the controller closes the sheet, which closes the route below.
  bool _onBack() {
    if (_roster.value) {
      _roster.value = false;
      return true;
    }
    ref.read(instantMatchProvider.notifier).handleSheetBack();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(instantMatchProvider.select((s) => s.sheetOpen), (_, open) {
      if (open && !_open) {
        _show();
      } else if (!open && _open) {
        _sheet?.close();
      }
    });
    return const SizedBox.shrink();
  }
}

class _InstantMatchSheetContent extends ConsumerStatefulWidget {
  const _InstantMatchSheetContent({required this.roster});

  final ValueNotifier<bool> roster;

  @override
  ConsumerState<_InstantMatchSheetContent> createState() => _InstantMatchSheetContentState();
}

class _InstantMatchSheetContentState extends ConsumerState<_InstantMatchSheetContent>
    with KeyboardWatcher {
  final TextEditingController _detailCtrl = TextEditingController();
  final FocusNode _detailFocus = FocusNode();

  bool get _showRosterList => widget.roster.value;
  set _showRosterList(bool v) => widget.roster.value = v;

  void _onRoster() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.roster.addListener(_onRoster);
  }

  @override
  void dispose() {
    widget.roster.removeListener(_onRoster);
    _detailCtrl.dispose();
    _detailFocus.dispose();
    super.dispose();
  }

  Future<void> _confirmRequestMatch(SearchingNowEntry person) async {
    final spec = getMatchActivity(person.activity);
    final handle = person.user.username.isNotEmpty ? '@${person.user.username}' : person.user.firstName;
    final ok = await showConfirmSheet(
      context: context,
      title: 'Send a match request to $handle?',
      description: "They want to ${spec.verb}. If they accept, you're matched. If not, your search carries on.",
      confirmText: 'Send request',
    );
    if (!ok || !mounted) return;
    final sent = await ref.read(instantMatchProvider.notifier).requestDirectMatch(person);
    if (sent && mounted) {
      setState(() => _showRosterList = false);
    }
  }

  Future<void> _confirmLeaveMatch(InstantMatchState im) async {
    final name = im.matchedPartner?.firstName ?? 'your match';
    final ok = await showConfirmSheet(
      context: context,
      title: 'Leave this match?',
      description: 'You and $name will no longer be connected, and this Instant Match chat will end for both of you.',
      confirmText: 'Leave & find someone new',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(instantMatchProvider.notifier).leaveMatch();
  }

  /// What the mascot says and does, from the sheet's actual state: who is
  /// around, what was picked, location, errors, the partner and why a match
  /// ended. The reaction plays whenever the cue key changes.
  ({String cue, String line, MascotExpression expression, ImMascotReaction reaction, bool searching, bool lookAway})
  _mascotCue(InstantMatchState im, InstantMatchSheetPanel panel, SearchingNowState roster) {
    ({String cue, String line, MascotExpression expression, ImMascotReaction reaction, bool searching, bool lookAway})
    c(
      String cue,
      String line,
      MascotExpression e, [
      ImMascotReaction r = ImMascotReaction.none,
      bool searching = false,
      bool lookAway = false,
    ]) => (cue: cue, line: line, expression: e, reaction: r, searching: searching, lookAway: lookAway);

    final partner = im.matchedPartner?.firstName;
    final people = roster.people;
    final first = people.isNotEmpty ? people.first.user.firstName : null;

    if (panel == InstantMatchSheetPanel.matched) {
      if (im.leaving) return c('leaving', 'Okay, wrapping this one up…', MascotExpression.shy);
      if (im.unreadCount > 0) {
        final who = partner ?? 'Your match';
        return c(
          'unread',
          im.unreadCount == 1
              ? '$who sent you a message!'
              : '$who sent you ${im.unreadCount > 9 ? '9+' : im.unreadCount} messages!',
          MascotExpression.playful,
          ImMascotReaction.hop,
        );
      }
      return c(
        'matched',
        partner != null ? 'You and $partner are on! Say hi.' : "You're on! Go say hi.",
        MascotExpression.warm,
        ImMascotReaction.celebrate,
      );
    }
    if (panel == InstantMatchSheetPanel.ended) {
      final line = switch (im.chat?.endReason) {
        InstantMatchEndReason.theyLeft =>
          partner != null ? '$partner had to head off. Next one?' : 'They had to head off. Next one?',
        InstantMatchEndReason.expired => "Time's up on this one. Want another?",
        InstantMatchEndReason.youLeft => 'You left that one. Ready for someone new?',
        null => "That one's over. Want another?",
      };
      return c('ended', line, MascotExpression.shy, ImMascotReaction.none, false, true);
    }
    if (im.error != null) {
      return c('error', 'Hmm, that didn\'t work. Try again?', MascotExpression.shy, ImMascotReaction.none, false, true);
    }
    if (im.restoring && im.step != InstantMatchStep.searching && im.step != InstantMatchStep.people) {
      return c('restoring', 'One sec, catching up…', MascotExpression.neutral);
    }
    if (_showRosterList) {
      return c(
        'roster',
        people.length <= 1 && first != null
            ? '$first is looking too. Say hi!'
            : '${people.length} people are looking. Pick one!',
        MascotExpression.inviting,
        ImMascotReaction.wink,
      );
    }

    final act = getMatchActivity(im.selectedActivity);
    switch (im.step) {
      case InstantMatchStep.people:
        if (roster.loading && !roster.loaded) {
          return c('people-loading', "Let me see who's around…", MascotExpression.neutral);
        }
        if (roster.error != null && people.isEmpty) {
          return c(
            'people-error',
            "I can't see who's around right now.",
            MascotExpression.shy,
            ImMascotReaction.none,
            false,
            true,
          );
        }
        if (people.isEmpty) {
          return c('people-empty', "Nobody's out yet. Be the first!", MascotExpression.warm, ImMascotReaction.wave);
        }
        if (people.length == 1) {
          return c('people-one', '$first is free right now!', MascotExpression.playful, ImMascotReaction.wave);
        }
        return c(
          'people-many',
          '${people.length} people are free right now!',
          MascotExpression.playful,
          ImMascotReaction.wave,
        );
      case InstantMatchStep.activity:
        if (im.selectedActivity != null) {
          return c('activity-picked', '${act.label}? Good pick!', MascotExpression.playful, ImMascotReaction.wink);
        }
        return c('activity', 'What are we doing?', MascotExpression.inviting, ImMascotReaction.wink);
      case InstantMatchStep.time:
        if (im.selectedTime != null) {
          return c('time-picked', '${getMatchTime(im.selectedTime).label} it is!', MascotExpression.playful);
        }
        return c('time', 'When are you free to ${act.verb}?', MascotExpression.inviting);
      case InstantMatchStep.details:
        final typed = im.optionalDetail.trim();
        if (typed.isEmpty) return c('details', 'Tell me a bit more! Or skip it.', MascotExpression.inviting);
        if (optionalDetailMax - im.optionalDetail.length <= 10) {
          return c('details-full', 'Short and sweet works best!', MascotExpression.playful);
        }
        return c('details-typed', 'Ooh, nice. That helps!', MascotExpression.playful, ImMascotReaction.wink);
      case InstantMatchStep.location:
        if (im.busy) return c('location-busy', 'Starting your search…', MascotExpression.playful);
        if (im.gpsLoading) return c('location-gps', 'Finding where you are…', MascotExpression.neutral);
        if (im.gpsError != null) {
          return c(
            'location-gps-error',
            "I couldn't get your location. Pick a spot?",
            MascotExpression.shy,
            ImMascotReaction.none,
            false,
            true,
          );
        }
        final area = getMatchAreaLabel(im.selectedArea);
        if (area != null) {
          return c('location-area-$area', '$area, got it!', MascotExpression.warm, ImMascotReaction.hop);
        }
        if (im.useGps && im.gpsCoords != null) {
          return c('location-near', "Got you! I'll look nearby.", MascotExpression.warm, ImMascotReaction.hop);
        }
        return c('location', 'Where should we meet?', MascotExpression.inviting);
      case InstantMatchStep.searching:
        return c(
          'searching',
          im.connectionLost ? 'Reconnecting. Your spot is held.' : '',
          MascotExpression.playful,
          ImMascotReaction.none,
          true,
        );
    }
  }

  /// Lines the mascot rotates through while searching.
  List<String> _searchingLinesFor(InstantMatchState im, SearchingNowState roster) {
    final act = getMatchActivity(im.selectedActivity);
    final others = roster.people.length;
    final area = getMatchAreaLabel(im.selectedArea);
    return [
      'Looking for someone to ${act.verb}…',
      if (area != null) 'Checking around $area…' else 'Looking around campus…',
      if (others == 1)
        '${roster.people.first.user.firstName} is searching too!'
      else if (others > 1)
        '$others others are searching too!',
      'Lining up the best fit…',
      'Still looking. Hang tight!',
    ];
  }

  @override
  void onKeyboardChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final im = ref.watch(instantMatchProvider);
    final colors = context.colors;

    if (_detailCtrl.text != im.optionalDetail && !_detailFocus.hasFocus) {
      _detailCtrl.text = im.optionalDetail;
    }

    final panel = im.sheetPanel;
    final isDialog = MediaQuery.sizeOf(context).width >= LayoutTokens.compactMaxWidth;
    final showStepProgress =
        panel == InstantMatchSheetPanel.form &&
        !_showRosterList &&
        im.step != InstantMatchStep.people &&
        im.step != InstantMatchStep.searching;
    final canGoBack = _showRosterList || showStepProgress;
    final roster = ref.watch(searchingNowProvider);
    final cue = _mascotCue(im, panel, roster);
    // While the keyboard is up the hero shrinks to its header row.
    final compactHero = keyboardOpen;

    Widget hero(String line) => ImMascotHero(
      cue: cue.cue,
      line: line,
      expression: cue.expression,
      reaction: cue.reaction,
      searching: cue.searching,
      lookAway: cue.lookAway,
      mascotSize: isDialog ? 100 : 92,
      gap: isDialog ? 14 : 10,
    );

    return ImAccent(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The violet hero is the sheet's drag handle: a drag there always
          // moves the sheet, even with the content scrolled.
          DragSheetHandle(
            child: ImHeroBlock(
              padding: isDialog
                  ? const EdgeInsets.fromLTRB(22, 18, 22, 22)
                  : const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!isDialog)
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(top: 10, bottom: 8),
                        decoration: BoxDecoration(
                          color: const Color(0x66FFFFFF),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      if (canGoBack)
                        ImHeroButton(
                          icon: MeetifyyIcons.chevronLeft,
                          semanticLabel: 'Back',
                          onTap: () {
                            if (_showRosterList) {
                              setState(() => _showRosterList = false);
                            } else {
                              ref.read(instantMatchProvider.notifier).handleSheetBack();
                            }
                          },
                        )
                      else
                        const SizedBox(width: 38),
                      const SizedBox(width: 10),
                      Expanded(
                        child: showStepProgress
                            ? _StepProgressBar(
                                step: im.step,
                                hasDetails: getMatchActivity(im.selectedActivity).hasDetailStep,
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const MatchMark(size: 17, color: Color(0xFFFFFFFF)),
                                  const SizedBox(width: 7),
                                  Text(
                                    _showRosterList ? 'Searching now' : 'Instant Match',
                                    style: campusHeading(17, const Color(0xFFFFFFFF)),
                                  ),
                                ],
                              ),
                      ),
                      const SizedBox(width: 10),
                      ImHeroButton(
                        icon: MeetifyyIcons.x,
                        semanticLabel: 'Close Instant Match',
                        onTap: () {
                          setState(() => _showRosterList = false);
                          ref.read(instantMatchProvider.notifier).closeSheet();
                        },
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: compactHero
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: cue.searching && !im.connectionLost
                                ? _RotatingLine(lines: _searchingLinesFor(im, roster), builder: hero)
                                : hero(cue.line),
                          ),
                  ),
                ],
              ),
            ),
          ),
          if (im.error != null)
            Padding(
              padding: EdgeInsets.fromLTRB(isDialog ? 22 : 16, 12, isDialog ? 22 : 16, 0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: colors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  im.error!,
                  style: MeetifyyFonts.interStyle(size: 13, weight: FontWeight.w600, color: colors.danger),
                ),
              ),
            ),
          Flexible(
            child: SingleChildScrollView(
              padding: isDialog
                  ? const EdgeInsets.fromLTRB(22, 20, 22, 24)
                  : const EdgeInsets.fromLTRB(16, 18, 16, 20),
              // The sheet grows and shrinks with its content in
              // one eased motion; the old step fades out under it.
              child: AnimatedSize(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      for (final p in previous) Positioned(left: 0, right: 0, top: 0, child: p),
                      ?current,
                    ],
                  ),
                  child: KeyedSubtree(
                    key: ValueKey('${panel.name}-${im.step.name}-$_showRosterList-${im.restoring}'),
                    child: _buildPanelBody(context, im, panel),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPanelBody(BuildContext context, InstantMatchState im, InstantMatchSheetPanel panel) {
    if (im.restoring && im.step != InstantMatchStep.searching && im.step != InstantMatchStep.people) {
      return const Column(
        children: [
          Skeleton(width: double.infinity, height: 120, radius: 22),
          SizedBox(height: 12),
          Skeleton(width: 200, height: 18, radius: 8),
          SizedBox(height: 12),
          Skeleton(width: double.infinity, height: 54, radius: 999),
        ],
      );
    }

    if (panel == InstantMatchSheetPanel.matched) {
      return _MatchedHubPanel(
        im: im,
        onOpenChat: () => ref.read(instantMatchProvider.notifier).openMatchChat(),
        onFindNew: () => unawaited(_confirmLeaveMatch(im)),
      );
    }
    if (panel == InstantMatchSheetPanel.ended) {
      return _EndedHubPanel(
        im: im,
        onFindNew: () => unawaited(ref.read(instantMatchProvider.notifier).leaveMatch(alreadyEnded: true)),
      );
    }
    if (_showRosterList) {
      return _PeopleRosterList(
        onRequest: (person) => unawaited(_confirmRequestMatch(person)),
        onEmptyAutoReturn: () {
          if (mounted && _showRosterList) setState(() => _showRosterList = false);
        },
      );
    }

    return switch (im.step) {
      InstantMatchStep.people => _PeopleEntryStep(
        onFindMatch: () => ref.read(instantMatchProvider.notifier).startPlanningFromPeople(),
        onOpenList: () => setState(() => _showRosterList = true),
      ),
      InstantMatchStep.activity => _ActivityStep(
        selected: im.selectedActivity,
        onSelect: (id) => ref.read(instantMatchProvider.notifier).selectActivity(id),
      ),
      InstantMatchStep.time => _TimeStep(
        selected: im.selectedTime,
        onSelect: (id) => ref.read(instantMatchProvider.notifier).selectTime(id),
      ),
      InstantMatchStep.details => _DetailsStep(
        activityId: im.selectedActivity,
        controller: _detailCtrl,
        focusNode: _detailFocus,
        onChanged: (v) => ref.read(instantMatchProvider.notifier).setOptionalDetail(v),
        onNext: () => ref.read(instantMatchProvider.notifier).nextFromDetails(),
      ),
      InstantMatchStep.location => _LocationStep(
        im: im,
        onSelectArea: (a) => ref.read(instantMatchProvider.notifier).selectArea(a),
        onToggleGps: (v) => unawaited(ref.read(instantMatchProvider.notifier).toggleGps(v)),
        onStartSearch: () => unawaited(ref.read(instantMatchProvider.notifier).startSearch()),
      ),
      InstantMatchStep.searching => _SearchingStep(
        im: im,
        onOpenList: () => setState(() => _showRosterList = true),
        onCancelSearch: () => unawaited(ref.read(instantMatchProvider.notifier).cancelSearch()),
        onBackground: () => ref.read(instantMatchProvider.notifier).closeSheet(),
      ),
    };
  }
}

/// White segments on the hero, one per planning step.
class _StepProgressBar extends StatelessWidget {
  const _StepProgressBar({required this.step, required this.hasDetails});

  final InstantMatchStep step;
  final bool hasDetails;

  @override
  Widget build(BuildContext context) {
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
              duration: const Duration(milliseconds: 240),
              height: 6,
              decoration: BoxDecoration(
                color: i <= current ? const Color(0xFFFFFFFF) : const Color(0x40FFFFFF),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A step's heading, the same on every step.
class _StepHeading extends StatelessWidget {
  const _StepHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Text(title, style: campusHeading(22, context.colors.textMain)),
  );
}

/// A neutral card with the hairline edge used across Campus and Crew.
BoxDecoration _card(MeetifyyColors colors, {Color? border, double width = 0.8, Color? fill}) => BoxDecoration(
  color: fill ?? CampusPalette.card(colors),
  borderRadius: BorderRadius.circular(22),
  border: Border.all(
    color: border ?? (colors.isDark ? const Color(0x1FFFFFFF) : const Color(0x14000000)),
    width: border == null ? 0.8 : width,
  ),
);

class _PeopleEntryStep extends ConsumerWidget {
  const _PeopleEntryStep({required this.onFindMatch, required this.onOpenList});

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
        const _StepHeading('Find someone free right now'),
        if (roster.loading && !roster.loaded)
          const Skeleton(width: double.infinity, height: 64, radius: 22)
        else if (roster.error != null && roster.people.isEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            decoration: _card(colors),
            child: Row(
              children: [
                Expanded(
                  child: Text(roster.error!, style: MeetifyyFonts.interStyle(size: 13.5, color: colors.textMuted)),
                ),
                CampusCircleButton(
                  icon: MeetifyyIcons.refreshCw,
                  semanticLabel: 'Refresh roster',
                  size: 38,
                  onTap: () => unawaited(ref.read(searchingNowProvider.notifier).refresh()),
                ),
              ],
            ),
          )
        else if (count > 0)
          _PeopleSummaryRow(people: roster.people, onTap: onOpenList)
        else
          const CampusEmptyCard(boxed: false, icon: MeetifyyIcons.users, text: 'Nobody yet - start a search and be first in line.'),
        const SizedBox(height: 18),
        ImButton(label: 'Find my match', icon: MeetifyyIcons.heroBoltSolid, onPressed: onFindMatch),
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
    final shown = people.take(4).toList();
    final who = people.length == 1
        ? '${people.first.user.firstName} is searching right now'
        : '${people.first.user.firstName} and ${people.length - 1} other${people.length - 1 == 1 ? '' : 's'} searching';
    const size = 36.0;
    const step = 24.0;
    return Pressable(
      onTap: onTap,
      semanticLabel: '$who. View list',
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        decoration: _card(colors),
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
                          border: Border.all(color: CampusPalette.card(colors), width: 2.5),
                        ),
                        child: ClipOval(
                          child: UserAvatar(
                            avatar: shown[i].user.avatar,
                            name: shown[i].user.displayName,
                            size: size - 5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    who,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(size: 14.5, weight: FontWeight.w700, color: colors.textMain),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: BlockAccent.soft(context), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: MeetifyyIcon(MeetifyyIcons.chevronRight, size: 16, color: BlockAccent.ink(context)),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeopleRosterList extends ConsumerWidget {
  const _PeopleRosterList({required this.onRequest, required this.onEmptyAutoReturn});

  final ValueChanged<SearchingNowEntry> onRequest;
  final VoidCallback onEmptyAutoReturn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
          _RosterRow(entry: roster.people[i], onRequest: () => onRequest(roster.people[i])),
        ],
        if (roster.people.isEmpty)
          const CampusEmptyCard(boxed: false, icon: MeetifyyIcons.users, text: 'No one else is searching right now.'),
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
      if (entry.optionalDetail != null && entry.optionalDetail!.isNotEmpty) entry.optionalDetail!,
      ?area,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: _card(colors),
      child: Row(
        children: [
          UserAvatar(avatar: entry.user.avatar, name: entry.user.displayName, size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w700, color: colors.textMain),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: act.wash(dark: colors.isDark),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ImActivityIcon(
                            activityId: act.id,
                            size: 12,
                            color: act.ink(dark: colors.isDark),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            act.label,
                            style: MeetifyyFonts.interStyle(
                              size: 11.5,
                              weight: FontWeight.w700,
                              color: act.ink(dark: colors.isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(size: 12.5, color: colors.textMuted),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Pressable(
            onTap: onRequest,
            pressedScale: 0.92,
            semanticLabel: 'Request match with ${entry.user.firstName}',
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(color: ImPalette.violet, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: const MatchMark(size: 19, color: Color(0xFFFFFFFF)),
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
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepHeading('What do you feel like doing?'),
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 400;
            final cols = wide ? 4 : 3;
            final gap = wide ? 12.0 : 10.0;
            return GridView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: gap,
                crossAxisSpacing: gap,
                mainAxisExtent: (wide ? 116 : 112) +
                    (MeetifyyFonts.scaledLine(scaler, size: 13.5, height: 1.2) - 13.5 * 1.2),
              ),
              itemCount: matchActivities.length,
              itemBuilder: (context, index) {
                final spec = matchActivities[index];
                final active = selected == spec.id;
                return Pressable(
                  onTap: () => onSelect(spec.id),
                  pressedScale: 0.94,
                  semanticLabel: spec.label,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: EdgeInsets.fromLTRB(wide ? 12 : 10, 10, wide ? 12 : 10, 12),
                    decoration: BoxDecoration(
                      color: CampusPalette.cycle(index),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: active ? CampusPalette.ink : const Color(0x00000000), width: 2.5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ImActivityArt(activityId: spec.id, size: wide ? 54 : 50),
                        const Spacer(),
                        Text(
                          spec.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 13.5,
                            weight: FontWeight.w800,
                            height: 1.2,
                            color: CampusPalette.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _TimeStep extends StatelessWidget {
  const _TimeStep({required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepHeading('When are you free?'),
        for (var i = 0; i < matchTimePreferences.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          Builder(
            builder: (context) {
              final t = matchTimePreferences[i];
              final active = selected == t.id;
              return Pressable(
                onTap: () => onSelect(t.id),
                semanticLabel: '${t.label}. ${t.subtitle}',
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  decoration: _card(
                    colors,
                    border: active ? ImPalette.violet : null,
                    width: 2,
                    fill: active ? BlockAccent.soft(context) : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: active ? ImPalette.violet : BlockAccent.soft(context),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(
                          i == 0 ? MeetifyyIcons.heroBoltSolid : MeetifyyIcons.clock,
                          size: 19,
                          color: active ? const Color(0xFFFFFFFF) : BlockAccent.ink(context),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.label, style: campusHeading(17, colors.textMain)),
                            const SizedBox(height: 2),
                            Text(t.subtitle, style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted)),
                          ],
                        ),
                      ),
                      MeetifyyIcon(MeetifyyIcons.chevronRight, size: 17, color: colors.textMuted),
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
        _StepHeading(spec.detailPrompt ?? 'Any quick detail?'),
        FieldTapArea(focusNode: focusNode, child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: _card(colors),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (controller.text.isEmpty)
                IgnorePointer(
                  child: Text(
                    spec.detailPlaceholder ?? 'Add a short note…',
                    style: MeetifyyFonts.interStyle(size: 16, color: colors.textMuted),
                  ),
                ),
              EditableText(
                controller: controller,
                focusNode: focusNode,
                style: MeetifyyFonts.interStyle(size: 16, color: colors.textMain),
                cursorColor: ImPalette.violet,
                backgroundCursorColor: colors.bgSoft,
                inputFormatters: [LengthLimitingTextInputFormatter(optionalDetailMax)],
                selectionControls: materialTextSelectionHandleControls,
                contextMenuBuilder: (ctx, editable) =>
                    AdaptiveTextSelectionToolbar.editableText(editableTextState: editable),
                onChanged: onChanged,
                onSubmitted: (_) => onNext(),
              ),
            ],
          ),
        )),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '$remaining left',
            style: MeetifyyFonts.interStyle(
              size: 12,
              weight: FontWeight.w700,
              color: remaining <= 10 ? colors.danger : colors.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 14),
        ImButton(label: hasText ? 'Next' : 'Skip', quiet: !hasText, onPressed: onNext),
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
    final isOutdoor = classifyMatchActivity(im.selectedActivity) == MatchActivityCategory.outdoor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepHeading('Where on campus?'),
        _AreaGrid(selected: im.selectedArea, onSelect: onSelectArea),
        const SizedBox(height: 14),
        Pressable(
          onTap: im.gpsLoading ? null : () => onToggleGps(!im.useGps),
          semanticLabel: 'Use my location for nearby matching',
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            decoration: _card(colors, border: (isOutdoor || im.useGps) ? ImPalette.violet : null, width: 1.6),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: im.useGps ? ImPalette.violet : BlockAccent.soft(context),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.mapPin,
                    size: 19,
                    color: im.useGps ? const Color(0xFFFFFFFF) : BlockAccent.ink(context),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Use my location',
                        style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w700, color: colors.textMain),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        im.gpsLoading
                            ? 'Locating…'
                            : (im.gpsCoords != null
                                  ? 'Location ready for nearby matching'
                                  : (im.gpsError ?? 'Prefer students close to you')),
                        maxLines: 2,
                        style: MeetifyyFonts.interStyle(
                          size: 12.5,
                          color: im.gpsError != null ? colors.danger : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 46,
                  height: 28,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: im.useGps ? ImPalette.violet : CampusPalette.control(colors),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: im.useGps ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: const BoxDecoration(color: Color(0xFFFFFFFF), shape: BoxShape.circle),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        ImButton(
          label: im.busy ? 'Starting…' : 'Find my match',
          icon: MeetifyyIcons.heroBoltSolid,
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
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Text('Finding someone for ${spec.label.toLowerCase()}', style: campusHeading(22, colors.textMain)),
            ),
            const SizedBox(width: 10),
            _ElapsedReadout(startedAtMs: im.queuedAtMs),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _SearchChip(label: spec.label, activityId: spec.id),
            _SearchChip(label: time.label, icon: MeetifyyIcons.clock),
            if (area != null) _SearchChip(label: area, icon: MeetifyyIcons.mapPin),
            if (im.optionalDetail.trim().isNotEmpty) _SearchChip(label: im.optionalDetail.trim()),
          ],
        ),
        if (roster.people.isNotEmpty) ...[
          const SizedBox(height: 14),
          _PeopleSummaryRow(people: roster.people, onTap: onOpenList),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            CampusCircleButton(
              icon: MeetifyyIcons.x,
              semanticLabel: 'Cancel search',
              size: 54,
              fill: CampusPalette.control(colors),
              iconColor: colors.textMain,
              onTap: im.busy ? null : onCancelSearch,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ImButton(label: 'Search in background', onPressed: onBackground),
            ),
          ],
        ),
      ],
    );
  }
}

class _SearchChip extends StatelessWidget {
  const _SearchChip({required this.label, this.icon, this.activityId});

  final String label;
  final IconPathData? icon;
  final String? activityId;

  @override
  Widget build(BuildContext context) {
    final ink = BlockAccent.ink(context);
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: BlockAccent.soft(context), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (activityId != null) ...[
            ImActivityIcon(activityId: activityId!, size: 14, color: ink),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            MeetifyyIcon(icon!, size: 14, color: ink),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: MeetifyyFonts.interStyle(size: 13, weight: FontWeight.w700, color: ink),
          ),
        ],
      ),
    );
  }
}

/// Feeds the mascot's bubble a new searching line every few seconds.
class _RotatingLine extends StatefulWidget {
  const _RotatingLine({required this.lines, required this.builder});

  final List<String> lines;

  final Widget Function(String line) builder;

  @override
  State<_RotatingLine> createState() => _RotatingLineState();
}

class _RotatingLineState extends State<_RotatingLine> {
  Timer? _timer;
  int _idx = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 3200), (_) {
      if (mounted) setState(() => _idx++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(widget.lines[_idx % widget.lines.length]);
}

/// The search's running time, large.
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
    final secs = math.max(0, (DateTime.now().millisecondsSinceEpoch - start) ~/ 1000);
    final m = secs ~/ 60;
    final s = (secs % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: BlockAccent.soft(context), borderRadius: BorderRadius.circular(999)),
      child: Text(
        '$m:$s',
        style: MeetifyyFonts.interStyle(
          size: 16,
          weight: FontWeight.w800,
          color: BlockAccent.ink(context),
        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    );
  }
}

/// You and your match, with the mark between you.
class _PairAvatars extends StatelessWidget {
  const _PairAvatars({required this.me, required this.them});

  final ({String? avatar, String name}) me;
  final ({String? avatar, String name}) them;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget face(({String? avatar, String name}) p) => Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: CampusPalette.card(colors), shape: BoxShape.circle),
      child: UserAvatar(avatar: p.avatar, name: p.name, size: 72),
    );
    return SizedBox(
      width: 172,
      height: 86,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(left: 0, child: face(me)),
          Positioned(right: 0, child: face(them)),
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: ImPalette.violet,
              shape: BoxShape.circle,
              border: Border.all(color: CampusPalette.card(colors), width: 3),
            ),
            alignment: Alignment.center,
            child: const MatchMark(size: 17, color: Color(0xFFFFFFFF)),
          ),
        ],
      ),
    );
  }
}

class _MatchedHubPanel extends ConsumerWidget {
  const _MatchedHubPanel({required this.im, required this.onOpenChat, required this.onFindNew});

  final InstantMatchState im;
  final VoidCallback onOpenChat;
  final VoidCallback onFindNew;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final me = ref.watch(sessionControllerProvider.select((s) => s.user));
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
        Center(
          child: _PairAvatars(
            me: (avatar: me?.avatar, name: me?.shownName ?? 'You'),
            them: (avatar: partner?.avatar, name: partner?.displayName ?? 'Match'),
          ),
        ),
        const SizedBox(height: 14),
        Text('You and $partnerName', textAlign: TextAlign.center, style: campusHeading(24, colors.textMain)),
        const SizedBox(height: 8),
        Center(
          child: Wrap(
            spacing: 8,
            children: [
              _SearchChip(label: act.label, activityId: act.id),
              _SearchChip(label: '${formatMatchRemaining(remaining)} left', icon: MeetifyyIcons.clock),
            ],
          ),
        ),
        const SizedBox(height: 20),
        ImButton(
          label: 'Open chat',
          icon: MeetifyyIcons.messageCircle,
          onPressed: onOpenChat,
          trailing: im.unreadCount > 0
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFFEF4444), borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    unreadLabel,
                    style: MeetifyyFonts.interStyle(
                      size: 11.5,
                      weight: FontWeight.w800,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                )
              : null,
        ),
        const SizedBox(height: 10),
        ImButton(
          label: im.leaving ? 'Leaving…' : 'Find someone new',
          quiet: true,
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
        Text('Match ended', textAlign: TextAlign.center, style: campusHeading(24, colors.textMain)),
        const SizedBox(height: 6),
        Text(
          reason,
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(size: 14.5, height: 1.4, color: colors.textMuted),
        ),
        const SizedBox(height: 20),
        ImButton(label: 'Find someone new', icon: MeetifyyIcons.heroBoltSolid, onPressed: onFindNew),
      ],
    );
  }
}

/// Campus places as an even grid of boxes: a pin on a circle and the name;
/// the chosen one turns violet.
class _AreaGrid extends StatelessWidget {
  const _AreaGrid({required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final scaler = MediaQuery.textScalerOf(context);
    return GridView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 60 + (MeetifyyFonts.scaledLine(scaler, size: 14, height: 1.2) - 14 * 1.2) * 2,
      ),
      itemCount: matchCampusAreas.length,
      itemBuilder: (context, i) {
        final area = matchCampusAreas[i];
        final active = selected == area.id;
        return Pressable(
          onTap: () => onSelect(area.id),
          pressedScale: 0.95,
          semanticLabel: area.label,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: _card(
              colors,
              fill: active ? ImPalette.violet : null,
              border: active ? ImPalette.violet : null,
              width: 1,
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: active ? const Color(0x33FFFFFF) : BlockAccent.soft(context),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.mapPin,
                    size: 16,
                    color: active ? const Color(0xFFFFFFFF) : BlockAccent.ink(context),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    area.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 14,
                      weight: FontWeight.w700,
                      height: 1.2,
                      color: active ? const Color(0xFFFFFFFF) : colors.textMain,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
