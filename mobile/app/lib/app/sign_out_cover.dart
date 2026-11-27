import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../core/session/redirect_intent.dart';
import '../core/session/sign_out_flow.dart';
import 'router/routes.dart';

/// The "Logging out" cover (shared/components/SignOutOverlay). Mounted once,
/// over everything, so it can navigate; [SessionController.logout] drives it
/// through [signOutFlowProvider].
///
/// The cover is opaque, in the phone's screen colour, with a centred card:
/// what happens under it (the signed-in pages leaving, the guard redirecting,
/// the login screen building) is never seen, and nothing under it can be
/// tapped. Once the session is cleared it opens /login (the app's sign-out
/// destination, `signOutCleared('/login')`) and forgets the page the guard
/// remembered on the way out, so the next person to sign in on this phone
/// starts on Home, not on the previous user's Settings.
class SignOutCover extends ConsumerStatefulWidget {
  const SignOutCover({super.key, required this.router});

  final GoRouter router;

  @override
  ConsumerState<SignOutCover> createState() => _SignOutCoverState();
}

class _SignOutCoverState extends ConsumerState<SignOutCover> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onPhase(SignOutPhase phase) {
    final flow = ref.read(signOutFlowProvider.notifier);
    switch (phase) {
      case SignOutPhase.navigating:
        widget.router.go(Routes.login);
        ref.read(redirectIntentProvider).clear();
        // A plain `go` opens with no motion, so /login paints on the next
        // frame. Reveal after that frame, and not before the card has been up
        // for [SignOutFlow.minVisible].
        final shown = DateTime.now().difference(flow.startedAt);
        final wait = shown >= SignOutFlow.minVisible ? Duration.zero : SignOutFlow.minVisible - shown;
        _timer?.cancel();
        _timer = Timer(wait, () {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) flow.reveal();
          });
          WidgetsBinding.instance.scheduleFrame();
        });
      case SignOutPhase.revealing:
        _timer?.cancel();
        _timer = Timer(SignOutFlow.coverFade + const Duration(milliseconds: 40), () {
          if (mounted) flow.end();
        });
      case SignOutPhase.idle || SignOutPhase.covering || SignOutPhase.clearing:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(signOutFlowProvider, (_, phase) => _onPhase(phase));
    final phase = ref.watch(signOutFlowProvider);
    if (phase == SignOutPhase.idle) return const SizedBox.shrink();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final revealing = phase == SignOutPhase.revealing;
    return Positioned.fill(
      child: TweenAnimationBuilder<double>(
        // Fades in from 0 when first shown; retargets to 0 when revealing.
        tween: Tween(begin: 0, end: revealing ? 0 : 1),
        duration: reduceMotion ? const Duration(milliseconds: 1) : SignOutFlow.coverFade,
        curve: revealing ? Curves.easeIn : Curves.easeOut,
        builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
        child: IgnorePointer(
          ignoring: revealing,
          child: _CoverBody(),
        ),
      ),
    );
  }
}

class _CoverBody extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final width = MediaQuery.sizeOf(context).width;
    return Semantics(
      container: true,
      scopesRoute: true,
      explicitChildNodes: true,
      liveRegion: true,
      label: 'Logging out',
      // Opaque and hit-testable: taps and drags stop here.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        onVerticalDragStart: (_) {},
        onHorizontalDragStart: (_) {},
        child: ColoredBox(
          color: colors.surfaceScreen(width),
          child: Center(
            child: Container(
              key: const ValueKey('sign-out-card'),
              // .card: min-width 11rem, padding 1.5rem 1.75rem, gap 0.85rem.
              constraints: const BoxConstraints(minWidth: 176),
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 28),
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: colors.borderLight),
                boxShadow: [cssShadow(0, 10, 30, const Color(0x400F172A), spread: -12)],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MeetifyySpinner(size: 28, semanticLabel: null),
                  const SizedBox(height: 13.6),
                  Text(
                    'Logging out…',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(
                      size: 15.2,
                      weight: TypeScale.semibold,
                      color: colors.textMain,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
