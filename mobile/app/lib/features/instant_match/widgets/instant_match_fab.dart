import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../application/instant_match_controller.dart';
import 'art/im_icons.dart';
import 'countdown.dart';

/// Floating 56×56 Instant Match dock mounted on `/home` via `NavChrome.launcher`
/// (`InstantMatchFAB.jsx` + `instant-match-fab.css`).
class InstantMatchFab extends ConsumerStatefulWidget {
  const InstantMatchFab({super.key, required this.visibleOnRoute});

  final bool visibleOnRoute;

  @override
  ConsumerState<InstantMatchFab> createState() => _InstantMatchFabState();
}

class _InstantMatchFabState extends ConsumerState<InstantMatchFab> with SingleTickerProviderStateMixin {
  late final AnimationController _orbit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  Timer? _ringRefresh;
  Timer? _peekTimer;
  InstantMatchButtonState? _lastState;
  String? _peekLabel;

  @override
  void initState() {
    super.initState();
    _ringRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ringRefresh?.cancel();
    _peekTimer?.cancel();
    _orbit.dispose();
    super.dispose();
  }

  void _syncOrbit(InstantMatchButtonState bs, bool disableAnim) {
    final spin = bs == InstantMatchButtonState.searching || bs == InstantMatchButtonState.reconnecting;
    if (disableAnim || !spin) {
      _orbit.stop();
      return;
    }
    final dur = bs == InstantMatchButtonState.reconnecting
        ? const Duration(milliseconds: 3200)
        : const Duration(milliseconds: 1100);
    if (_orbit.duration != dur) _orbit.duration = dur;
    if (!_orbit.isAnimating) {
      unawaited(_orbit.repeat());
    }
  }

  void _maybePeek(InstantMatchButtonState bs) {
    if (_lastState == bs) return;
    _lastState = bs;
    final label = switch (bs) {
      InstantMatchButtonState.searching => 'Searching…',
      InstantMatchButtonState.reconnecting => 'Reconnecting…',
      InstantMatchButtonState.ended => 'Ended',
      InstantMatchButtonState.error => 'Retry match',
      _ => null,
    };
    _peekTimer?.cancel();
    if (label == null) {
      if (_peekLabel != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _peekLabel = null);
        });
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _peekLabel = label);
      _peekTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _peekLabel = null);
      });
    });
  }

  void _peekNow(String label) {
    unawaited(HapticFeedback.selectionClick());
    _peekTimer?.cancel();
    setState(() => _peekLabel = label);
    _peekTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _peekLabel = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final online = ref.watch(onlineProvider);
    final im = ref.watch(instantMatchProvider);
    final bs = im.buttonState;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    _syncOrbit(bs, disableAnim);
    _maybePeek(bs);

    final show =
        widget.visibleOnRoute &&
        user?.isVerified == true &&
        online &&
        !im.sheetOpen &&
        !im.chatOverlayOpen &&
        bs != InstantMatchButtonState.responding;

    if (!show) return const SizedBox.shrink();

    final colors = context.colors;
    final isEnded = bs == InstantMatchButtonState.ended;
    final isMatched = bs == InstantMatchButtonState.matched;
    final isSearching = bs == InstantMatchButtonState.searching || bs == InstantMatchButtonState.reconnecting;
    final isInitializing = bs == InstantMatchButtonState.initializing;

    double matchRingProgress = 1.0;
    if (isMatched) {
      final exp = im.chat?.expiresAtMs ?? im.recentMatch?.expiresAtMs;
      if (exp != null) {
        final start =
            im.chat?.createdAtMs ?? im.recentMatch?.matchedAtMs ?? (exp - const Duration(hours: 24).inMilliseconds);
        final total = math.max(1, exp - start);
        final left = exp - DateTime.now().millisecondsSinceEpoch;
        matchRingProgress = (left / total).clamp(0.0, 1.0);
      }
    }

    final semantic = switch (bs) {
      InstantMatchButtonState.searching => 'Instant Match: Searching',
      InstantMatchButtonState.matched =>
        im.unreadCount > 0 ? 'Instant Match: Matched, ${im.unreadCount} unread messages' : 'Instant Match: Matched',
      InstantMatchButtonState.ended => 'Instant Match: Ended',
      _ => 'Instant Match',
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_peekLabel != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: colors.border),
              boxShadow: const [BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.12), blurRadius: 12, offset: Offset(0, 3))],
            ),
            child: Text(
              _peekLabel!,
              style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w600, color: colors.textMain),
            ),
          ),
          const SizedBox(width: 8),
        ],
        GestureDetector(
          // Press and hold: says what Instant Match is doing right now.
          onLongPress: () => _peekNow(switch (bs) {
            InstantMatchButtonState.searching => 'Searching…',
            InstantMatchButtonState.reconnecting => 'Reconnecting…',
            InstantMatchButtonState.initializing => 'Getting ready…',
            InstantMatchButtonState.matched => 'Matched',
            InstantMatchButtonState.ended => 'Ended',
            InstantMatchButtonState.error => 'Retry match',
            _ => 'Instant Match',
          }),
          child: Pressable(
            onTap: isInitializing ? null : () => ref.read(instantMatchProvider.notifier).openSheet(),
            pressedScale: 0.92,
            semanticLabel: semantic,
            child: SizedBox(
              width: 64,
              height: 64,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  if (isSearching)
                    Positioned.fill(
                      child: AnimatedBuilder(
                        animation: _orbit,
                        builder: (context, _) => Transform.rotate(
                          angle: _orbit.value * math.pi * 2,
                          child: CustomPaint(painter: _OrbitRingPainter(colors.primaryInk)),
                        ),
                      ),
                    ),
                  if (isMatched)
                    Positioned.fill(
                      child: FabCountdownRing(progress: matchRingProgress, color: colors.primaryInk),
                    ),
                  // The glass button of the app (primary tone, a circle), as the
                  // post actions' share button is drawn (owner, 2026-11-25).
                  DecoratedBox(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(color: Color.fromRGBO(37, 99, 235, 0.30), blurRadius: 16, offset: Offset(0, 6)),
                      ],
                    ),
                    child: Opacity(
                      opacity: isInitializing ? 0.65 : 1,
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: GlassSurface(
                          tone: isEnded ? GlassTone.neutral : GlassTone.primary,
                          shape: GlassShape.circle,
                          child: Center(
                            child: isMatched
                                ? const MeetifyyIcon(MeetifyyIcons.messageCircle, size: 24, color: Color(0xFFFFFFFF))
                                : MatchMark(size: 24, color: isEnded ? colors.textMuted : const Color(0xFFFFFFFF)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (isMatched && im.unreadCount > 0)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.bgWhite, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  const _OrbitRingPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - 3) / 2;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      0,
      math.pi * 1.15,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _OrbitRingPainter old) => old.color != color;
}
