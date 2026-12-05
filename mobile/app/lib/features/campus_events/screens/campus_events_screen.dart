import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../campus/campus.dart';
import '../application/events_controller.dart';
import '../sheets/event_form_sheet.dart';
import '../widgets/event_card.dart';
import '../../../core/network/offline_guard.dart';
import '../../../shared/errors/load_failed_state.dart';

/// Campus Events (`/campus/events`), redesign 2026-11-27: a blue top block,
/// one segmented switch (Live · Upcoming · Past) and a single list of event
/// rows for the chosen part. Opens on Upcoming.
class CampusEventsScreen extends ConsumerStatefulWidget {
  const CampusEventsScreen({super.key});

  @override
  ConsumerState<CampusEventsScreen> createState() => _CampusEventsScreenState();
}

class _CampusEventsScreenState extends ConsumerState<CampusEventsScreen> {
  static const _scopes = [CampusEventScope.ongoing, CampusEventScope.upcoming, CampusEventScope.past];

  CampusEventScope _scope = CampusEventScope.upcoming;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final s in _scopes) {
        unawaited(ref.read(campusEventsProvider(s).notifier).ensureLoaded());
      }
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
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 320) {
      unawaited(ref.read(campusEventsProvider(_scope).notifier).loadMore());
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

  Future<void> _refreshAll() async {
    await Future.wait([
      for (final s in _scopes) ref.read(campusEventsProvider(s).notifier).refresh(),
    ]);
  }

  Future<void> _deleteEvent(CampusEvent event) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete Event',
      description: '"${event.title}" will be permanently removed.',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    try {
      await ref.read(apiProvider).campusEvents.delete(event.id);
      removeEventAcrossScopes(ref, event.id);
      ref.read(toastsProvider).success('Event deleted');
    } on ApiFailure catch (err) {
      ref.read(toastsProvider).error(err.message.isNotEmpty ? err.message : "Couldn't delete event");
    } on Object {
      ref.read(toastsProvider).error("Couldn't delete event");
    }
  }

  static String _label(CampusEventScope s) => switch (s) {
        CampusEventScope.ongoing => 'Live',
        CampusEventScope.upcoming => 'Upcoming',
        CampusEventScope.past => 'Past',
      };

  static String _empty(CampusEventScope s) => switch (s) {
        CampusEventScope.ongoing => 'No events are live right now.',
        CampusEventScope.upcoming => 'No upcoming events yet. Check back soon!',
        CampusEventScope.past => 'No past events to show.',
      };

  @override
  Widget build(BuildContext context) {
    final isCampusRep = ref.watch(sessionControllerProvider.select((s) => s.user?.isCampusRep ?? false));
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;
    final counts = {for (final s in _scopes) s: ref.watch(campusEventsProvider(s).select((v) => v.events.length))};
    final state = ref.watch(campusEventsProvider(_scope));
    final canManage = isCampusRep && _scope != CampusEventScope.past;

    return ColoredBox(
      color: CampusPalette.page(context.colors),
      child: CampusAffiliationGate(
        child: Column(
          children: [
            CampusCompactHeader(
              title: 'Events',
              onBack: () => _goBack(context),
              trailing: [
                if (isCampusRep)
                  CampusHeaderSquareButton(
                    icon: MeetifyyIcons.plus,
                    semanticLabel: 'Create Event',
                    onTap: () => unawaited(showCampusEventFormSheet(context)),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
              child: _ScopeSwitch(
                scopes: _scopes,
                selected: _scope,
                label: _label,
                counts: counts,
                onSelect: (s) {
                  if (s == _scope) return;
                  setState(() => _scope = s);
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                },
              ),
            ),
            Expanded(
              child: PullToRefresh(
                ringDisc: true,
                onRefresh: _refreshAll,
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(12, 8, 12, bottomPad),
                  children: [
                    if (state.loading && state.events.isEmpty)
                      _EventGrid(
                        children: [for (var i = 0; i < 4; i++) const AspectRatio(aspectRatio: CampusEventCard.aspect, child: Skeleton(radius: 24))],
                      )
                    else if (state.events.isEmpty && state.error != null && !state.hasFetched)
                      LoadFailed(
                        error: state.error,
                        offlineMessage: 'Events will load when you are back online.',
                        title: "Couldn't load events",
                        onRetry: ref.read(campusEventsProvider(_scope).notifier).refresh,
                      )
                    else if (state.events.isEmpty)
                      CampusEmptyCard(icon: MeetifyyIcons.calendar, text: _empty(_scope), boxed: false)
                    else ...[
                      // The same poster card as Campus's "Up next", two to a row.
                      // One list child per row of two (lazy, own layer each),
                      // not one Wrap holding every event.
                      for (var r = 0; r < state.events.length; r += 2)
                      Padding(
                        padding: EdgeInsets.only(top: r > 0 ? _EventGrid._gap : 0),
                        child: _EventGrid(
                        children: [
                          for (final ev in state.events.skip(r).take(2))
                            CampusEventCard(
                                event: ev,
                                ended: _scope == CampusEventScope.past,
                                width: double.infinity,
                                canManage: canManage,
                                onTap: () => unawaited(
                                  context.openPage<void>(Routes.campusEvent(ev.id)),
                                ),
                                onEdit: canManage ? () => unawaited(showCampusEventFormSheet(context, event: ev)) : null,
                                onDelete: canManage ? () => unawaited(_deleteEvent(ev)) : null,
                              ),
                        ],
                      ),
                      ),
                      if (state.loadingMore)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Center(child: MeetifyySpinner(size: 20)),
                        ),
                    ],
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

/// Three equal segments in one rounded track; the chosen one is filled.
class _ScopeSwitch extends StatelessWidget {
  const _ScopeSwitch({
    required this.scopes,
    required this.selected,
    required this.label,
    required this.counts,
    required this.onSelect,
  });

  final List<CampusEventScope> scopes;
  final CampusEventScope selected;
  final String Function(CampusEventScope) label;
  final Map<CampusEventScope, int> counts;
  final ValueChanged<CampusEventScope> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return FloatingGlassCard(
      radius: Radii.full,
      child: Container(
        height: 46,
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final s in scopes)
              Expanded(
                child: Pressable(
                  onTap: () => onSelect(s),
                  pressedScale: 0.97,
                  semanticLabel: label(s),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    decoration: BoxDecoration(
                      color: s == selected ? CampusPalette.accentStrongFor(colors) : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s == CampusEventScope.ongoing && (counts[s] ?? 0) > 0) ...[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(color: Color(0xFF22C55E), shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          label(s),
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            weight: FontWeight.w700,
                            color: s == selected ? CampusPalette.onAccentStrong : colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Two equal columns with the Campus 10 px gaps.
class _EventGrid extends StatelessWidget {
  const _EventGrid({required this.children});

  final List<Widget> children;

  static const double _gap = 10;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = (constraints.maxWidth - _gap) / 2;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [for (final c in children) SizedBox(width: w, child: c)],
        );
      },
    );
  }
}
