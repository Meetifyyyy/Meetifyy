import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/lifecycle/first_frame_gate.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/introduction_due.dart';
import '../../../core/session/redirect_intent.dart';
import '../../../core/session/session_controller.dart';
import '../widgets/introduction_cover.dart';
import 'introduction_screen.dart';

/// Shows the product introduction INSTEAD of [child] (the app's pages) until
/// the server says this account has finished it. No page is mounted behind it,
/// so there is no Home to flash, and no link or notification opens over it.
class IntroductionGate extends ConsumerWidget {
  const IntroductionGate({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final due = ref.watch(introductionDueProvider);
    return due == 0 ? child : _Introduction(router: router, version: due);
  }
}

class _Introduction extends ConsumerStatefulWidget {
  const _Introduction({required this.router, required this.version});

  final GoRouter router;
  final int version;

  @override
  ConsumerState<_Introduction> createState() => _IntroductionState();
}

class _IntroductionState extends ConsumerState<_Introduction> {
  /// A saved profile is not an answer: the account may have finished on the
  /// website. The slides wait for the server, but not for long (the website's
  /// `LONGEST_WAIT` is the same).
  static const _longestWait = Duration(milliseconds: 1500);
  late final Timer _wait = Timer(_longestWait, () => setState(() {}));
  bool _heldSplash = false;

  @override
  void initState() {
    super.initState();
    _wait;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_heldSplash) return;
    _heldSplash = true;
    // At a cold start the native splash, logo and all, stays up while the
    // server answers and the first slide's pictures decode (FirstFrameGate,
    // at most 900 ms), so there is no blank screen between it and the slides.
    if (!FirstFrameGate.holding) return;
    final confirmed = Completer<void>();
    if (!ref.read(sessionControllerProvider).fromCache) {
      confirmed.complete();
    } else {
      final listening = ref.listenManual(sessionControllerProvider.select((s) => s.fromCache), (_, fromCache) {
        if (!fromCache && !confirmed.isCompleted) confirmed.complete();
      });
      unawaited(confirmed.future.whenComplete(listening.close));
    }
    FirstFrameGate.waitFor(Future.wait([confirmed.future, introductionPicturesReady(context)]));
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  Future<void> _finish() async {
    final introduction = await ref.read(apiProvider).users.completeIntroduction(widget.version);
    if (!mounted) return;
    // A link opened before signing in, or tapped during the introduction.
    final followed = [
      ref.read(redirectIntentProvider).take(),
      widget.router.routeInformationProvider.value.uri.toString(),
    ].nonNulls.where((location) => Routes.isSharedLink(Uri.parse(location).path));
    widget.router.go(followed.firstOrNull ?? Routes.home);
    await ref.read(sessionControllerProvider.notifier).patchProfile({'introduction': introduction});
  }

  @override
  Widget build(BuildContext context) {
    final unconfirmed = ref.watch(sessionControllerProvider.select((s) => s.fromCache));
    if (unconfirmed && _wait.isActive) return const _SplashLogo();
    return ColoredBox(
      color: context.colors.bgMain,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
        builder: (context, shown, child) => Opacity(opacity: shown, child: child),
        child: _slides,
      ),
    );
  }

  late final Widget _slides = IntroductionScreen(
    initialStep: ref.read(sessionControllerProvider).user?.introduction?.step ?? 0,
    // Losing one costs a slide, so nothing waits for it.
    onStep: (step) => ref.read(apiProvider).users.saveIntroductionStep(widget.version, step).ignore(),
    onFinish: _finish,
  );
}

/// What is left of the wait once the native splash has lifted (a slow
/// network): the splash itself, continued. Its colour follows the system's
/// light or dark mode as the splash's does (`launchBackground`), not the app's
/// theme, and the mark sits where the splash draws it: centred on the whole
/// screen, about 76 dp wide (logo_mark.png's mark fills 38% of the image).
class _SplashLogo extends StatelessWidget {
  const _SplashLogo();

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return ColoredBox(
      color: dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      child: Center(
        child: Image.asset('assets/images/brand/logo_mark.png', width: 200, height: 200, excludeFromSemantics: true),
      ),
    );
  }
}
