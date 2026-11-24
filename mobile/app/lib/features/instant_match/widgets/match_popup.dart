import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/instant_match_controller.dart';
import '../domain/match_constants.dart';
import '../domain/unread_rules.dart';
import 'art/campus_map.dart';
import 'art/im_icons.dart';
import 'countdown.dart';

/// Non-dismissible match decision / waiting / timed-out / celebration popup
/// (`MatchPopup.jsx` + `match-popup.css`).
class MatchPopupOverlay extends ConsumerWidget {
  const MatchPopupOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final im = ref.watch(instantMatchProvider);
    final match = im.activeMatch;
    final show = match != null &&
        (im.isResponding || im.status == InstantMatchStatus.matched);
    if (!show) return const SizedBox.shrink();

    return PopScope(
      canPop: false,
      child: _MatchPopupCard(
        key: ValueKey<String>(match.matchId),
        match: match,
        status: im.status,
        busy: im.busy,
      ),
    );
  }
}

class _MatchPopupCard extends ConsumerStatefulWidget {
  const _MatchPopupCard({
    super.key,
    required this.match,
    required this.status,
    required this.busy,
  });

  final MatchFoundPayload match;
  final InstantMatchStatus status;
  final bool busy;

  @override
  ConsumerState<_MatchPopupCard> createState() => _MatchPopupCardState();
}

class _MatchPopupCardState extends ConsumerState<_MatchPopupCard> {
  Timer? _tick;
  bool _firedTimeout = false;

  int get _secondsLeft {
    final ms = widget.match.expiresAtMs - DateTime.now().millisecondsSinceEpoch;
    return math.max(0, (ms / 1000).ceil());
  }

