import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/system_ui/system_bars.dart';
import '../application/confessions_controller.dart';
import '../domain/confession_rules.dart';
import '../widgets/handle_mark.dart';

/// Composer trigger card at the top of the Confessions feed (`ComposerTrigger`).
class ConfessionComposerTrigger extends StatelessWidget {
  const ConfessionComposerTrigger({
    super.key,
    required this.handle,
    required this.onOpen,
  });

  final String? handle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const brand = Color(confessionBrandHex);
    return Pressable(
      onTap: onOpen,
      semanticLabel: 'Write a confession',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.borderLight),
        ),
        child: Row(
          children: [
            HandleMark(handle: handle, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Write a confession…',
                style: MeetifyyFonts.interStyle(
                  size: 15,
                  color: colors.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: brand.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const MeetifyyIcon(
                MeetifyyIcons.pencil,
                size: 18,
                color: brand,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the near-fullscreen anonymous composer sheet (`ConfessionComposer.jsx`).
///
/// Draft text persists inside [confessionsProvider] across accidental close and
/// clears only on `201` post or `409 duplicate_confession`.
Future<void> showConfessionComposerSheet(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    _ConfessionComposerRoute(),
  );
}

class _ConfessionComposerRoute extends PageRoute<void> {
  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => const Color.fromRGBO(0, 0, 0, 0.55);

  @override
  String? get barrierLabel => 'Close composer';

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: const Cubic(0.22, 1, 0.36, 1),
      reverseCurve: Curves.easeIn,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(curved),
      child: const _ConfessionComposerSheetBody(),
    );
  }
}

class _ConfessionComposerSheetBody extends ConsumerStatefulWidget {
  const _ConfessionComposerSheetBody();

  @override
  ConsumerState<_ConfessionComposerSheetBody> createState() =>
      _ConfessionComposerSheetBodyState();
}

class _ConfessionComposerSheetBodyState
    extends ConsumerState<_ConfessionComposerSheetBody> {
  late final TextEditingController _ctrl = TextEditingController(
    text: ref.read(confessionsProvider).composerDraft,
  );
  final FocusNode _focus = FocusNode();

  double _dragY = 0;
  bool _submitting = false;
  bool _shortTip = false;
  Timer? _shortTipTimer;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _shortTipTimer?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _showShortTip() {
    _shortTipTimer?.cancel();
    setState(() => _shortTip = true);
    _shortTipTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _shortTip = false);
    });
  }

  Future<void> _submit() async {
    final trimmed = _ctrl.text.trim();
    final len = confessionRuneLength(_ctrl.text);
    if (len < confessionMinLength && !_submitting) {
      _showShortTip();
      return;
    }
    if (len > confessionMaxLength || _submitting) return;
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final created = await ref.read(apiProvider).confessions.create(trimmed);
      if (!mounted) return;
      _ctrl.clear();
      ref.read(confessionsProvider.notifier).prependCreated(created);
      _focus.unfocus();
      Navigator.of(context, rootNavigator: true).pop();
    } on HttpFailure catch (err) {
      if (!mounted) return;
      if (err.code == 'duplicate_confession') {
        _ctrl.clear();
        ref.read(confessionsProvider.notifier).setComposerDraft('');
        unawaited(ref.read(confessionsProvider.notifier).refreshFeed());
        ref.read(toastsProvider).success('Already posted');
        _focus.unfocus();
        Navigator.of(context, rootNavigator: true).pop();
        return;
      }
      if (err.code == 'content_invalid') {
        setState(
          () => _error =
              'Confessions need $confessionMinLength–$confessionMaxLength characters.',
        );
      } else if (err.code == 'confession_profile_required') {
        setState(() => _error = 'Choose your anonymous name first.');
        ref.read(confessionsProvider.notifier).clearHandleMissing();
      } else if (err.code == 'rate_limited' || err.status == 429) {
        setState(
          () => _error = err.message.isNotEmpty
              ? err.message
              : "You're posting a lot. Take a breath and try again soon.",
        );
      } else {
        setState(
          () => _error = err.message.isNotEmpty
              ? err.message
              : "Couldn't post. Try again.",
        );
      }
    } on Object {
      if (mounted) {
        setState(() => _error = "Couldn't post. Try again.");
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _close() {
    _focus.unfocus();
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mq = MediaQuery.of(context);
    final topInset = mq.padding.top;
    final kbBottom = mq.viewInsets.bottom;
    final bottomInset = mq.padding.bottom;
    final sheetHeight = math.max(320.0, mq.size.height - topInset - 10);
    final len = confessionRuneLength(_ctrl.text);
    final over = len > confessionMaxLength;
    final tooShort = len < confessionMinLength;
    final ratio = (len / confessionMaxLength).clamp(0.0, 1.0);
    final remaining = confessionMaxLength - len;
    const brand = Color(confessionBrandHex);

    return Align(
      alignment: Alignment.bottomCenter,
      child: Transform.translate(
        offset: Offset(0, _dragY),
        child: SystemBarsRegion(
          dark: colors.isDark,
          child: Container(
            height: sheetHeight,
            width: double.infinity,
            decoration: BoxDecoration(
              color: colors.isDark ? const Color(0xFF141418) : colors.bgWhite,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header-only drag handle so multiline selection is never hijacked.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (d) {
                    if (d.delta.dy > 0) _focus.unfocus();
                    setState(() => _dragY = math.max(0.0, _dragY + d.delta.dy));
                  },
                  onVerticalDragEnd: (d) {
                    if (_dragY > 110 || d.velocity.pixelsPerSecond.dy > 550) {
                      _close();
                    } else {
                      setState(() => _dragY = 0);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: colors.borderLight),
                      ),
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Row(
                          children: [
                            Pressable(
                              onTap: _close,
                              semanticLabel: 'Close',
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: colors.bgSoft,
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: MeetifyyIcon(
                                  MeetifyyIcons.x,
                                  size: 20,
                                  color: colors.textMain,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                'New confession',
                                textAlign: TextAlign.center,
                                style: MeetifyyFonts.interStyle(
                                  size: 16.5,
                                  weight: FontWeight.w700,
                                  color: colors.textMain,
                                ),
                              ),
                            ),
                            Pressable(
                              onTap: (over || _submitting)
                                  ? null
                                  : () => unawaited(_submit()),
                              enabled: !(over || _submitting),
                              semanticLabel: _submitting ? 'Posting' : 'Post',
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: tooShort || over
                                      ? colors.bgSoft
                                      : brand,
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: _submitting
                                    ? MeetifyySpinner(
                                        size: 18,
                                        color: tooShort
                                            ? colors.textMuted
                                            : const Color(0xFFFFFFFF),
                                      )
                                    : MeetifyyIcon(
                                        MeetifyyIcons.send,
                                        size: 19,
                                        color: tooShort || over
                                            ? colors.textMuted
                                            : const Color(0xFFFFFFFF),
                                      ),
                              ),
                            ),
                          ],
                        ),
                        if (_shortTip)
                          Positioned(
                            right: 0,
                            top: 48,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(10),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color.fromRGBO(0, 0, 0, 0.2),
                                    blurRadius: 12,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Text(
                                'Write at least $confessionMinLength characters',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.6,
                                  weight: FontWeight.w600,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // Multiline editor.
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Stack(
                          alignment: Alignment.topLeft,
                          children: [
                            if (_ctrl.text.isEmpty)
                              Text(
                                'What have you never told anyone on campus?',
                                style: MeetifyyFonts.interStyle(
                                  size: 18,
                                  height: 1.45,
                                  color: colors.textMuted,
                                ),
                              ),
                            EditableText(
                              controller: _ctrl,
                              focusNode: _focus,
                              maxLines: null,
                              style: MeetifyyFonts.interStyle(
                                size: 18,
                                height: 1.45,
                                color: colors.textMain,
                              ),
                              cursorColor: brand,
                              backgroundCursorColor: colors.textLight,
                              selectionColor: brand.withValues(alpha: 0.25),
                              selectionControls:
                                  materialTextSelectionHandleControls,
                              contextMenuBuilder: (ctx, editableState) =>
                                  AdaptiveTextSelectionToolbar.editableText(
                                editableTextState: editableState,
                              ),
                              onChanged: (v) {
                                ref
                                    .read(confessionsProvider.notifier)
                                    .setComposerDraft(v);
                                setState(() {
                                  _error = null;
                                  _shortTip = false;
                                });
                              },
                            ),
                          ],
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              color: colors.danger,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // Footer w/ circular SVG-style ring + counter docked cleanly above keyboard.
                Container(
                  padding: EdgeInsets.fromLTRB(
                    18,
                    10,
                    18,
                    math.max(kbBottom, bottomInset) + 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: colors.borderLight),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      SizedBox.square(
                        dimension: 28,
                        child: CustomPaint(
                          painter: _CounterRingPainter(
                            ratio: ratio,
                            trackColor: colors.border,
                            fillColor: over ? colors.danger : brand,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        remaining <= 100
                            ? '$remaining'
                            : '$len/$confessionMaxLength',
                        style: MeetifyyFonts.interStyle(
                          size: 13.2,
                          weight: FontWeight.w600,
                          color: over ? colors.danger : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CounterRingPainter extends CustomPainter {
  const _CounterRingPainter({
    required this.ratio,
    required this.trackColor,
    required this.fillColor,
  });

  final double ratio;
  final Color trackColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 2.5;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
    if (ratio > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * ratio,
        false,
        Paint()
          ..color = fillColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CounterRingPainter oldDelegate) =>
      oldDelegate.ratio != ratio ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.fillColor != fillColor;
}
