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
({bool celebrate, String? nextStored}) resolveVerificationCelebration(
  String? previous,
  String? current,
) {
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
    dismissible: true,
    semanticLabel: 'Your account has been verified',
    style: const DragSheetStyle(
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
    ref.watch(
      sessionControllerProvider.select(
        (s) => (s.status, s.fromCache, s.user?.id, s.user?.verificationStatus),
      ),
    );
    _check();
    return const SizedBox.shrink();
  }
}

class _VerifiedWelcomeBody extends StatelessWidget {
  const _VerifiedWelcomeBody();

  static const _benefits = <({IconPathData icon, String title, String body})>[
    (
      icon: MeetifyyIcons.messageSquare,
      title: 'Message people',
      body: 'Start conversations and reply to people who message you.',
    ),
    (
      icon: MeetifyyIcons.send,
      title: 'Share posts',
      body: 'Post to your feed and to the communities you are in.',
    ),
    (
      icon: MeetifyyIcons.users,
      title: 'Start communities',
      body: 'Create groups built around what you actually care about.',
    ),
    (
      icon: MeetifyyIcons.calendar,
      title: 'Plan activities and Instant Match',
      body: 'Create activities and meet someone new in a quick match.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final compact = MediaQuery.sizeOf(context).width <= 480;
    final badgeSize = compact ? 56.0 : 64.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: reduce ? 1.0 : 0.7, end: 1.0),
            duration: reduce ? Duration.zero : const Duration(milliseconds: 340),
            curve: const Cubic(0.16, 1, 0.3, 1),
            builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
            child: Container(
              width: badgeSize,
              height: badgeSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.toastTintSuccess,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                MeetifyyIcons.checkCircle2,
                size: 30,
                color: colors.success,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Your account has been verified',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: compact ? 19.2 : 21.6,
            weight: FontWeight.w700,
            height: 1.3,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6.4),
        Text(
          "You now have full access to Meetifyy. Here's what just opened up.",
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 14.72,
            height: 1.6,
            color: colors.textLight,
          ),
        ),
        const SizedBox(height: 24),
        Column(
          children: [
            for (var i = 0; i < _benefits.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.confirmIconPrimaryBg,
                      borderRadius: BorderRadius.circular(Radii.md),
                    ),
                    alignment: Alignment.center,
                    child: MeetifyyIcon(
                      _benefits[i].icon,
                      size: 17,
                      color: colors.confirmIconPrimary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _benefits[i].title,
                          style: MeetifyyFonts.interStyle(
                            size: 14.4,
                            weight: TypeScale.semibold,
                            color: colors.textMain,
                          ),
                        ),
                        const SizedBox(height: 1.6),
                        Text(
                          _benefits[i].body,
                          style: MeetifyyFonts.interStyle(
                            size: 13.44,
                            height: 1.5,
                            color: colors.textLight,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: ActionButton(
            label: 'Continue',
            tone: ActionButtonTone.primary,
            onPressed: () => DragSheet.of(context).close(),
          ),
        ),
      ],
    );
  }
}