  double get _progress {
    final totalMs = math.max(1, widget.match.timerSecs * 1000);
    final leftMs =
        widget.match.expiresAtMs - DateTime.now().millisecondsSinceEpoch;
    return (leftMs / totalMs).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      if (widget.status == InstantMatchStatus.matched) {
        _tick?.cancel();
        return;
      }
      if (_secondsLeft <= 0 && !_firedTimeout) {
        _firedTimeout = true;
        ref.read(instantMatchProvider.notifier).handleMatchTimeout();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final me = ref.watch(sessionControllerProvider.select((s) => s.user));
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final m = widget.match;
    final act = getMatchActivity(m.activity);
    final areaLabel = getMatchAreaLabel(m.area);
    final secs = _secondsLeft;
    final urgent = secs <= 10;
    final isWaiting = widget.status == InstantMatchStatus.waiting;
    final isTimedOut = widget.status == InstantMatchStatus.timedOut;
    final isMatched = widget.status == InstantMatchStatus.matched;

    final myInterests = <String>{
      for (final i in me?.interests ?? const <String>[]) i.trim().toLowerCase(),
    };
    final sharedInterests = <String>[
      for (final i in m.candidate.interests)
        if (myInterests.contains(i.trim().toLowerCase())) i,
    ].take(4).toList(growable: false);

    final subline = [
      if (m.candidate.course != null && m.candidate.course!.isNotEmpty)
        m.candidate.course!,
      if (m.candidate.branch != null && m.candidate.branch!.isNotEmpty)
        m.candidate.branch!,
      if (m.candidate.passingYear != null) '${m.candidate.passingYear}',
    ].join(' · ');

    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.62)),
        Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(18, 22, 18, bottomInset + 20),
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color.fromRGBO(0, 0, 0, 0.28),
                    blurRadius: 30,
                    offset: Offset(0, -6),
                  ),
                ],
              ),
              child: isMatched
                  ? _buildCelebration(context, me, m)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Top map hero with yellow tag + avatar inside CountdownHalo.
                        Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.topCenter,
                          children: [
                            CampusMapScene(
                              mode: CampusMapSceneMode.meet,
                              height: 210,
                              borderRadius: 20,
                              overlayChild: Center(
                                child: CountdownHalo(
                                  progress: _progress,
                                  urgent: urgent,
                                  waiting: isWaiting,
                                  size: 132,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      UserAvatar(
                                        avatar: m.candidate.avatar,
                                        name: m.candidate.displayName,
                                        size: 104,
                                      ),
                                      Positioned(
                                        right: -2,
                                        bottom: -2,
                                        child: Container(
                                          width: 36,
                                          height: 36,
                                          decoration: BoxDecoration(
                                            color: act.wash(dark: false),
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: const Color(0xFFFFFFFF),
                                              width: 2.5,
                                            ),
                                          ),
                                          alignment: Alignment.center,
                                          child: ImActivityIcon(
                                            activityId: act.id,
                                            size: 18,
                                            color: act.ink(dark: false),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: -12,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFDE047),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  matchTagLabel(m),
                                  style: MeetifyyFonts.interStyle(
                                    size: 12,
                                    weight: FontWeight.w800,
                                    color: const Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                m.candidate.displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 20,
                                  weight: FontWeight.w800,
                                  color: colors.textMain,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            CountdownPill(secondsLeft: secs, urgent: urgent),
                          ],
                        ),
                        if (subline.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            subline,
                            style: MeetifyyFonts.interStyle(
                              size: 13,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colors.bgSoft,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Wants to ${act.verb}',
                                style: MeetifyyFonts.interStyle(
                                  size: 14,
                                  weight: FontWeight.w700,
                                  color: colors.textMain,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                areaLabel != null
                                    ? 'Near $areaLabel'
                                    : 'Anywhere on campus',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.8,
                                  color: colors.textMuted,
                                ),
                              ),
                              if (isMatchPartnerIn(m)) ...[
                                const SizedBox(height: 6),
                                Text(
                                  '${m.candidate.firstName} is in. Accept to start chatting.',
                                  style: MeetifyyFonts.interStyle(
                                    size: 12.6,
                                    weight: FontWeight.w600,
                                    color: colors.primary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (sharedInterests.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            'You both like',
                            style: MeetifyyFonts.interStyle(
                              size: 12,
                              weight: FontWeight.w600,
                              color: colors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final tag in sharedInterests)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.bgSoft,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: colors.borderLight,
                                    ),
                                  ),
                                  child: Text(
                                    tag,
                                    style: MeetifyyFonts.interStyle(
                                      size: 12,
                                      weight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 18),
                        if (isTimedOut)
                          Container(
                            height: 48,
                            decoration: BoxDecoration(
                              color: colors.bgSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const MeetifyySpinner(size: 16),
                                const SizedBox(width: 8),
                                Text(
                                  "Time's up — syncing…",
                                  style: MeetifyyFonts.interStyle(
                                    size: 14,
                                    weight: FontWeight.w600,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (isWaiting)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                height: 48,
                                decoration: BoxDecoration(
                                  color: colors.bgSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const MeetifyySpinner(size: 16),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Waiting for ${m.candidate.firstName}…',
                                      style: MeetifyyFonts.interStyle(
                                        size: 14,
                                        weight: FontWeight.w600,
                                        color: colors.textMain,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isMatchRequestSent(m)) ...[
                                const SizedBox(height: 8),
                                ActionButton(
                                  label: 'Withdraw request',
                                  tone: ActionButtonTone.secondary,
                                  onPressed: widget.busy
                                      ? null
                                      : () => unawaited(
                                            ref
                                                .read(
                                                  instantMatchProvider.notifier,
                                                )
                                                .declineOrWithdrawMatch(),
                                          ),
                                ),
                              ],
                            ],
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                flex: 10,
                                child: ActionButton(
                                  label: 'Pass',
                                  tone: ActionButtonTone.secondary,
                                  onPressed: widget.busy
                                      ? null
                                      : () => unawaited(
                                            ref
                                                .read(
                                                  instantMatchProvider.notifier,
                                                )
                                                .declineOrWithdrawMatch(),
                                          ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 18,
                                child: ActionButton(
                                  label: 'Accept',
                                  tone: ActionButtonTone.primary,
                                  onPressed: widget.busy
                                      ? null
                                      : () => unawaited(
                                            ref
                                                .read(
                                                  instantMatchProvider.notifier,
                                                )
                                                .acceptMatch(),
                                          ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCelebration(
    BuildContext context,
    CurrentUser? me,
    MatchFoundPayload m,
  ) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CampusMapScene(
          mode: CampusMapSceneMode.meet,
          height: 200,
          borderRadius: 20,
          overlayChild: Center(
            child: SizedBox(
              width: 158,
              height: 92,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: 4,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        color: Color(0xFFFFFFFF),
                        shape: BoxShape.circle,
                      ),
                      child: UserAvatar(
                        avatar: me?.avatar,
                        name: me?.shownName ?? 'You',
                        size: 76,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 4,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        color: Color(0xFFFFFFFF),
                        shape: BoxShape.circle,
                      ),
                      child: UserAvatar(
                        avatar: m.candidate.avatar,
                        name: m.candidate.displayName,
                        size: 76,
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFFFFFFF),
                          width: 2,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const MatchMark(
                        size: 16,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          "It's a match",
          style: MeetifyyFonts.interStyle(
            size: 12.5,
            weight: FontWeight.w700,
            color: colors.primary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          "You're matched",
          style: MeetifyyFonts.interStyle(
            size: 22,
            weight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Opening your chat with ${m.candidate.firstName}…',
          style: MeetifyyFonts.interStyle(
            size: 14,
            color: colors.textMuted,
          ),
        ),
      ],
    );
  }
}
