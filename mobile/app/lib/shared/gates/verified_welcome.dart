import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';
import '../../core/storage/local_flags.dart';

const String verifiedStatusCode = 'VERIFIED';

/// Decides whether an account just transitioned into verified status
/// (`frontend/src/shared/lib/verificationCelebration.js`).
///
/// The first observation for an account is recorded silently so already-verified
/// users are never congratulated retroactively.
({bool celebrate, String? nextStored}) resolveVerificationCelebration(String? previous, String? current) {
  if (current == null || current.isEmpty) {
    return (celebrate: false, nextStored: null);
  }
  final celebrate =
      current == verifiedStatusCode && previous != null && previous.isNotEmpty && previous != verifiedStatusCode;
  final nextStored = previous == current ? null : current;
  return (celebrate: celebrate, nextStored: nextStored);
}

/// Opens the verified celebration dialog (`VerifiedWelcome.jsx`).
Future<void> showVerifiedWelcomePreview(BuildContext context) {
  return showDragSheet<void>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    // Only Continue on the last slide closes it: not a tap outside, not Back.
    dismissible: false,
    semanticLabel: 'Your account has been verified',
    // Its own motion: grows from 86 % with a soft settle past rest (about
    // 0.8 %), and leaves shrinking to 92 % on a plain ease, no wind-up.
    style: const DragSheetStyle(
      dialogScaleFrom: 0.86,
      dialogExitScale: 0.92,
      dialogEnterCurve: BackOutCurve(1.2),
      dialogExitCurve: Curves.easeInCubic,
      dialogRadius: 28,
      dialogWidth: 460,
      dialogPadding: EdgeInsets.fromLTRB(24, 28, 24, 24),
    ),
    builder: (sheetContext) => const _VerifiedWelcomeBody(),
  );
}

