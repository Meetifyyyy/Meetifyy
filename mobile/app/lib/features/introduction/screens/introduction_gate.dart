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
  /// True when this screen is the app's first frame: the native splash then
  /// lifts straight onto the slides.
  bool _underSplash = false;
  bool _checked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_checked) return;
    _checked = true;
    // Nothing waits for the server. The saved profile decides at once
    // (introductionDueProvider), and the refresh that follows every start
    // corrects it in place: an account that finished on the website leaves
    // the slides as soon as `/api/auth/me` says so. At a cold start the splash
    // waits only for the first slide's pictures (local, FirstFrameGate's cap).
    if (!FirstFrameGate.holding) return;
    _underSplash = true;
    FirstFrameGate.waitFor(introductionPicturesReady(context));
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
    // Under the splash it lifts onto the slides themselves; anywhere else
    // (after sign-up, after the profile changes) they fade in.
    if (_underSplash) return ColoredBox(color: context.colors.bgMain, child: _slides);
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

