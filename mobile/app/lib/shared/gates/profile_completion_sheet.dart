import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/feedback/toasts.dart';
import '../../core/network/api_provider.dart';
import '../../core/network/connectivity.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';
import '../../core/session/signup_in_progress.dart';
import '../../core/storage/local_flags.dart';
import '../account/personal_email_form.dart';
import '../validation/gender.dart';

const Duration profileCompletionSnoozeDuration = Duration(days: 10);

String profileCompletionDismissedFlagKey(String userId) => 'profile_completion_later:$userId';

Future<bool> isProfileCompletionDismissedLocally(
  LocalFlagsStore store,
  String userId, {
  DateTime? now,
}) async {
  final raw = await store.readString(profileCompletionDismissedFlagKey(userId));
  if (raw == null) return false;
  final at = int.tryParse(raw);
  if (at == null || at <= 0) return false;
  final age = (now ?? DateTime.now()).millisecondsSinceEpoch - at;
  return age >= 0 && age < profileCompletionSnoozeDuration.inMilliseconds;
}

Future<void> markProfileCompletionDismissedLocally(
  LocalFlagsStore store,
  String userId, {
  DateTime? now,
}) =>
    store.writeString(
      profileCompletionDismissedFlagKey(userId),
      (now ?? DateTime.now()).millisecondsSinceEpoch.toString(),
    );

/// Opens an interactive preview of the Profile Completion dialog for Component Lab.
Future<void> showProfileCompletionPreview(
  BuildContext context, {
  bool needsGender = true,
  bool needsPersonalEmail = true,
}) {
  return showDragSheet<void>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    dismissible: true,
    semanticLabel: 'Profile completion preview',
    style: const DragSheetStyle(
      dialogWidth: 440,
      dialogPadding: EdgeInsets.all(24),
    ),
    builder: (sheetContext) => _ProfileCompletionBody.preview(
      needsGender: needsGender,
      needsPersonalEmail: needsPersonalEmail,
    ),
  );
}

/// Watches confirmed session completion flags and opens the non-blocking prompt
/// when online, fresh from the server, and outside `/signup`
/// (`ProfileCompletionModal.jsx`).
class ProfileCompletionHost extends ConsumerStatefulWidget {
  const ProfileCompletionHost({
    super.key,
    required this.navigatorKey,
    required this.currentPath,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final String currentPath;

  @override
  ConsumerState<ProfileCompletionHost> createState() => _ProfileCompletionHostState();
}

class _ProfileCompletionHostState extends ConsumerState<ProfileCompletionHost> {
  String _checkedUserKey = '';
  bool _locallyDismissed = false;
  bool _sheetOpen = false;
  bool _checkInFlight = false;

  void _evaluate() {
    final session = ref.read(sessionControllerProvider);
    final user = session.user;
    if (session.status != SessionStatus.signedIn || user == null) {
      _checkedUserKey = '';
      _locallyDismissed = false;
      return;
    }

    final flags = user.profileCompletion;
    final needsAny = flags != null && flags.anyNeeded;
    final snoozed = flags?.promptSnoozed ?? false;
    final online = ref.read(onlineProvider);
    final inSignup =
        widget.currentPath.startsWith('/signup') || ref.read(signupInProgressProvider);

    if (session.fromCache || !online || inSignup || snoozed || !needsAny) return;

    final userKey = user.id;
    if (_checkedUserKey != userKey && !_checkInFlight) {
      _checkInFlight = true;
      unawaited(_checkLocalDismissed(userKey));
      return;
    }

    if (_locallyDismissed || _sheetOpen) return;
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null) return;

    _sheetOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_openLivePrompt());
    });
  }

  Future<void> _checkLocalDismissed(String userId) async {
    try {
      final dismissed = await isProfileCompletionDismissedLocally(
        ref.read(localFlagsProvider),
        userId,
      );
      if (!mounted) return;
      _checkedUserKey = userId;
      _locallyDismissed = dismissed;
    } finally {
      _checkInFlight = false;
    }
    if (mounted) _evaluate();
  }

  Future<void> _openLivePrompt() async {
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null) {
      _sheetOpen = false;
      return;
    }
    try {
      await showDragSheet<void>(
        context: navContext,
        centered: true,
        handle: false,
        drag: false,
        dismissible: false,
        semanticLabel: 'Complete your profile',
        style: const DragSheetStyle(
          dialogWidth: 440,
          dialogPadding: EdgeInsets.all(24),
        ),
        builder: (sheetContext) => _ProfileCompletionBody.live(
          onDismissedLocally: () => _locallyDismissed = true,
        ),
      );
    } finally {
      _sheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(
      sessionControllerProvider.select(
        (s) => (s.status, s.fromCache, s.user?.id, s.user?.profileCompletion),
      ),
    );
    ref.watch(onlineProvider);
    ref.watch(signupInProgressProvider);
    _evaluate();
    return const SizedBox.shrink();
  }
}

