import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/api_error_hooks.dart';
import '../../core/network/api_provider.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';

const int minSuspensionAppealLength = 20;
const int maxSuspensionAppealLength = 4000;

/// Full-screen notice shown to a suspended account
/// (`shared/components/SuspensionGate/SuspensionGate.jsx`).
class SuspensionGate extends ConsumerStatefulWidget {
  const SuspensionGate({super.key});

  @override
  ConsumerState<SuspensionGate> createState() => _SuspensionGateState();
}

class _SuspensionGateState extends ConsumerState<SuspensionGate> {
  SuspensionStatus? _status;
  bool _checked = false;
  bool _showAppeal = false;
  bool _submittingAppeal = false;
  String? _appealError;
  final TextEditingController _appealController = TextEditingController();
  final FocusNode _appealFocus = FocusNode();
  int _lastTriggerEpoch = 0;
  String? _lastFetchedKey;

  @override
  void initState() {
    super.initState();
    _appealController.addListener(_onAppealChanged);
  }

  @override
  void dispose() {
    _appealController
      ..removeListener(_onAppealChanged)
      ..dispose();
    _appealFocus.dispose();
    super.dispose();
  }

  void _onAppealChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshStatus() async {
    try {
      final res = await ref.read(apiProvider).suspension.getStatus();
      if (!mounted) return;
      setState(() {
        _status = res;
        _checked = true;
      });
      if (!res.suspended) {
        ref.read(suspensionGateTriggerProvider.notifier).clear();
        if (ref.read(sessionControllerProvider).user?.accountStatus == 'SUSPENDED') {
          unawaited(
            ref.read(sessionControllerProvider.notifier).patchProfile({
              'accountStatus': res.accountStatus ?? 'ACTIVE',
            }),
          );
        }
      }
    } on Object {
      if (!mounted) return;
      setState(() {
        _status = null;
        _checked = true;
      });
    }
  }