/// Watches confirmed verification transitions and opens the celebration once.
class VerifiedWelcomeHost extends ConsumerStatefulWidget {
  const VerifiedWelcomeHost({super.key, required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  ConsumerState<VerifiedWelcomeHost> createState() => _VerifiedWelcomeHostState();
}

class _VerifiedWelcomeHostState extends ConsumerState<VerifiedWelcomeHost> {
  String _lastObservedKey = '';
  bool _opening = false;

  void _check() {
    final session = ref.read(sessionControllerProvider);
    final user = session.user;
    if (session.status != SessionStatus.signedIn ||
        session.fromCache ||
        user == null ||
        user.verificationStatus == null ||
        user.verificationStatus!.isEmpty) {
      return;
    }

    final status = user.verificationStatus!;
    final obsKey = '${user.id}:$status';
    if (_lastObservedKey == obsKey) return;
    _lastObservedKey = obsKey;
    unawaited(_evaluateTransition(user.id, status));
  }

  Future<void> _evaluateTransition(String userId, String status) async {
    final store = ref.read(localFlagsProvider);
    final flagKey = verifiedCelebrationFlagKey(userId);
    final previous = await store.readString(flagKey);
    final result = resolveVerificationCelebration(previous, status);
    if (result.nextStored != null) {
      await store.writeString(flagKey, result.nextStored!);
    }
    if (!result.celebrate || _opening || !mounted) return;
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;
    _opening = true;
    try {
      await showVerifiedWelcomePreview(navContext);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(sessionControllerProvider.select((s) => (s.status, s.fromCache, s.user?.id, s.user?.verificationStatus)));
    _check();
    return const SizedBox.shrink();
  }
}

/// The verified celebration as six slides (owner, 2026-11-27): the badge and
/// "verified", then one slide per benefit, then "You're all set" with
/// Continue. Swipe or tap Next; the dots show where you are.
class _VerifiedWelcomeBody extends StatefulWidget {
  const _VerifiedWelcomeBody();

  /// Each benefit's 3D icon (owner's artwork) in assets/images/info.
  static const _benefits = <({String art, String title, String body})>[
    (
      art: 'verified_message',
      title: 'Message people',
      body: 'Start conversations and reply to people who message you.',
    ),
    (art: 'verified_share', title: 'Share posts', body: 'Post to your feed and to the communities you are in.'),
    (
      art: 'verified_community',
      title: 'Start communities',
      body: 'Create groups built around what you actually care about.',
    ),
    (
      art: 'verified_calendar',
      title: 'Plan activities and Instant Match',
      body: 'Create activities and meet someone new in a quick match.',
    ),
  ];

  static const int _count = 6;

  @override
  State<_VerifiedWelcomeBody> createState() => _VerifiedWelcomeBodyState();
}

class _VerifiedWelcomeBodyState extends State<_VerifiedWelcomeBody> {
  final PageController _pages = PageController();

  bool _precached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Decode every slide's art up front, at the size drawn, so no image
    // decodes mid-swipe.
    if (_precached) return;
    _precached = true;
    final px = (132 * MediaQuery.devicePixelRatioOf(context)).round();
    final big = (160 * MediaQuery.devicePixelRatioOf(context)).round();
    for (final name in const [
      'verified_badge',
      'verified_message',
      'verified_share',
      'verified_community',
      'verified_calendar',
      'verified_all_set',
    ]) {
      unawaited(
        precacheImage(
          ResizeImage(
            AssetImage('assets/images/info/$name.webp'),
            width: name == 'verified_all_set' ? big : px,
            height: name == 'verified_all_set' ? big : px,
          ),
          context,
        ),
      );
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// The live page position (fractional mid-swipe).
  double get _page => _pages.hasClients && _pages.position.haveDimensions ? (_pages.page ?? 0) : 0;

  void _next() {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _pages.jumpToPage(_page.round() + 1);
    } else {
      unawaited(
        // An even ease, not a fast start: the slide reads as one motion.
        _pages.nextPage(duration: const Duration(milliseconds: 520), curve: Curves.easeInOutCubic),
      );
    }
  }

  Widget _art(BuildContext context, String name, double size) {
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return Image.asset(
      'assets/images/info/$name.webp',
      width: size,
      height: size,
      cacheWidth: px,
      cacheHeight: px,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
    );
  }

  Widget _slide(
    BuildContext context, {
    required String art,
    required String title,
    required String body,
    double artSize = 132,
  }) {
    final colors = context.colors;
    // Each slide is its own layer: a swipe only moves it.
    return RepaintBoundary(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _art(context, art, artSize),
          const SizedBox(height: 22),
          Text(
            title,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: 21, weight: FontWeight.w800, height: 1.25, color: colors.textMain),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: 14.7, height: 1.55, color: colors.textLight),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const benefits = _VerifiedWelcomeBody._benefits;
    final scaler = MediaQuery.textScalerOf(context);
    // Tall enough for the art, a two-line title and a three-line body.
    final height = 300 + (MeetifyyFonts.scaledLine(scaler, size: 14.7, height: 1.55) - 14.7 * 1.55) * 3;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: height,
          child: PageView(
            controller: _pages,
            physics: const _SoftPagePhysics(),
            allowImplicitScrolling: true, // the next slide is built ahead
            children: [
              for (final (i, slide) in [
                _slide(
                  context,
                  art: 'verified_badge',
                  title: 'Your account has been verified',
                  body: 'You now have full access to Meetifyy. Swipe to see what just opened up.',
                ),
                for (final b in benefits) _slide(context, art: b.art, title: b.title, body: b.body),
                _slide(
                  context,
                  art: 'verified_all_set',
                  artSize: 160, // the mascot reads a little larger
                  title: "You're all set",
                  body: 'Everything is unlocked. Go say hi to your campus.',
                ),
              ].indexed)
                // The slide being left shrinks and fades; the one coming in
                // grows and fades in, both tied to the swipe.
                AnimatedBuilder(
                  animation: _pages,
                  child: slide,
                  builder: (context, child) {
                    final d = (_page - i).abs().clamp(0.0, 1.0);
                    return Opacity(
                      opacity: 1 - 0.65 * d,
                      child: Transform.scale(scale: 1 - 0.14 * d, child: child),
                    );
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Dots and button follow the live page position, so they move with
        // the finger and never rebuild the slides.
        AnimatedBuilder(
          animation: _pages,
          builder: (context, _) {
            final page = _page;
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _VerifiedWelcomeBody._count; i++)
                  Builder(
                    builder: (context) {
                      final near = (1 - (page - i).abs()).clamp(0.0, 1.0);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: 8 + 16 * near,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Color.lerp(colors.textMuted.withValues(alpha: 0.35), colors.primaryInk, near),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 22),
        // Next becomes Continue as the last slide slides in: one cross-fade
        // tied to the swipe, not a swap.
        SizedBox(
          width: double.infinity,
          child: AnimatedBuilder(
            animation: _pages,
            builder: (context, _) {
              final t = (_page - (_VerifiedWelcomeBody._count - 2)).clamp(0.0, 1.0);
              return Stack(
                // Both buttons take the full width.
                fit: StackFit.passthrough,
                children: [
                  IgnorePointer(
                    ignoring: t >= 0.5,
                    child: Opacity(
                      opacity: 1 - t,
                      child: ActionButton(label: 'Next', tone: ActionButtonTone.secondary, onPressed: _next),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: t < 0.5,
                      child: Opacity(
                        opacity: t,
                        child: ActionButton(
                          label: 'Continue',
                          tone: ActionButtonTone.primary,
                          onPressed: () => DragSheet.of(context).close(),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Page snapping with a softer, critically damped spring: a swipe settles
/// smoothly onto the slide instead of snapping fast and bouncing.
class _SoftPagePhysics extends PageScrollPhysics {
  const _SoftPagePhysics({super.parent});

  @override
  _SoftPagePhysics applyTo(ScrollPhysics? ancestor) => _SoftPagePhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(mass: 1, stiffness: 90, ratio: 1);
}
