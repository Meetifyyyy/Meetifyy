import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/session/session_controller.dart';
import '../../campus/campus.dart';
import '../application/events_controller.dart';
import '../sheets/event_form_sheet.dart';
import '../widgets/event_section.dart';

/// Campus Events discovery board (`/campus/events`, `CampusEventsPage.jsx`).
class CampusEventsScreen extends ConsumerStatefulWidget {
  const CampusEventsScreen({super.key});

  @override
  ConsumerState<CampusEventsScreen> createState() => _CampusEventsScreenState();
}

class _CampusEventsScreenState extends ConsumerState<CampusEventsScreen> {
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
      ref.read(campusEventsProvider(CampusEventScope.ongoing).notifier).refresh(),
      ref.read(campusEventsProvider(CampusEventScope.upcoming).notifier).refresh(),
      ref.read(campusEventsProvider(CampusEventScope.past).notifier).refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isCampusRep = ref.watch(
      sessionControllerProvider.select((s) => s.user?.isCampusRep ?? false),
    );
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
      child: CampusAffiliationGate(
        child: Column(
          children: [
            CampusCompactHeader(
              title: 'Events',
              onBack: () => _goBack(context),
              trailing: [
                if (isCampusRep)
                  CampusHeaderSquareButton(
                    icon: MeetifyyIcons.calendar,
                    semanticLabel: 'Create Event',
                    compact: true,
                    onTap: () => unawaited(showCampusEventFormSheet(context)),
                  ),
              ],
            ),
            Expanded(
              child: PullToRefresh(
                onRefresh: _refreshAll,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(12, 14, 12, bottomPad),
                  children: [
                    CampusEventSection(
                      scope: CampusEventScope.ongoing,
                      title: 'Happening now',
                      leading: const _PulsingLiveDot(),
                      hideWhenEmpty: true,
                      canManage: isCampusRep,
                    ),
                    if (!ref
                        .watch(campusEventsProvider(CampusEventScope.ongoing))
                        .loading &&
                        ref
                            .watch(campusEventsProvider(CampusEventScope.ongoing))
                            .events
                            .isNotEmpty)
                      const SizedBox(height: 22),
                    CampusEventSection(
                      scope: CampusEventScope.upcoming,
                      title: 'Upcoming events',
                      leading: Text('🎟️', style: MeetifyyFonts.interStyle(size: 18)),
                      emptyText: 'No upcoming events yet.',
                      canManage: isCampusRep,
                    ),
                    const SizedBox(height: 22),
                    CampusEventSection(
                      scope: CampusEventScope.past,
                      title: 'Past events',
                      leading: Text('🗂️', style: MeetifyyFonts.interStyle(size: 18)),
                      emptyText: 'No past events yet.',
                      canManage: false,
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

class _PulsingLiveDot extends StatefulWidget {
  const _PulsingLiveDot();

  @override
  State<_PulsingLiveDot> createState() => _PulsingLiveDotState();
}

class _PulsingLiveDotState extends State<_PulsingLiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disable) {
      _ctrl.stop();
      _ctrl.value = 0;
    } else if (!_ctrl.isAnimating) {
      unawaited(_ctrl.repeat());
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final ringAlpha = (1.0 - _ctrl.value) * 0.5;
        final spread = _ctrl.value * 6.0;
        return Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: const Color(0xFF16A34A),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF16A34A).withValues(alpha: ringAlpha),
                spreadRadius: spread,
              ),
            ],
          ),
        );
      },
    );
  }
}
