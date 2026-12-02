import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/platform/verification_camera.dart';
import '../../../core/session/session_controller.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

/// Account Verification panel (`SettingsVerificationPanel.jsx` +
/// `VerificationCameraCapture.jsx`) backed by our native Android Camera2
/// live viewfinder (`VerificationCameraService`).
class VerificationPanel extends ConsumerStatefulWidget {
  const VerificationPanel({super.key});

  @override
  ConsumerState<VerificationPanel> createState() => _VerificationPanelState();
}

class _VerificationPanelState extends ConsumerState<VerificationPanel> {
  String? _selectedMethod; // 'LIVE_SELFIE' | 'LIVE_GOVERNMENT_ID'
  Uint8List? _capturedBytes;
  String? _captureError;
  bool _permissionBlocked = false;
  bool _openingCamera = false;
  bool _submitting = false;
  String _stage = '';

  bool get _isSelfie => _selectedMethod == 'LIVE_SELFIE';
  String get _kind => _isSelfie ? 'selfie' : 'id';

  void _selectMethod(String method) {
    if (_submitting) return;
    setState(() {
      _selectedMethod = method;
      _capturedBytes = null;
      _captureError = null;
      _permissionBlocked = false;
    });
  }

  Future<void> _openNativeCamera() async {
    if (_openingCamera || _submitting || _selectedMethod == null) return;
    setState(() {
      _openingCamera = true;
      _captureError = null;
      _permissionBlocked = false;
    });

    try {
      final mode = _isSelfie
          ? VerificationCaptureMode.selfie
          : VerificationCaptureMode.id;
      final bytes = await ref.read(verificationCameraProvider).capture(mode);
      if (!mounted) return;
      if (bytes != null && bytes.isNotEmpty) {
        setState(() {
          _capturedBytes = bytes;
          _captureError = null;
          _permissionBlocked = false;
        });
      }
    } on VerificationCameraException catch (err) {
      if (!mounted) return;
      setState(() {
        _captureError = err.message;
        _permissionBlocked = err.isPermissionDenied;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _captureError =
            'Unable to access the camera. Check that a camera is connected and try again.';
        _permissionBlocked = false;
      });
    } finally {
      if (mounted) setState(() => _openingCamera = false);
    }
  }