class _ProfileCompletionBody extends ConsumerStatefulWidget {
  const _ProfileCompletionBody.live({required this.onDismissedLocally})
      : previewMode = false,
        previewNeedsGender = false,
        previewNeedsPersonalEmail = false;

  const _ProfileCompletionBody.preview({
    required bool needsGender,
    required bool needsPersonalEmail,
  })  : previewMode = true,
        previewNeedsGender = needsGender,
        previewNeedsPersonalEmail = needsPersonalEmail,
        onDismissedLocally = null;

  final bool previewMode;
  final bool previewNeedsGender;
  final bool previewNeedsPersonalEmail;
  final VoidCallback? onDismissedLocally;

  @override
  ConsumerState<_ProfileCompletionBody> createState() => _ProfileCompletionBodyState();
}

class _ProfileCompletionBodyState extends ConsumerState<_ProfileCompletionBody> {
  String _selectedGender = '';
  bool _savingGender = false;
  int _maxSteps = 0;

  late bool _previewGender = widget.previewNeedsGender;
  late bool _previewEmail = widget.previewNeedsPersonalEmail;
  bool _closing = false;

  Future<void> _later() async {
    if (_closing) return;
    _closing = true;
    if (!widget.previewMode) {
      widget.onDismissedLocally?.call();
      final user = ref.read(sessionControllerProvider).user;
      if (user != null) {
        await markProfileCompletionDismissedLocally(ref.read(localFlagsProvider), user.id);
        final flags = user.profileCompletion;
        if (flags != null) {
          await ref.read(sessionControllerProvider.notifier).patchProfile({
            'profileCompletion': flags.copyWith(promptSnoozed: true).toJson(),
          });
        }
        unawaited(ref.read(apiProvider).users.snoozeProfilePrompt().catchError((Object _) {}));
      }
    }
    if (mounted) DragSheet.of(context).close();
  }

  Future<void> _saveGender() async {
    if (_selectedGender.isEmpty || _savingGender) return;
    if (widget.previewMode) {
      setState(() => _previewGender = false);
      if (!_previewEmail && mounted) DragSheet.of(context).close();
      return;
    }

    setState(() => _savingGender = true);
    try {
      await ref.read(apiProvider).users.updateMe({'gender': _selectedGender});
      if (!mounted) return;
      final current = ref.read(sessionControllerProvider).user;
      final flags = current?.profileCompletion;
      await ref.read(sessionControllerProvider.notifier).patchProfile({
        'gender': _selectedGender,
        if (flags != null) 'profileCompletion': flags.copyWith(needsGender: false).toJson(),
      });
    } on ApiFailure catch (error) {
      ref.read(toastsProvider).error(
            error.message.isNotEmpty ? error.message : "Couldn't save that. Try again.",
          );
    } catch (_) {
      ref.read(toastsProvider).error("Couldn't save that. Try again.");
    } finally {
      if (mounted) setState(() => _savingGender = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool needsGender;
    final bool needsEmail;
    final bool snoozed;

    if (widget.previewMode) {
      needsGender = _previewGender;
      needsEmail = _previewEmail;
      snoozed = false;
    } else {
      final flags = ref.watch(sessionControllerProvider.select((s) => s.user?.profileCompletion));
      needsGender = flags?.needsGender ?? false;
      needsEmail = flags?.needsPersonalEmail ?? false;
      snoozed = flags?.promptSnoozed ?? false;
    }

    final steps = <String>[
      if (needsGender) 'gender',
      if (needsEmail) 'email',
    ];
    _maxSteps = math.max(_maxSteps, steps.length);

    if (!widget.previewMode && (snoozed || steps.isEmpty)) {
      if (!_closing) {
        _closing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) DragSheet.maybeOf(context)?.close();
        });
      }
      return const SizedBox.shrink();
    }

    final currentStep = steps.isEmpty ? 'gender' : steps.first;
    final stepIndex = math.max(0, _maxSteps - steps.length);

