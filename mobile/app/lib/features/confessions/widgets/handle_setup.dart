import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/session/session_controller.dart';
import '../../campus/campus.dart';
import '../application/handle_controller.dart';
import '../domain/confession_rules.dart';

/// Anonymous `@handle` picker shown after [ConfessionsDeck] (`HandleSetup.jsx`).
class HandleSetup extends ConsumerStatefulWidget {
  const HandleSetup({
    super.key,
    required this.onBack,
    required this.onCreated,
  });

  final VoidCallback onBack;
  final ValueChanged<ConfessionProfile?> onCreated;

  @override
  ConsumerState<HandleSetup> createState() => _HandleSetupState();
}

class _HandleSetupState extends ConsumerState<HandleSetup> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 200), () {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final res = await ref.read(handleSetupProvider.notifier).submit();
    if (!mounted) return;
    if (res.toastError != null) {
      ref.read(toastsProvider).error(res.toastError!);
      return;
    }
    if (res.alreadyExisted || res.profile != null) {
      widget.onCreated(res.profile);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final state = ref.watch(handleSetupProvider);
    final user = ref.watch(sessionControllerProvider).user;
    final affEmail = ref.watch(
      campusAffiliationProvider.select((s) => s.status?.affiliation?.collegeEmail),
    );
    const brand = Color(confessionBrandHex);

    if (_ctrl.text != state.handle) {
      _ctrl.value = TextEditingValue(
        text: state.handle,
        selection: TextSelection.collapsed(offset: state.handle.length),
      );
    }

    final traceable = looksIdentifyingHandle(
      state.handle,
      user: user,
      extraEmail: affEmail,
    );

    final ({Color color, String text, bool good, bool bad}) statusInfo =
        state.submitError != null
            ? (color: colors.danger, text: state.submitError!, good: false, bad: true)
            : switch (state.availability) {
                HandleAvailabilityStatus.empty => (
                  color: colors.textMuted,
                  text: '3–20 letters, numbers, dots or underscores.',
                  good: false,
                  bad: false,
                ),
                HandleAvailabilityStatus.invalid => (
                  color: colors.danger,
                  text: describeHandleProblem(state.invalidReason),
                  good: false,
                  bad: true,
                ),
                HandleAvailabilityStatus.reserved => (
                  color: colors.danger,
                  text: "That name can't be used. Try another.",
                  good: false,
                  bad: true,
                ),
                HandleAvailabilityStatus.checking => (
                  color: brand,
                  text: 'Checking…',
                  good: false,
                  bad: false,
                ),
                HandleAvailabilityStatus.available => (
                  color: const Color(0xFF16A34A),
                  text: "It's yours if you want it.",
                  good: true,
                  bad: false,
                ),
                HandleAvailabilityStatus.taken => (
                  color: colors.danger,
                  text: 'Already taken. Try another.',
                  good: false,
                  bad: true,
                ),
                HandleAvailabilityStatus.limited => (
                  color: colors.danger,
                  text: 'Checking too fast. Wait a few seconds and try again.',
                  good: false,
                  bad: true,
                ),
                HandleAvailabilityStatus.error => (
                  color: colors.danger,
                  text: "Couldn't check availability. Try again.",
                  good: false,
                  bad: true,
                ),
              };

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                padding.top + 12,
                20,
                20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Pressable(
                      onTap: widget.onBack,
                      semanticLabel: 'Back to the intro',
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 22,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Who will you',
                    style: MeetifyyFonts.changaOneStyle(
                      size: 36,
                      height: 1.05,
                      color: colors.textMain,
                    ),
                  ),
                  Text(
                    'be here?',
                    style: MeetifyyFonts.changaOneStyle(
                      size: 36,
                      height: 1.05,
                      color: brand,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'The only name your campus sees on your confessions.',
                    style: MeetifyyFonts.interStyle(
                      size: 14.8,
                      height: 1.45,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 22),

                  // @handle pill input.
                  Container(
                    height: 58,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(29),
                      border: Border.all(
                        color: statusInfo.bad
                            ? colors.danger
                            : (statusInfo.good ? const Color(0xFF16A34A) : colors.border),
                        width: 1.4,
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '@',
                          style: MeetifyyFonts.interStyle(
                            size: 18,
                            weight: FontWeight.w700,
                            color: brand,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              if (state.handle.isEmpty)
                                Text(
                                  'your.secret.name',
                                  style: MeetifyyFonts.interStyle(
                                    size: 16.5,
                                    color: colors.textMuted,
                                  ),
                                ),
                              EditableText(
                                controller: _ctrl,
                                focusNode: _focus,
                                maxLines: 1,
                                readOnly: state.submitting,
                                style: MeetifyyFonts.interStyle(
                                  size: 16.5,
                                  weight: FontWeight.w600,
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
                                onChanged: (v) => ref
                                    .read(handleSetupProvider.notifier)
                                    .setHandle(v),
                                onSubmitted: (_) {
                                  if (state.canSubmit) unawaited(_submit());
                                },
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${state.handle.length}/$handleMaxLength',
                          style: MeetifyyFonts.interStyle(
                            size: 12.2,
                            weight: FontWeight.w600,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Status indicator line.
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: statusInfo.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          statusInfo.text,
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            weight: FontWeight.w500,
                            color: statusInfo.color,
                          ),
                        ),
                      ),
                    ],
                  ),

                  if (traceable && !statusInfo.bad) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(245, 158, 11, 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color.fromRGBO(245, 158, 11, 0.32),
                        ),
                      ),
                      child: Text(
                        'This looks like part of your name or email. Something less traceable keeps you anonymous.',
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          height: 1.4,
                          color: const Color(0xFFD97706),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // 3 suggestion pills + shuffle button.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final suggestion in state.suggestions)
                        Pressable(
                          onTap: () => ref
                              .read(handleSetupProvider.notifier)
                              .setHandle(suggestion),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: colors.bgSoft,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: colors.border),
                            ),
                            child: Text(
                              '@$suggestion',
                              style: MeetifyyFonts.interStyle(
                                size: 13,
                                weight: FontWeight.w600,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                        ),
                      Pressable(
                        onTap: () => ref
                            .read(handleSetupProvider.notifier)
                            .shuffleSuggestions(),
                        semanticLabel: 'Suggest other names',
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: colors.bgSoft,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.border),
                          ),
                          alignment: Alignment.center,
                          child: MeetifyyIcon(
                            MeetifyyIcons.refreshCw,
                            size: 15,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 22),

                  // Anonymity note card.
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.borderLight),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: brand.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: const MeetifyyIcon(
                            MeetifyyIcons.eyeOff,
                            size: 18,
                            color: brand,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: MeetifyyFonts.interStyle(
                                size: 13.2,
                                height: 1.45,
                                color: colors.textMuted,
                              ),
                              children: [
                                TextSpan(
                                  text: 'Not linked to your profile. ',
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.2,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                                const TextSpan(
                                  text:
                                      "Your real name and photo stay private here. Choose carefully, as your name can't be changed later.",
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Pinned footer w/ domino mask "Slip in unseen" button.
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              (kbBottom > 0 ? kbBottom : padding.bottom) + 16,
            ),
            child: Pressable(
              onTap: state.canSubmit ? () => unawaited(_submit()) : null,
              enabled: state.canSubmit,
              semanticLabel: 'Slip in unseen',
              child: Container(
                height: 56,
                decoration: BoxDecoration(
                  color: state.canSubmit ? brand : brand.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(28),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CustomPaint(
                      size: Size(28, 18),
                      painter: _DominoMaskPainter(),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      state.submitting
                          ? 'Putting on the mask…'
                          : 'Slip in unseen',
                      style: MeetifyyFonts.interStyle(
                        size: 16,
                        weight: FontWeight.w700,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DominoMaskPainter extends CustomPainter {
  const _DominoMaskPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32.0, size.height / 20.0);
    final mask = Path()
      ..moveTo(2, 6)
      ..cubicTo(6, 3, 11, 2, 16, 2)
      ..cubicTo(21, 2, 26, 3, 30, 6)
      ..cubicTo(30, 12, 26, 17, 21, 17)
      ..cubicTo(18, 17, 17, 14, 16, 14)
      ..cubicTo(15, 14, 14, 17, 11, 17)
      ..cubicTo(6, 17, 2, 12, 2, 6)
      ..close();
    final eyeLeft = Path()
      ..addOval(Rect.fromCenter(center: const Offset(10, 8.5), width: 6, height: 4.4));
    final eyeRight = Path()
      ..addOval(Rect.fromCenter(center: const Offset(22, 8.5), width: 6, height: 4.4));
    final cutout = Path.combine(
      PathOperation.difference,
      mask,
      Path.combine(PathOperation.union, eyeLeft, eyeRight),
    );
    canvas.drawPath(cutout, Paint()..color = const Color(0xFFFFFFFF));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DominoMaskPainter oldDelegate) => false;
}
