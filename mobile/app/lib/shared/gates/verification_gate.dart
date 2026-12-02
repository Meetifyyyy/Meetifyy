import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../app/router/routes.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/verification_state.dart';

/// Wraps gated content or actions for unverified accounts (`VerificationGate.jsx`).
class VerificationGate extends ConsumerWidget {
  const VerificationGate({
    super.key,
    required this.child,
    this.message =
        'Verify with a live selfie to message people, post, and create communities or activities. It keeps Meetifyy safe and trusted.',
    this.fallback,
    this.fullPage = false,
    this.backLabel,
    this.onBack,
  });

  final Widget child;
  final String message;
  final Widget? fallback;
  final bool fullPage;
  final String? backLabel;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionControllerProvider).user;
    // The prompt shows only where the account is KNOWN not to be verified.
    // Unknown (loading, a saved profile, a failed refresh) lets the content
    // through: the server refuses an unverified action either way.
    if (!ref.watch(verificationStateProvider).isKnownNotVerified) return child;
    if (fallback != null && !fullPage) return fallback!;

    final isPending = user?.isVerificationPending ?? false;
    final colors = context.colors;
    final isDark = colors.isDark;
    final pendingBg =
        isDark ? const Color.fromRGBO(234, 179, 8, 0.16) : const Color.fromRGBO(234, 179, 8, 0.12);
    final pendingBorder =
        isDark ? const Color.fromRGBO(234, 179, 8, 0.35) : const Color.fromRGBO(234, 179, 8, 0.28);
    final pendingText = isDark ? const Color(0xFFFACC15) : const Color(0xFFCA8A04);

    if (fullPage) {
      final path = GoRouter.maybeOf(context)?.routeInformationProvider.value.uri.path ?? '';
      final String resolvedBackLabel =
          backLabel ?? (path.startsWith('/crew') ? 'Back to Crew' : 'Back to Home');
      final bg = isDark ? const Color(0xFF000000) : colors.bgWhite;

      return ColoredBox(
        color: bg,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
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
                  const SizedBox(height: 20),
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
                  Text(
                    'Verify your account to unlock full access to Meetifyy. This helps us maintain a safe and trusted community.',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(
                      size: 13.44,
                      height: 1.5,
                      color: isDark ? colors.textMuted : colors.textLight,
                    ),
                  ),
                  const SizedBox(height: 24),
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
                      onPressed: () => context.go(Routes.settingsPanel('verification')),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ActionButton(
                      label: resolvedBackLabel,
                      tone: ActionButtonTone.secondary,
                      onPressed: onBack ?? () => context.go(Routes.home),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return VerificationBanner(
      message: message,
      isPending: isPending,
      onVerify: () => context.go(Routes.settingsPanel('verification')),
    );
  }
}

/// Compact inline verification banner (`VerificationGate` non-`fullPage`).
///
/// The entire card is interactive (`onVerify`), layered over an atmospheric
/// gradient with a stochastic dotted-gradient halftone across the lower half.
class VerificationBanner extends StatelessWidget {
  const VerificationBanner({
    super.key,
    this.message =
        'Verify with a live selfie to message people, post, and create communities or activities. It keeps Meetifyy safe and trusted.',
    this.isPending = false,
    required this.onVerify,
  });

  final String message;
  final bool isPending;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = colors.isDark;
    final pendingText = isDark ? const Color(0xFFFACC15) : const Color(0xFFCA8A04);
    final radius = BorderRadius.circular(18);

    final borderColor = isPending
        ? (isDark
            ? const Color.fromRGBO(250, 204, 21, 0.30)
            : const Color.fromRGBO(217, 119, 6, 0.24))
        : (isDark
            ? const Color.fromRGBO(121, 101, 251, 0.30)
            : const Color.fromRGBO(92, 71, 250, 0.22));

    final shadow = isDark
        ? const <BoxShadow>[]
        : [
            cssShadow(
              0,
              6,
              18,
              isPending
                  ? const Color.fromRGBO(217, 119, 6, 0.10)
                  : const Color.fromRGBO(92, 71, 250, 0.08),
            ),
          ];

    final gradientColors = isPending
        ? (isDark
            ? const [Color(0xFF1E1B16), Color(0xFF191713), Color(0xFF261F13)]
            : const [Color(0xFFFFFFFF), Color(0xFFFFFDF5), Color(0xFFFEF3C7)])
        : (isDark
            ? const [Color(0xFF1B1929), Color(0xFF161524), Color(0xFF1D1838)]
            : const [Color(0xFFFFFFFF), Color(0xFFF8F7FF), Color(0xFFEDE9FE)]);

    final radialColors = isPending
        ? (isDark
            ? const [Color.fromRGBO(245, 158, 11, 0.18), Color.fromRGBO(245, 158, 11, 0.0)]
            : const [Color.fromRGBO(245, 158, 11, 0.14), Color.fromRGBO(245, 158, 11, 0.0)])
        : (isDark
            ? const [Color.fromRGBO(92, 71, 250, 0.24), Color.fromRGBO(92, 71, 250, 0.0)]
            : const [Color.fromRGBO(92, 71, 250, 0.14), Color.fromRGBO(92, 71, 250, 0.0)]);

    final emblemColors = isPending
        ? const [Color(0xFFF59E0B), Color(0xFFD97706)]
        : const [Color(0xFF5C47FA), Color(0xFF2563EB)];

    final emblemShadowColor = isPending
        ? const Color.fromRGBO(245, 158, 11, 0.32)
        : const Color.fromRGBO(92, 71, 250, 0.34);

    return Pressable(
      onTap: onVerify,
      pressedScale: 0.985,
      pressedOpacity: 0.95,
      duration: const Duration(milliseconds: 110),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: borderColor),
          boxShadow: shadow,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.55, 1.0],
                      colors: gradientColors,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.15, 1.35),
                      radius: 1.2,
                      colors: radialColors,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _DottedGradientPainter(
                        isDark: isDark,
                        isPending: isPending,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 1,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0x00FFFFFF),
                          isDark
                              ? const Color.fromRGBO(255, 255, 255, 0.16)
                              : const Color.fromRGBO(255, 255, 255, 0.85),
                          const Color(0x00FFFFFF),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 14, 14, 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: emblemColors,
                        ),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.22)),
                        boxShadow: [cssShadow(0, 4, 12, emblemShadowColor)],
                      ),
                      alignment: Alignment.center,
                      child: MeetifyyIcon(
                        isPending ? MeetifyyIcons.clock : MeetifyyIcons.shieldCheck,
                        size: 21,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Verification Required',
                            style: MeetifyyFonts.interStyle(
                              size: 14.5,
                              weight: FontWeight.w700,
                              letterSpacingEm: -0.015,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            message,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 12.8,
                              height: 1.4,
                              color: isDark ? const Color(0xFFB8B8C8) : colors.textLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (isPending)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color.fromRGBO(245, 158, 11, 0.16)
                              : const Color.fromRGBO(245, 158, 11, 0.13),
                          borderRadius: BorderRadius.circular(Radii.full),
                          border: Border.all(
                            color: isDark
                                ? const Color.fromRGBO(250, 204, 21, 0.28)
                                : const Color.fromRGBO(217, 119, 6, 0.22),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: pendingText,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  cssShadow(0, 0, 5, pendingText.withValues(alpha: 0.7)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Under review',
                              style: MeetifyyFonts.interStyle(
                                size: 12.2,
                                weight: TypeScale.semibold,
                                color: pendingText,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color.fromRGBO(255, 255, 255, 0.08)
                              : const Color.fromRGBO(92, 71, 250, 0.09),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark
                                ? const Color.fromRGBO(255, 255, 255, 0.14)
                                : const Color.fromRGBO(92, 71, 250, 0.18),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronRight,
                          size: 17,
                          color: isDark
                              ? const Color.fromRGBO(255, 255, 255, 0.86)
                              : colors.brandPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DottedGradientPainter extends CustomPainter {
  const _DottedGradientPainter({
    required this.isDark,
    required this.isPending,
  });

  final bool isDark;
  final bool isPending;

  static double _dotHash(int x, int y, int salt) {
    var h = ((x * 374761393) ^ (y * 668265263) ^ (salt * 1442695041)) & 0xFFFFFFFF;
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF;
    h = (h ^ (h >> 16)) & 0xFFFFFFFF;
    return (h & 0xFFFF) / 65535.0;
  }

  Color _dotColorAt(double nx) {
    final Color a;
    final Color b;
    final Color c;
    if (isPending) {
      a = isDark ? const Color(0xFFFDE047) : const Color(0xFFD97706);
      b = const Color(0xFFF59E0B);
      c = isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C);
    } else {
      a = isDark ? const Color(0xFF8B7BFF) : const Color(0xFF6D5DFC);
      b = isDark ? const Color(0xFF5C47FA) : const Color(0xFF3B82F6);
      c = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0EA5E9);
    }
    if (nx <= 0.5) {
      return Color.lerp(a, b, nx * 2.0) ?? b;
    }
    return Color.lerp(b, c, (nx - 0.5) * 2.0) ?? b;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const cell = 5.0;
    final bandStart = size.height * 0.36;
    final bandHeight = math.max(1.0, size.height - bandStart);
    final cols = (size.width / cell).ceil();
    final rows = (bandHeight / cell).ceil();
    final maxAlpha = isDark ? 0.62 : 0.46;
    final paint = Paint()..style = PaintingStyle.fill;

    for (var row = 0; row <= rows; row++) {
      final baseY = bandStart + row * cell;
      for (var col = 0; col <= cols; col++) {
        final baseX = col * cell;
        final nx = (baseX / size.width).clamp(0.0, 1.0);
        final ty = ((baseY - bandStart) / bandHeight).clamp(0.0, 1.0);
        final contour = (ty + 0.08 * math.sin(nx * math.pi * 2.4 + 0.5) * (1.0 - ty)).clamp(0.0, 1.0);

        final u = _dotHash(col, row, 1);
        final prob = math.pow(contour, 2.15).toDouble() * 0.94;
        if (u < prob) {
          final jx = (_dotHash(col, row, 2) - 0.5) * 0.84 * cell;
          final jy = (_dotHash(col, row, 3) - 0.5) * 0.84 * cell;
          final cx = baseX + jx;
          final cy = baseY + jy;
          if (cx >= -2 && cx <= size.width + 2 && cy >= bandStart - 2 && cy <= size.height + 2) {
            final rHash = _dotHash(col, row, 4);
            final radius = (0.55 + 1.05 * math.pow(contour, 1.2).toDouble()) * (0.78 + 0.44 * rHash);
            final alpha = maxAlpha * (0.16 + 0.84 * math.pow(contour, 1.15).toDouble());
            paint.color = _dotColorAt((cx / size.width).clamp(0.0, 1.0)).withValues(alpha: alpha);
            canvas.drawCircle(Offset(cx, cy), radius, paint);
          }
        }

        if (ty > 0.68) {
          final microU = _dotHash(col, row, 5);
          final microProb = math.pow((ty - 0.68) / 0.32, 1.5).toDouble() * 0.45;
          if (microU < microProb) {
            final mcx = baseX + (_dotHash(col, row, 6) - 0.5) * 0.9 * cell;
            final mcy = baseY + (_dotHash(col, row, 7) - 0.5) * 0.9 * cell;
            if (mcx >= -1 && mcx <= size.width + 1 && mcy >= bandStart && mcy <= size.height + 1) {
              final mr = 0.55 + 0.35 * _dotHash(col, row, 8);
              final mAlpha = maxAlpha * (0.28 + 0.45 * _dotHash(col, row, 9));
              paint.color = _dotColorAt((mcx / size.width).clamp(0.0, 1.0)).withValues(alpha: mAlpha);
              canvas.drawCircle(Offset(mcx, mcy), mr, paint);
            }
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_DottedGradientPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.isPending != isPending;
}