  Future<void> _submit() async {
    if (_submitting || _selectedMethod == null) return;
    final bytes = _capturedBytes;
    if (bytes == null) {
      setState(() {
        _captureError = 'Take your ${_isSelfie ? 'selfie' : 'ID photo'} first.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _stage = 'Uploading…';
      _captureError = null;
    });

    final toasts = ref.read(toastsProvider);
    try {
      await submitVerificationCapture(
        ref: ref,
        method: _selectedMethod!,
        kind: _kind,
        bytes: bytes,
        onStage: (next) {
          if (mounted) setState(() => _stage = next);
        },
      );
      if (!mounted) return;
      setState(() {
        _capturedBytes = null;
        _selectedMethod = null;
        _stage = '';
      });
      toasts.success('Verification request submitted');
    } on ApiFailure catch (err) {
      if (!mounted) return;
      final msg = err.message.trim().isNotEmpty
          ? err.message.trim()
          : 'Failed to submit verification request';
      setState(() => _captureError = msg);
      toasts.error(msg);
    } catch (_) {
      if (!mounted) return;
      const msg = 'Failed to submit verification request';
      setState(() => _captureError = msg);
      toasts.error(msg);
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _stage = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider).user;
    final statusAsync = ref.watch(verificationStatusProvider);
    final verification = statusAsync.asData?.value;
    final loading = statusAsync.isLoading && !statusAsync.hasValue;

    final status =
        verification?.status ?? user?.verificationStatus ?? 'UNVERIFIED';
    final latestAttempt = verification?.request;
    final history = verification?.history ?? const <VerificationAttempt>[];
    final isUnderReview =
        verification?.hasPendingRequest ?? (status == 'PENDING');
    final rejectionReason =
        (latestAttempt?.status == 'REJECTED' ||
                latestAttempt?.status == 'RESUBMISSION_REQUIRED')
            ? latestAttempt?.rejectionReason
            : null;

    final canSubmit = !loading &&
        !isUnderReview &&
        (status == 'UNVERIFIED' ||
            status == 'REJECTED' ||
            status == 'RESUBMISSION_REQUIRED');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCardGroup(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Current Status',
                  style: MeetifyyFonts.interStyle(
                    size: 16,
                    weight: TypeScale.semibold,
                    color: colors.textMain,
                  ),
                ),
                _StatusBadge(status: status),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Verifying with a live selfie or a live photo of your government ID unlocks messaging, posting, creating communities and activities, and Instant Match. Campus opens with your college email.',
              style: MeetifyyFonts.interStyle(
                size: 13.5,
                height: 1.5,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 16),
            if (loading)
              const SettingsSkeletonBox(height: 88, radius: 12)
            else if (status == 'VERIFIED')
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(34, 197, 94, 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color.fromRGBO(34, 197, 94, 0.22),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: MeetifyyIcon(
                        MeetifyyIcons.checkCircle2,
                        size: 20,
                        color: Color(0xFF22C55E),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'You are fully verified.',
                            style: MeetifyyFonts.interStyle(
                              size: 14.5,
                              weight: TypeScale.semibold,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Thank you for helping keep the Meetifyy community safe and authentic.',
                            style: MeetifyyFonts.interStyle(
                              size: 13.2,
                              height: 1.45,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else if (isUnderReview)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors.isDark
                        ? const [
                            Color.fromRGBO(234, 179, 8, 0.16),
                            Color.fromRGBO(234, 179, 8, 0.05),
                          ]
                        : const [
                            Color.fromRGBO(234, 179, 8, 0.14),
                            Color.fromRGBO(234, 179, 8, 0.05),
                          ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: Color.fromRGBO(234, 179, 8, 0.18),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: MeetifyyIcon(
                        MeetifyyIcons.clock,
                        size: 18,
                        color: colors.isDark
                            ? const Color(0xFFFACC15)
                            : const Color(0xFFB45309),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Verification in review',
                            style: MeetifyyFonts.interStyle(
                              size: 15,
                              weight: TypeScale.semibold,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Your verification request was submitted successfully'
                            '${latestAttempt?.createdAt != null ? ' on ${formatMediumStamp(latestAttempt!.createdAt)}' : ''}'
                            ' and your documents are being reviewed. You do not need to submit anything again. We will notify you as soon as the review is complete, which usually takes less than 24 hours.',
                            style: MeetifyyFonts.interStyle(
                              size: 13.2,
                              height: 1.5,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else if (canSubmit) ...[
              if (status == 'REJECTED' || status == 'RESUBMISSION_REQUIRED') ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(239, 68, 68, 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color.fromRGBO(239, 68, 68, 0.22),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: MeetifyyIcon(
                          MeetifyyIcons.alertCircle,
                          size: 20,
                          color: Color(0xFFEF4444),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Verification rejected',
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                weight: TypeScale.semibold,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (rejectionReason != null && rejectionReason.trim().isNotEmpty) ...[
                              Text(
                                'Reason:',
                                style: MeetifyyFonts.interStyle(
                                  size: 13,
                                  weight: TypeScale.semibold,
                                  color: colors.textMain,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                rejectionReason.trim(),
                                style: MeetifyyFonts.interStyle(
                                  size: 13.2,
                                  height: 1.45,
                                  color: colors.textMain,
                                ),
                              ),
                            ] else
                              Text(
                                'No reason was recorded for this decision.',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.2,
                                  height: 1.45,
                                  color: colors.textMuted,
                                ),
                              ),
                            const SizedBox(height: 6),
                            Text(
                              'Correct the issue above and submit a new request below.',
                              style: MeetifyyFonts.interStyle(
                                size: 12.8,
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Text(
                'Choose how to verify',
                style: MeetifyyFonts.interStyle(
                  size: 14,
                  weight: TypeScale.semibold,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 10),
              _MethodCard(
                icon: MeetifyyIcons.user,
                title: 'Live selfie',
                subtitle: 'Take a photo of your face with the front camera.',
                selected: _selectedMethod == 'LIVE_SELFIE',
                enabled: !_submitting,
                onTap: () => _selectMethod('LIVE_SELFIE'),
              ),
              const SizedBox(height: 10),
              _MethodCard(
                icon: MeetifyyIcons.camera,
                title: 'Live photo of a government ID',
                subtitle:
                    'Photograph your Aadhaar, PAN, passport or driving licence with the camera.',
                selected: _selectedMethod == 'LIVE_GOVERNMENT_ID',
                enabled: !_submitting,
                onTap: () => _selectMethod('LIVE_GOVERNMENT_ID'),
              ),
              if (_selectedMethod != null) ...[
                const SizedBox(height: 16),
                Text(
                  _isSelfie
                      ? 'Face the camera in good light, without sunglasses or a mask.'
                      : 'Fit the whole ID inside the frame, flat and in good light, with the text readable. Only our review team can see it.',
                  style: MeetifyyFonts.interStyle(
                    size: 13.2,
                    height: 1.45,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                if (_capturedBytes != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.borderLight),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            _capturedBytes!,
                            width: 52,
                            height: 52,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const MeetifyyIcon(
                                    MeetifyyIcons.checkCircle2,
                                    size: 16,
                                    color: Color(0xFF22C55E),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _isSelfie ? 'Selfie taken' : 'ID photo taken',
                                    style: MeetifyyFonts.interStyle(
                                      size: 14,
                                      weight: TypeScale.semibold,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Ready to submit',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.5,
                                  color: colors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'Retake photo',
                          child: Pressable(
                            onTap: _submitting ? null : () => unawaited(_openNativeCamera()),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: colors.isDark ? colors.bgAlt : colors.bgWhite,
                                shape: BoxShape.circle,
                                border: Border.all(color: colors.borderLight),
                              ),
                              alignment: Alignment.center,
                              child: MeetifyyIcon(
                                MeetifyyIcons.refreshCw,
                                size: 17,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Pressable(
                    onTap: (_openingCamera || _submitting)
                        ? null
                        : () => unawaited(_openNativeCamera()),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_openingCamera) ...[
                            MeetifyySpinner(size: 18, color: colors.primaryInk),
                            const SizedBox(width: 8),
                            Text(
                              'Starting camera...',
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                weight: TypeScale.semibold,
                                color: colors.textMain,
                              ),
                            ),
                          ] else ...[
                            MeetifyyIcon(
                              MeetifyyIcons.camera,
                              size: 18,
                              color: colors.textMain,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _isSelfie ? 'Take a live selfie' : 'Take a photo of your ID',
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                weight: TypeScale.semibold,
                                color: colors.textMain,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_captureError != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(239, 68, 68, 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color.fromRGBO(239, 68, 68, 0.25),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: MeetifyyIcon(
                            MeetifyyIcons.alertCircle,
                            size: 18,
                            color: Color(0xFFEF4444),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _captureError!,
                                style: MeetifyyFonts.interStyle(
                                  size: 13.2,
                                  height: 1.45,
                                  color: const Color(0xFFEF4444),
                                ),
                              ),
                              if (_permissionBlocked) ...[
                                const SizedBox(height: 8),
                                Pressable(
                                  onTap: () => unawaited(
                                    ref.read(verificationCameraProvider).openAppSettings(),
                                  ),
                                  child: Text(
                                    'Open settings',
                                    style: MeetifyyFonts.interStyle(
                                      size: 13.5,
                                      weight: TypeScale.semibold,
                                      color: colors.primaryInk,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Semantics(
                          button: true,
                          label: 'Retry Camera',
                          child: Pressable(
                            onTap: () => unawaited(_openNativeCamera()),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: colors.isDark ? colors.bgAlt : colors.bgWhite,
                                shape: BoxShape.circle,
                                border: Border.all(color: colors.borderLight),
                              ),
                              alignment: Alignment.center,
                              child: MeetifyyIcon(
                                MeetifyyIcons.refreshCw,
                                size: 16,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              SettingsPrimaryButton(
                label: _submitting
                    ? (_stage.isNotEmpty ? _stage : 'Submitting…')
                    : 'Submit for Verification',
                loading: _submitting,
                margin: EdgeInsets.zero,
                onPressed: (_submitting || _selectedMethod == null || _capturedBytes == null)
                    ? null
                    : () => unawaited(_submit()),
              ),
            ],
          ],
        ),
        if (history.isNotEmpty)
          SettingsCardGroup(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Verification history',
                style: MeetifyyFonts.interStyle(
                  size: 15.5,
                  weight: TypeScale.semibold,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Every request you have submitted. Newest first.',
                style: MeetifyyFonts.interStyle(
                  size: 12.8,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < history.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _HistoryAttemptCard(attempt: history[i]),
              ],
            ],
          ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      'VERIFIED' => (const Color.fromRGBO(34, 197, 94, 0.12), const Color(0xFF22C55E)),
      'PENDING' => (const Color.fromRGBO(234, 179, 8, 0.12), const Color(0xFFEAB308)),
      'REJECTED' => (const Color.fromRGBO(239, 68, 68, 0.12), const Color(0xFFEF4444)),
      _ => (const Color.fromRGBO(148, 163, 184, 0.14), context.colors.textMuted),
    };
    final pretty = status.isEmpty
        ? 'Unverified'
        : '${status[0].toUpperCase()}${status.substring(1).toLowerCase().replaceAll('_', ' ')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        pretty,
        style: MeetifyyFonts.interStyle(
          size: 12,
          weight: TypeScale.medium,
          color: fg,
        ),
      ),
    );
  }
}

class _MethodCard extends StatelessWidget {
  const _MethodCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final IconPathData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: selected
              ? (colors.isDark
                  ? colors.primarySoft
                  : colors.primary.withValues(alpha: 0.08))
              : colors.bgSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? colors.primaryInk : colors.borderLight,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: selected
                    ? colors.primary
                    : (colors.isDark ? colors.bgAlt : colors.bgWhite),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                icon,
                size: 20,
                color: selected ? const Color(0xFFFFFFFF) : colors.textMain,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: MeetifyyFonts.interStyle(
                      size: 14.5,
                      weight: TypeScale.semibold,
                      color: colors.textMain,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: MeetifyyFonts.interStyle(
                      size: 12.6,
                      height: 1.4,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryAttemptCard extends StatelessWidget {
  const _HistoryAttemptCard({required this.attempt});

  final VerificationAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (label, bg, fg) = switch (attempt.status) {
      'VERIFIED' => (
          'Approved',
          const Color.fromRGBO(34, 197, 94, 0.12),
          const Color(0xFF22C55E),
        ),
      'PENDING' => (
          'Under review',
          const Color.fromRGBO(234, 179, 8, 0.12),
          const Color(0xFFEAB308),
        ),
      _ => (
          'Rejected',
          const Color.fromRGBO(239, 68, 68, 0.12),
          const Color(0xFFEF4444),
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Attempt ${attempt.attemptNumber}',
                  style: MeetifyyFonts.interStyle(
                    size: 14,
                    weight: TypeScale.semibold,
                    color: colors.textMain,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  label,
                  style: MeetifyyFonts.interStyle(
                    size: 11.8,
                    weight: TypeScale.medium,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
          if (attempt.createdAt != null) ...[
            const SizedBox(height: 6),
            Text(
              'Submitted: ${formatMediumStamp(attempt.createdAt)}',
              style: MeetifyyFonts.interStyle(size: 12.5, color: colors.textMuted),
            ),
          ],
          if (attempt.reviewedAt != null) ...[
            const SizedBox(height: 2),
            Text(
              'Reviewed: ${formatMediumStamp(attempt.reviewedAt)}',
              style: MeetifyyFonts.interStyle(size: 12.5, color: colors.textMuted),
            ),
          ],
          if (attempt.rejectionReason != null &&
              attempt.rejectionReason!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Reason:',
              style: MeetifyyFonts.interStyle(
                size: 12.6,
                weight: TypeScale.semibold,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              attempt.rejectionReason!.trim(),
              style: MeetifyyFonts.interStyle(
                size: 12.8,
                height: 1.45,
                color: colors.textMain,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
