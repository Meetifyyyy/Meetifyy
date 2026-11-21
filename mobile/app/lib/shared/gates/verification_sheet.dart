import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../app/router/routes.dart';
import '../../core/network/api_error_hooks.dart';
import '../../core/session/session_controller.dart';

/// Opens the Account Verification Required modal (`VerificationModal.jsx`).
Future<void> showVerificationSheet(
  BuildContext context, {
  String? message,
  bool isPending = false,
  VoidCallback? onVerify,
}) {
  return showDragSheet<void>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    dismissible: true,
    semanticLabel: 'Account Verification Required',
    style: const DragSheetStyle(
      dialogWidth: 420,
      dialogPadding: EdgeInsets.fromLTRB(24, 32, 24, 28),
    ),
    builder: (sheetContext) => _VerificationSheetBody(
      message: message,
      isPending: isPending,
      onVerify: onVerify,
    ),
  );
}

/// Global listener that opens [showVerificationSheet] whenever
/// [verificationPromptProvider] opens (explicit gate or 403 `VERIFICATION_REQUIRED`).
class VerificationSheetHost extends ConsumerStatefulWidget {
  const VerificationSheetHost({super.key, required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  ConsumerState<VerificationSheetHost> createState() => _VerificationSheetHostState();
}

class _VerificationSheetHostState extends ConsumerState<VerificationSheetHost> {
  int _shownEpoch = -1;
  bool _sheetOpen = false;

  void _maybeOpen(VerificationPromptState prompt) {
    if (!prompt.open || _sheetOpen || _shownEpoch == prompt.epoch) return;
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null) return;
    _shownEpoch = prompt.epoch;
    _sheetOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_open(prompt.reason));
    });
  }

  Future<void> _open(String reason) async {
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null) {
      _sheetOpen = false;
      return;
    }
    try {
      final isPending = ref.read(sessionControllerProvider).user?.isVerificationPending ?? false;
      await showVerificationSheet(
        navContext,
        message: reason,
        isPending: isPending,
        onVerify: () {
          final ctx = widget.navigatorKey.currentContext;
          if (ctx != null && ctx.mounted) ctx.go(Routes.settingsPanel('verification'));
        },
      );
    } finally {
      _sheetOpen = false;
      if (mounted) ref.read(verificationPromptProvider.notifier).close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final prompt = ref.watch(verificationPromptProvider);
    _maybeOpen(prompt);
    return const SizedBox.shrink();
  }
}

class _VerificationSheetBody extends StatelessWidget {
  const _VerificationSheetBody({
    required this.message,
    required this.isPending,
    this.onVerify,
  });

  final String? message;
  final bool isPending;
  final VoidCallback? onVerify;

  static const _defaultMessage =
      'A quick live selfie confirms you are a real person. It is needed to message people, post, and create communities or activities.';

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = colors.isDark;
    final pendingBg =
        isDark ? const Color.fromRGBO(234, 179, 8, 0.16) : const Color.fromRGBO(234, 179, 8, 0.12);
    final pendingBorder =
        isDark ? const Color.fromRGBO(234, 179, 8, 0.35) : const Color.fromRGBO(234, 179, 8, 0.28);
    final pendingText = isDark ? const Color(0xFFFACC15) : const Color(0xFFCA8A04);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: -16,
          right: -8,
          child: Semantics(
            button: true,
            label: 'Close modal',
            child: Pressable(
              onTap: () => DragSheet.of(context).close(),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(MeetifyyIcons.x, size: 16, color: colors.textMuted),
              ),
            ),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colors.confirmIconPrimaryBg,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                MeetifyyIcons.lockKeyhole,
                size: 28,
                color: colors.confirmIconPrimary,
              ),
            ),
            const SizedBox(height: 18.4),
            Text(
              'Account Verification Required',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 20,
                weight: FontWeight.w700,
                letterSpacingEm: -0.015,
                height: 1.3,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 330),
              child: Text(
                (message != null && message!.trim().isNotEmpty) ? message! : _defaultMessage,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.44,
                  height: 1.5,
                  color: isDark ? colors.textMuted : colors.textLight,
                ),
              ),
            ),
            const SizedBox(height: 22),
            if (isPending) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 15.2, vertical: 12),
                decoration: BoxDecoration(
                  color: pendingBg,
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(color: pendingBorder),
                ),
                child: Row(
                  children: [
                    MeetifyyIcon(MeetifyyIcons.info, size: 20, color: pendingText),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Verification Under Review',
                            style: MeetifyyFonts.interStyle(
                              size: 13.44,
                              weight: TypeScale.semibold,
                              color: pendingText,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Your live selfie is being reviewed by our moderators.',
                            style: MeetifyyFonts.interStyle(
                              size: 12.48,
                              height: 1.35,
                              color: pendingText.withValues(alpha: 0.9),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
            SizedBox(
              width: double.infinity,
              child: ActionButton(
                label: isPending ? 'Check Verification Status' : 'Verify with live selfie',
                tone: ActionButtonTone.primary,
                onPressed: () {
                  DragSheet.of(context).close();
                  onVerify?.call();
                },
              ),
            ),
            const SizedBox(height: 9.6),
            SizedBox(
              width: double.infinity,
              child: ActionButton(
                label: 'Maybe Later',
                tone: ActionButtonTone.secondary,
                onPressed: () => DragSheet.of(context).close(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
