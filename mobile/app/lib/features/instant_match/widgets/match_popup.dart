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
import '../../campus/campus.dart';
import 'art/im_icons.dart';
import 'countdown.dart';
import 'im_style.dart';

/// The non-dismissible match popup (redesign, 2026-11-27): a violet hero with
/// the person in the countdown ring and the mascot beside them, the details,
/// then Pass / Accept. On a match the mascot celebrates between you both.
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

    final accept = widget.busy ? null : () => unawaited(ref.read(instantMatchProvider.notifier).acceptMatch());
    final pass = widget.busy ? null : () => unawaited(ref.read(instantMatchProvider.notifier).declineOrWithdrawMatch());

    final isDialog = MediaQuery.sizeOf(context).width >= LayoutTokens.compactMaxWidth;
    final popupWidth = isDialog ? 480.0 : 460.0;
    final popupRadius = isDialog
        ? BorderRadius.circular(Radii.dialogForWidth(popupWidth))
        : const BorderRadius.vertical(top: Radius.circular(28));

    return ImAccent(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.62)),
          Padding(
            padding: isDialog ? const EdgeInsets.all(24) : EdgeInsets.zero,
            child: Align(
              alignment: isDialog ? Alignment.center : Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: popupWidth),
                child: ClipRRect(
                  borderRadius: popupRadius,
                  child: Container(
                    width: double.infinity,
                    padding: EdgeInsets.only(bottom: isDialog ? 22 : bottomInset + 18),
                    decoration: BoxDecoration(
                      color: CampusPalette.page(colors),
                      borderRadius: popupRadius,
                    ),
                child: isMatched
                    ? _buildCelebration(context, me, m)
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The person in the countdown ring, the mascot cheering beside them.
                          ImHeroBlock(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: CampusPalette.yellow,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        matchTagLabel(m),
                                        style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w800, color: CampusPalette.ink),
                                      ),
                                    ),
                                    const Spacer(),
                                    CountdownPill(secondsLeft: secs, urgent: urgent),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                // The ring centred, the mascot standing beside it on
                                // the left: never over the person (it once sat on
                                // the avatar, pinned to the left of a ring-wide box).
                                LayoutBuilder(
                                  builder: (context, box) {
                                    const halo = _haloSize;
                                    const gap = 12.0;
                                    // The platform reaches 10 % past the mascot on each side.
                                    final room = (box.maxWidth - halo) / 2 - gap;
                                    final mascot = (room / 1.2).clamp(56.0, 92.0);
                                    return SizedBox(
                                      width: box.maxWidth,
                                      height: 140,
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        alignment: Alignment.center,
                                        children: [
                                          CountdownHalo(
                                            progress: _progress,
                                            urgent: urgent,
                                            waiting: isWaiting,
                                            size: halo,
                                            child: Stack(
                                              clipBehavior: Clip.none,
                                              children: [
                                                UserAvatar(avatar: m.candidate.avatar, name: m.candidate.displayName, size: 110),
                                                Positioned(
                                                  right: -2,
                                                  bottom: -2,
                                                  child: Container(
                                                    width: 44,
                                                    height: 44,
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFFFFFFF),
                                                      shape: BoxShape.circle,
                                                      border: Border.all(color: ImPalette.violetDeep, width: 3),
                                                    ),
                                                    alignment: Alignment.center,
                                                    child: ImActivityArt(activityId: act.id, size: 30),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Positioned(
                                            left: box.maxWidth / 2 - halo / 2 - gap - mascot * 1.1,
                                            bottom: 2,
                                            child: _PopupMascot(
                                              cue: isTimedOut ? 'timeout' : (isWaiting ? 'waiting' : 'found'),
                                              expression: isTimedOut
                                                  ? MascotExpression.shy
                                                  : (isWaiting ? MascotExpression.playful : MascotExpression.inviting),
                                              size: mascot,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  m.candidate.displayName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: campusHeading(26, colors.textMain),
                                ),
                                if (subline.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(subline, style: MeetifyyFonts.interStyle(size: 14, color: colors.textMuted)),
                                ],
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: act.wash(dark: colors.isDark),
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  child: Row(
                                    children: [
                                      ImActivityArt(activityId: act.id, size: 52),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Wants to ${act.verb}',
                                              style: MeetifyyFonts.interStyle(size: 15.5, weight: FontWeight.w800, color: colors.textMain),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              areaLabel != null ? 'Near $areaLabel' : 'Anywhere on campus',
                                              style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted),
                                            ),
                                            if (isMatchPartnerIn(m)) ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                '${m.candidate.firstName} is in. Accept to start chatting.',
                                                style: MeetifyyFonts.interStyle(size: 13, weight: FontWeight.w700, color: ImPalette.violet),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (sharedInterests.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  Text(
                                    'You both like',
                                    style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w700, color: colors.textMuted),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (var i = 0; i < sharedInterests.length; i++)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: CampusPalette.cycle(i),
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            sharedInterests[i],
                                            style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w700, color: CampusPalette.ink),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 18),
                                if (isTimedOut)
                                  const _StatusPill(text: "Time's up - syncing…")
                                else if (isWaiting) ...[
                                  _StatusPill(text: 'Waiting for ${m.candidate.firstName}…'),
                                  if (isMatchRequestSent(m)) ...[
                                    const SizedBox(height: 10),
                                    ImButton(label: 'Withdraw request', quiet: true, onPressed: pass),
                                  ],
                                ] else
                                  Row(
                                    children: [
                                      Expanded(flex: 10, child: ImButton(label: 'Pass', quiet: true, onPressed: pass)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        flex: 18,
                                        child: ImButton(label: 'Accept', icon: MeetifyyIcons.check, onPressed: accept),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
  }

  Widget _buildCelebration(BuildContext context, CurrentUser? me, MatchFoundPayload m) {
    final colors = context.colors;
    Widget face(String? avatar, String name) => Container(
          padding: const EdgeInsets.all(3),
          decoration: const BoxDecoration(color: Color(0xFFFFFFFF), shape: BoxShape.circle),
          child: UserAvatar(avatar: avatar, name: name, size: 70),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ImHeroBlock(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
          child: SizedBox(
            height: 150,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                face(me?.avatar, me?.shownName ?? 'You'),
                // The platform reaches 12 px past the mascot each side: the
                // gap keeps it clear of both faces.
                const SizedBox(width: 18),
                const _PopupMascot(cue: 'matched', expression: MascotExpression.warm, celebrate: true, size: 116),
                const SizedBox(width: 18),
                face(m.candidate.avatar, m.candidate.displayName),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          "It's a match",
          style: MeetifyyFonts.interStyle(size: 13, weight: FontWeight.w800, letterSpacingEm: 0.04, color: ImPalette.violet),
        ),
        const SizedBox(height: 4),
        Text("You're matched", style: campusHeading(28, colors.textMain)),
        const SizedBox(height: 6),
        Text(
          'Opening your chat with ${m.candidate.firstName}…',
          style: MeetifyyFonts.interStyle(size: 14.5, color: colors.textMuted),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// A quiet full-width pill with a spinner, for waiting states.
class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 54,
      decoration: BoxDecoration(color: BlockAccent.soft(context), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          MeetifyySpinner(size: 16, color: BlockAccent.ink(context)),
          const SizedBox(width: 10),
          Text(text, style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w700, color: colors.textMain)),
        ],
      ),
    );
  }
}

/// The mascot on the popup's hero: waves when a match is found, celebrates
/// on a match.
/// The countdown ring around the 110 px avatar: its 4.5 px stroke sits about
/// 4 px clear of the photo.
const double _haloSize = 126;

class _PopupMascot extends StatefulWidget {
  const _PopupMascot({required this.cue, required this.expression, this.celebrate = false, this.size = 84});

  final String cue;
  final MascotExpression expression;
  final bool celebrate;
  final double size;

  @override
  State<_PopupMascot> createState() => _PopupMascotState();
}

class _PopupMascotState extends State<_PopupMascot> {
  final MeetifyyMascotController _mascot = MeetifyyMascotController();

  @override
  void initState() {
    super.initState();
    _react();
  }

  @override
  void didUpdateWidget(_PopupMascot old) {
    super.didUpdateWidget(old);
    if (old.cue != widget.cue) _react();
  }

  void _react() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.celebrate) {
        _mascot.celebrate();
      } else if (widget.cue == 'found') {
        _mascot.wave();
      }
    });
  }

  @override
  Widget build(BuildContext context) => Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Positioned(
            left: -widget.size * 0.1,
            right: -widget.size * 0.1,
            bottom: -widget.size * 0.1,
            child: ImMascotGround(width: widget.size * 1.2),
          ),
          _mascotWidget(),
        ],
      );

  Widget _mascotWidget() => MeetifyyMascot(
        size: widget.size,
        controller: _mascot,
        expressive: true,
        grounded: true,
        rimLight: true,
        expression: widget.expression,
        // Looks up at the person in the ring.
        gazeOffset: widget.celebrate ? null : const Offset(0.6, -0.4),
        semanticLabel: 'Meetifyy mascot',
      );
}