  Future<void> _submitAppeal() async {
    final trimmed = _appealController.text.trim();
    if (trimmed.length < minSuspensionAppealLength || _submittingAppeal) return;
    setState(() {
      _submittingAppeal = true;
      _appealError = null;
    });
    try {
      await ref.read(apiProvider).suspension.submitAppeal(trimmed);
      if (!mounted) return;
      _appealController.clear();
      setState(() {
        _showAppeal = false;
        _submittingAppeal = false;
        _appealError = null;
      });
      await _refreshStatus();
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _submittingAppeal = false;
        _appealError = err.message.isNotEmpty
            ? err.message
            : 'We could not submit your appeal. Please try again in a moment.';
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _submittingAppeal = false;
        _appealError =
            'We could not submit your appeal. Please try again in a moment.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    final trigger = ref.watch(suspensionGateTriggerProvider);
    final user = session.user;
    final looksSuspended = session.status == SessionStatus.signedIn &&
        user != null &&
        (user.accountStatus == 'SUSPENDED' || trigger.triggered);

    if (!looksSuspended) {
      _lastFetchedKey = null;
      _lastTriggerEpoch = trigger.epoch;
      if (_status != null || _showAppeal) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _status = null;
              _checked = false;
              _showAppeal = false;
              _appealError = null;
            });
          }
        });
      }
      return const SizedBox.shrink();
    }

    final fetchKey = '${user.id}:${trigger.epoch}';
    if (_lastFetchedKey != fetchKey || trigger.epoch != _lastTriggerEpoch) {
      _lastFetchedKey = fetchKey;
      _lastTriggerEpoch = trigger.epoch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refreshStatus());
      });
    }

    final status = _status;
    if (!_checked || status == null || !status.suspended) {
      return const SizedBox.shrink();
    }

    final colors = context.colors;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final appeal = status.latestAppeal;
    final trimmed = _appealController.text.trim();
    final tooShort = trimmed.length < minSuspensionAppealLength;

    return PopScope(
      canPop: false,
      child: ColoredBox(
        color: colors.bgWhite,
        child: KeyboardPadding(
          base: viewPadding.bottom,
          padding: EdgeInsets.fromLTRB(24, viewPadding.top + 24, 24, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: _showAppeal
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Request a review',
                                  style: MeetifyyFonts.interStyle(
                                    size: 20,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                              ),
                              Pressable(
                                enabled: !_submittingAppeal,
                                onTap: () => setState(() {
                                  _showAppeal = false;
                                  _appealError = null;
                                }),
                                semanticLabel: 'Close',
                                child: SizedBox(
                                  width: 34,
                                  height: 34,
                                  child: Center(
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.x,
                                      size: 18,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            "Tell us what happened and why you think the suspension should be lifted. This opens a support ticket and we'll email you the outcome.",
                            style: MeetifyyFonts.interStyle(
                              size: 14,
                              height: 1.5,
                              color: colors.textMuted,
                            ),
                          ),
                          if (_appealError != null) ...[
                            const SizedBox(height: 12),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.danger.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  _appealError!,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13,
                                    color: colors.danger,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          FieldTapArea(focusNode: _appealFocus, child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.bgSoft,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.border),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Stack(
                                children: [
                                  if (_appealController.text.isEmpty)
                                    IgnorePointer(
                                      child: Text(
                                        'Explain your side of it…',
                                        style: MeetifyyFonts.interStyle(
                                          size: 14.5,
                                          color: colors.textLight,
                                        ),
                                      ),
                                    ),
                                  EditableText(
                                    controller: _appealController,
                                    focusNode: _appealFocus,
                                    readOnly: _submittingAppeal,
                                    minLines: 4,
                                    maxLines: 8,
                                    style: MeetifyyFonts.interStyle(
                                      size: 14.5,
                                      height: 1.45,
                                      color: colors.textMain,
                                    ),
                                    cursorColor: colors.primaryInk,
                                    backgroundCursorColor: colors.border,
                                    inputFormatters: [
                                      LengthLimitingTextInputFormatter(
                                        maxSuspensionAppealLength,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          )),
                          const SizedBox(height: 6),
                          Text(
                            tooShort
                                ? '${minSuspensionAppealLength - trimmed.length} more characters needed'
                                : '${trimmed.length} / $maxSuspensionAppealLength',
                            textAlign: TextAlign.right,
                            style: MeetifyyFonts.interStyle(
                              size: 12.2,
                              color: tooShort ? colors.textMuted : colors.textLight,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: ActionButton(
                                  label: 'Cancel',
                                  tone: ActionButtonTone.secondary,
                                  onPressed: _submittingAppeal
                                      ? null
                                      : () => setState(() {
                                            _showAppeal = false;
                                            _appealError = null;
                                          }),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ActionButton(
                                  label: _submittingAppeal
                                      ? 'Sending…'
                                      : 'Submit appeal',
                                  tone: ActionButtonTone.primary,
                                  onPressed: (tooShort || _submittingAppeal)
                                      ? null
                                      : () => unawaited(_submitAppeal()),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                color: colors.danger.withValues(alpha: 0.12),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: MeetifyyIcon(
                                MeetifyyIcons.shieldOff,
                                size: 26,
                                color: colors.danger,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Your account is suspended',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 21,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            status.email != null && status.email!.isNotEmpty
                                ? "You can't use Meetifyy while this is in place. If you think this was a mistake, ask our team to review it — we'll reply to ${status.email}."
                                : "You can't use Meetifyy while this is in place. If you think this was a mistake, ask our team to review it.",
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 14.2,
                              height: 1.5,
                              color: colors.textMuted,
                            ),
                          ),
                          if (appeal != null) ...[
                            const SizedBox(height: 16),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.bgSoft,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: colors.borderLight),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                // A Wrap, not a Row: with large text the
                                // status moves under the ticket instead of
                                // running off the card (D-099).
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      'Appeal ${appeal.ticketNumber}',
                                      style: MeetifyyFonts.interStyle(
                                        size: 13.4,
                                        weight: FontWeight.w600,
                                        color: colors.textMain,
                                      ),
                                    ),
                                    Text(
                                      appeal.isReviewed
                                          ? 'Reviewed'
                                          : 'With the review team',
                                      style: MeetifyyFonts.interStyle(
                                        size: 13,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 22),
                          ActionButton(
                            label: 'Request support',
                            icon: MeetifyyIcons.messageSquare,
                            tone: ActionButtonTone.primary,
                            onPressed: status.canAppealAt != null
                                ? null
                                : () => setState(() {
                                      _showAppeal = true;
                                      _appealError = null;
                                    }),
                          ),
                          const SizedBox(height: 10),
                          ActionButton(
                            label: 'Sign out',
                            icon: MeetifyyIcons.logOut,
                            tone: ActionButtonTone.secondary,
                            onPressed: () => unawaited(
                              ref.read(sessionControllerProvider.notifier).logout(),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