    return PopScope(
      canPop: widget.previewMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_maxSteps > 1) ...[
            Semantics(
              label: 'Step ${stepIndex + 1} of $_maxSteps',
              child: Row(
                children: [
                  for (var i = 0; i < _maxSteps; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: i == stepIndex ? 20 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: i == stepIndex
                            ? colors.primary
                            : colors.primary.withValues(alpha: colors.isDark ? 0.55 : 0.3),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 13.6),
          ],
          if (currentStep == 'gender') ...[
            Text(
              'How do you identify?',
              style: MeetifyyFonts.interStyle(
                size: 18.4,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6.4),
            Text(
              'Add your gender to finish your profile.',
              style: MeetifyyFonts.interStyle(
                size: 14.4,
                height: 1.55,
                color: colors.textLight,
              ),
            ),
            const SizedBox(height: 16),
            _GenderGrid(
              selected: _selectedGender,
              colors: colors,
              onSelect: (value) => setState(() => _selectedGender = value),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ActionButton(
                  label: 'Later',
                  tone: ActionButtonTone.secondary,
                  onPressed: _savingGender ? null : _later,
                ),
                const SizedBox(width: 9.6),
                ActionButton(
                  label: _savingGender ? 'Saving…' : 'Save',
                  tone: ActionButtonTone.primary,
                  onPressed: (_selectedGender.isEmpty || _savingGender) ? null : _saveGender,
                ),
              ],
            ),
          ] else ...[
            Text(
              'Add a personal email',
              style: MeetifyyFonts.interStyle(
                size: 18.4,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6.4),
            Text(
              'You sign in with your college email. Add a personal one so you keep your account after you graduate.',
              style: MeetifyyFonts.interStyle(
                size: 14.4,
                height: 1.55,
                color: colors.textLight,
              ),
            ),
            const SizedBox(height: 16),
            PersonalEmailForm(
              submitLabel: 'Add personal email',
              cancelLabel: 'Later',
              alignActionsEnd: true,
              onCancel: _later,
              onDone: (email) {
                if (widget.previewMode) {
                  setState(() => _previewEmail = false);
                  DragSheet.of(context).close();
                  return;
                }
                ref.read(toastsProvider).success(
                      email != null && email.isNotEmpty
                          ? 'You now sign in with $email'
                          : 'Email updated',
                    );
                if (mounted) DragSheet.maybeOf(context)?.close();
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _GenderGrid extends StatelessWidget {
  const _GenderGrid({
    required this.selected,
    required this.colors,
    required this.onSelect,
  });

  final String selected;
  final MeetifyyColors colors;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width <= 380;
    if (compact) {
      return Column(
        children: [
          for (var i = 0; i < genderOptions.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _GenderOptionCard(
              label: genderOptions[i].label,
              active: selected == genderOptions[i].value,
              colors: colors,
              onTap: () => onSelect(genderOptions[i].value),
            ),
          ],
        ],
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _GenderOptionCard(
                label: genderOptions[0].label,
                active: selected == genderOptions[0].value,
                colors: colors,
                onTap: () => onSelect(genderOptions[0].value),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _GenderOptionCard(
                label: genderOptions[1].label,
                active: selected == genderOptions[1].value,
                colors: colors,
                onTap: () => onSelect(genderOptions[1].value),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _GenderOptionCard(
                label: genderOptions[2].label,
                active: selected == genderOptions[2].value,
                colors: colors,
                onTap: () => onSelect(genderOptions[2].value),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _GenderOptionCard(
                label: genderOptions[3].label,
                active: selected == genderOptions[3].value,
                colors: colors,
                onTap: () => onSelect(genderOptions[3].value),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GenderOptionCard extends StatelessWidget {
  const _GenderOptionCard({
    required this.label,
    required this.active,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final bool active;
  final MeetifyyColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = active
        ? colors.primary.withValues(alpha: colors.isDark ? 0.22 : 0.12)
        : colors.bgSoft;
    final border = active
        ? colors.primary
        : (colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : colors.border);
    final textColor = active ? (colors.isDark ? const Color(0xFFFFFFFF) : colors.primary) : colors.textMain;

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: active,
      button: true,
      label: label,
      child: Pressable(
        onTap: onTap,
        pressedScale: 1,
        pressedOpacity: 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(color: border, width: 1.5),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 14.4,
              weight: TypeScale.semibold,
              color: textColor,
            ),
          ),
        ),
      ),
    );
  }
}
