import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/media/image_upload.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/platform/url_launcher_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/updates/patch_updater.dart';
import '../../../core/version/version_gate.dart';
import '../../../shared/widgets/app_select.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';

enum SupportRequestKind { problem, idea }

/// Opens the Report a Problem / Share an Idea bottom sheet (`SupportRequestModal.jsx`).
Future<void> showSupportRequestSheet({
  required BuildContext context,
  required SupportRequestKind kind,
  required String pageContext,
  VoidCallback? onViewRequests,
}) {
  final busy = ValueNotifier<bool>(false);
  return showDragSheet<void>(
    context: context,
    semanticLabel: kind == SupportRequestKind.problem ? 'Report a problem' : 'Share an idea',
    scrollable: false,
    canDismiss: () => !busy.value,
    onBack: () => busy.value,
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
      bottomPadding: 16,
    ),
    builder: (_) => _SupportRequestSheetBody(
      kind: kind,
      pageContext: pageContext,
      busyNotifier: busy,
      onViewRequests: onViewRequests,
    ),
  ).whenComplete(busy.dispose);
}

class _AttachmentSlot {
  _AttachmentSlot({
    required this.id,
    required this.bytes,
    required this.filename,
    this.uploading = false,
    this.uploaded,
    this.error,
  });

  final String id;
  final Uint8List bytes;
  final String filename;
  final bool uploading;
  final UploadedSupportAttachment? uploaded;
  final String? error;

  _AttachmentSlot copyWith({
    bool? uploading,
    UploadedSupportAttachment? uploaded,
    String? error,
    bool clearError = false,
  }) =>
      _AttachmentSlot(
        id: id,
        bytes: bytes,
        filename: filename,
        uploading: uploading ?? this.uploading,
        uploaded: uploaded ?? this.uploaded,
        error: clearError ? null : (error ?? this.error),
      );
}

class _SupportRequestSheetBody extends ConsumerStatefulWidget {
  const _SupportRequestSheetBody({
    required this.kind,
    required this.pageContext,
    required this.busyNotifier,
    this.onViewRequests,
  });

  final SupportRequestKind kind;
  final String pageContext;
  final ValueNotifier<bool> busyNotifier;
  final VoidCallback? onViewRequests;

  @override
  ConsumerState<_SupportRequestSheetBody> createState() =>
      _SupportRequestSheetBodyState();
}

class _SupportRequestSheetBodyState
    extends ConsumerState<_SupportRequestSheetBody> {
  static const List<String> _frequencies = ['Every time', 'Sometimes', 'Just once'];
  static const int _maxSubject = 200;
  static const int _maxDescription = 10000;

  final TextEditingController _name = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _subject = TextEditingController();
  final TextEditingController _description = TextEditingController();

  final FocusNode _nameFocus = FocusNode();
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _subjectFocus = FocusNode();
  final FocusNode _descriptionFocus = FocusNode();

  String _category = '';
  String? _frequency;
  bool _diagnosticsExpanded = false;
  bool _submitting = false;
  String? _submitError;
  Map<String, String> _errors = const <String, String>{};
  final List<_AttachmentSlot> _attachments = [];
  SupportSubmitResult? _done;
  /// One key per request, kept across retries while the body is unchanged.
  final SubmissionKey _submissionKey = SubmissionKey();

  bool get _isProblem => widget.kind == SupportRequestKind.problem;
  bool get _uploadingAny => _attachments.any((a) => a.uploading);

  void _syncBusy() {
    widget.busyNotifier.value = _submitting || _uploadingAny;
  }

  @override
  void dispose() {
    widget.busyNotifier.value = false;
    _name.dispose();
    _email.dispose();
    _subject.dispose();
    _description.dispose();
    _nameFocus.dispose();
    _emailFocus.dispose();
    _subjectFocus.dispose();
    _descriptionFocus.dispose();
    super.dispose();
  }

  Future<void> _pickAttachment(SupportAttachmentLimits limits) async {
    if (_submitting || _attachments.length >= limits.maxFiles) return;
    final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
    if (picked == null || !mounted) return;

    final id = 'att_${DateTime.now().microsecondsSinceEpoch}';
    final mime = _inferMime(picked.filename, picked.contentType);
    if (!limits.imageMimeTypes.contains(mime)) {
      setState(() {
        _attachments.add(
          _AttachmentSlot(
            id: id,
            bytes: picked.bytes,
            filename: picked.filename,
            error: 'Only PNG, JPG, WEBP or GIF images',
          ),
        );
      });
      return;
    }

    if (picked.bytes.length > limits.maxBytesPerFile) {
      setState(() {
        _attachments.add(
          _AttachmentSlot(
            id: id,
            bytes: picked.bytes,
            filename: picked.filename,
            error: 'Larger than ${formatSupportBytes(limits.maxBytesPerFile)}',
          ),
        );
      });
      return;
    }

    setState(() {
      _attachments.add(
        _AttachmentSlot(
          id: id,
          bytes: picked.bytes,
          filename: picked.filename,
          uploading: true,
        ),
      );
    });
    _syncBusy();

    try {
      final uploaded = await ref.read(apiProvider).support.uploadAttachment(
            bytes: picked.bytes,
            filename: picked.filename,
            mimeType: mime,
          );
      if (!mounted) return;
      setState(() {
        final idx = _attachments.indexWhere((a) => a.id == id);
        if (idx >= 0) {
          _attachments[idx] = _attachments[idx].copyWith(
            uploading: false,
            uploaded: uploaded,
            clearError: true,
          );
        }
      });
      _syncBusy();
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() {
        final idx = _attachments.indexWhere((a) => a.id == id);
        if (idx >= 0) {
          _attachments[idx] = _attachments[idx].copyWith(
            uploading: false,
            error: err.message.trim().isNotEmpty ? err.message.trim() : 'Upload failed',
          );
        }
      });
      _syncBusy();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        final idx = _attachments.indexWhere((a) => a.id == id);
        if (idx >= 0) {
          _attachments[idx] = _attachments[idx].copyWith(
            uploading: false,
            error: 'Upload failed',
          );
        }
      });
      _syncBusy();
    }
  }

  String _inferMime(String name, String? declared) {
    if (declared != null && declared.startsWith('image/')) return declared.toLowerCase();
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> _submit() async {
    if (_submitting || _uploadingAny) return;
    final user = ref.read(sessionControllerProvider).user;
    final guest = user == null;

    final validation = validateSupportForm(
      guest: guest,
      name: _name.text,
      email: _email.text,
      category: _category,
      subject: _subject.text,
      description: _description.text,
    );
    if (validation.isNotEmpty) {
      setState(() {
        _errors = validation;
        _submitError = null;
      });
      return;
    }

    if (!ref.read(onlineProvider)) {
      setState(() {
        _submitError =
            "You're offline. Your request is kept on this screen; send it when you're back online.";
      });
      return;
    }

    final trimmedDesc = _description.text.trim();
    final fullDesc = (_isProblem && _frequency != null)
        ? '$trimmedDesc\n\nHow often: $_frequency'
        : trimmedDesc;

    final mq = MediaQuery.of(context);
    final screen = '${mq.size.width.round()}x${mq.size.height.round()}';
    final locale = WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();
    final timezone = await ref.read(timezoneProvider)();
    final patch = ref.read(currentPatchProvider);
    final rawVersion = ref.read(appVersionProvider);
    final appVersion = rawVersion != null && rawVersion.isNotEmpty && patch != null ? '$rawVersion · patch $patch' : rawVersion;

    final body = <String, Object?>{
      'type': _isProblem ? 'PROBLEM' : 'IDEA',
      'category': _category,
      'subject': _subject.text.trim(),
      'description': fullDesc,
      if (_attachments.any((a) => a.uploaded != null))
        'attachments': [
          for (final a in _attachments)
            if (a.uploaded != null)
              {'key': a.uploaded!.key, 'filename': a.uploaded!.filename},
        ],
      'browserInfo': <String, Object?>{
        'os': 'Android',
        'deviceType': 'mobile',
        'screen': screen,
        'language': locale,
        if (timezone != null && timezone.isNotEmpty) 'timezone': timezone,
        'platform': 'android',
        if (appVersion != null && appVersion.isNotEmpty) 'appVersion': appVersion,
      },
      'pageContext': widget.pageContext,
      if (guest) ...{
        'name': _name.text.trim(),
        'email': _email.text.trim(),
      },
    };

    // The whole body: a changed attachment or guest address is a different
    // request, and the old key would be refused as a mismatch.
    final idempotencyKey = _submissionKey.keyFor(body);

    setState(() {
      _submitting = true;
      _submitError = null;
      _errors = const <String, String>{};
    });
    _syncBusy();

    try {
      final api = ref.read(apiProvider).support;
      final res = guest
          ? await api.submitGuestRequest(body, idempotencyKey: idempotencyKey)
          : await api.submitMyRequest(body, idempotencyKey: idempotencyKey);
      _submissionKey.done();
      if (!mounted) return;
      ref.invalidate(mySupportRequestsProvider);
      setState(() {
        _done = res;
        _attachments.clear();
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _submitError = describeSupportSubmitError(err));
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
        _syncBusy();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider).user;
    final guest = user == null;

    if (_done != null) {
      final replyEmail = guest ? _email.text.trim() : (user.email ?? '');
      final showReplyTo =
          replyEmail.isNotEmpty && !replyEmail.toLowerCase().endsWith('@meetifyy.user');

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: const Color(0xFF16A34A).withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                MeetifyyIcons.checkCircle2,
                size: 30,
                color: colors.isDark
                    ? const Color(0xFF4ADE80)
                    : const Color(0xFF16A34A),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _isProblem ? 'Report sent' : 'Thanks for the idea',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 18,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${_isProblem ? 'We will look into it and reply by email.' : 'The team reads every one. We will email you if we have questions.'}'
              '${showReplyTo ? ' Replies go to $replyEmail.' : ''}',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14,
                height: 1.5,
                color: colors.textMuted,
              ),
            ),
            if (_done!.ticketNumber.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: colors.borderLight),
                ),
                child: Text.rich(
                  TextSpan(
                    style: MeetifyyFonts.interStyle(size: 13.2, color: colors.textMuted),
                    children: [
                      const TextSpan(text: 'Request ID '),
                      TextSpan(
                        text: _done!.ticketNumber,
                        style: MeetifyyFonts.interStyle(
                          size: 13.2,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_done!.redactedSensitiveContent) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(217, 119, 6, 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color.fromRGBO(217, 119, 6, 0.3),
                  ),
                ),
                child: Text(
                  'Part of your message looked like a password or code, so we removed it before saving. Meetifyy will never ask you for one.',
                  style: MeetifyyFonts.interStyle(
                    size: 12.8,
                    height: 1.45,
                    color: colors.isDark
                        ? const Color(0xFFFCD34D)
                        : const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                if (!guest && widget.onViewRequests != null) ...[
                  Expanded(
                    child: ActionButton(
                      label: 'View your requests',
                      tone: ActionButtonTone.secondary,
                      onPressed: () {
                        DragSheet.of(context).close(null);
                        widget.onViewRequests!();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: ActionButton(
                    label: 'Done',
                    tone: ActionButtonTone.primary,
                    onPressed: () => DragSheet.of(context).close(null),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final metaAsync = ref.watch(supportFormMetaProvider);
    final meta = metaAsync.asData?.value;
    final limits = meta?.attachments ?? const SupportAttachmentLimits();
    final categories = [
      for (final c in meta?.categories ?? const <SupportCategory>[])
        if (_isProblem || c.value != 'SAFETY_REPORTING')
          AppSelectOption(value: c.value, label: c.label),
    ];

    final toneColor = _isProblem
        ? (colors.isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C))
        : (colors.isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706));

    final appVersion = ref.watch(appVersionProvider);
    final patch = ref.watch(currentPatchProvider);
    final mq = MediaQuery.of(context);
    final screenLabel = '${mq.size.width.round()} × ${mq.size.height.round()}';
    final langLabel = WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();
    final maxSheetHeight = (mq.size.height * 0.82).clamp(360.0, 740.0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Clean cross-free header
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: toneColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    _isProblem ? MeetifyyIcons.bug : MeetifyyIcons.lightbulb,
                    size: 21,
                    color: toneColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isProblem ? 'Report a problem' : 'Share an idea',
                        style: MeetifyyFonts.interStyle(
                          size: 18,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _isProblem
                            ? 'Tell us what went wrong and we will look into it.'
                            : 'Something you wish Meetifyy did, or did differently? Every idea is read by the team.',
                        style: MeetifyyFonts.interStyle(
                          size: 13,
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
          Container(height: 1, color: colors.borderLight),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_submitError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: colors.danger.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colors.danger.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: MeetifyyIcon(
                              MeetifyyIcons.alertCircle,
                              size: 16,
                              color: colors.danger,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _submitError!,
                              style: MeetifyyFonts.interStyle(
                                size: 13.2,
                                height: 1.45,
                                color: colors.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (guest) ...[
                    _SheetField(
                      label: 'Your name',
                      controller: _name,
                      focusNode: _nameFocus,
                      placeholder: 'Your name',
                      maxLength: 100,
                      enabled: !_submitting,
                      error: _errors['name'],
                      onChanged: (_) => _clearError('name'),
                    ),
                    const SizedBox(height: 14),
                    _SheetField(
                      label: 'Email for our reply',
                      controller: _email,
                      focusNode: _emailFocus,
                      placeholder: 'you@example.com',
                      keyboardType: TextInputType.emailAddress,
                      enabled: !_submitting,
                      error: _errors['email'],
                      onChanged: (_) => _clearError('email'),
                    ),
                    const SizedBox(height: 14),
                  ],
                  AppSelect(
                    label: _isProblem ? 'What is it about?' : 'Which part of Meetifyy?',
                    value: _category,
                    options: categories,
                    placeholder: meta == null ? 'Loading…' : 'Choose an area',
                    enabled: !_submitting && meta != null,
                    searchable: false,
                    error: _errors['category'],
                    reserveMessage: false,
                    onChanged: (next) {
                      setState(() {
                        _category = next;
                        _errors = Map<String, String>.of(_errors)..remove('category');
                      });
                    },
                  ),
                  if (_category == 'SAFETY_REPORTING') ...[
                    const SizedBox(height: 10),
                    Pressable(
                      onTap: () => unawaited(
                        ref.read(externalUrlLauncherProvider)(
                          Uri(scheme: 'tel', path: '112'),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(220, 38, 38, 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color.fromRGBO(220, 38, 38, 0.28),
                          ),
                        ),
                        child: Text(
                          'If anyone is in immediate danger, call 112 first.',
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            weight: TypeScale.semibold,
                            color: colors.isDark
                                ? const Color(0xFFFECACA)
                                : const Color(0xFF991B1B),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  _SheetField(
                    label: _isProblem ? 'Summary' : 'Your idea in a line',
                    controller: _subject,
                    focusNode: _subjectFocus,
                    placeholder: _isProblem
                        ? 'e.g. Photos will not upload in chat'
                        : 'e.g. Let community admins pin a post',
                    maxLength: _maxSubject,
                    enabled: !_submitting,
                    error: _errors['subject'],
                    onChanged: (_) => _clearError('subject'),
                  ),
                  const SizedBox(height: 14),
                  _SheetField(
                    label: _isProblem ? 'What happened?' : 'Tell us more',
                    hint: _isProblem
                        ? 'What were you doing, what did you expect, and what happened instead?'
                        : 'What should it do, and how would it help you or your campus?',
                    controller: _description,
                    focusNode: _descriptionFocus,
                    maxLength: _maxDescription,
                    minLines: 4,
                    maxLines: 6,
                    showCounter: true,
                    enabled: !_submitting,
                    error: _errors['description'],
                    onChanged: (_) {
                      _clearError('description');
                      setState(() {});
                    },
                  ),
                  if (_isProblem) ...[
                    const SizedBox(height: 16),
                    Text(
                      'How often does it happen? Optional',
                      style: MeetifyyFonts.interStyle(
                        size: 13,
                        weight: TypeScale.semibold,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final freq in _frequencies)
                          Pressable(
                            onTap: _submitting
                                ? null
                                : () => setState(
                                      () => _frequency = _frequency == freq ? null : freq,
                                    ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: _frequency == freq
                                    ? colors.primarySoft
                                    : colors.bgSoft,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: _frequency == freq ? colors.primaryInk : colors.borderLight,
                                ),
                              ),
                              child: Text(
                                freq,
                                style: MeetifyyFonts.interStyle(
                                  size: 13,
                                  weight: TypeScale.medium,
                                  color: _frequency == freq
                                      ? colors.primaryInk
                                      : colors.textMain,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    '${_isProblem ? 'Screenshots' : 'Images or sketches'} Optional, up to ${limits.maxFiles}',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: TypeScale.semibold,
                      color: colors.textMain,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final slot in _attachments)
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Image.memory(
                                    slot.bytes,
                                    width: 76,
                                    height: 76,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                if (slot.uploading)
                                  Container(
                                    width: 76,
                                    height: 76,
                                    decoration: BoxDecoration(
                                      color: const Color.fromRGBO(0, 0, 0, 0.5),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    alignment: Alignment.center,
                                    child: const MeetifyySpinner(
                                      size: 18,
                                      color: Color(0xFFFFFFFF),
                                    ),
                                  ),
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: Pressable(
                                    onTap: _submitting
                                        ? null
                                        : () {
                                            setState(
                                              () => _attachments.removeWhere((a) => a.id == slot.id),
                                            );
                                            _syncBusy();
                                          },
                                    child: Container(
                                      width: 22,
                                      height: 22,
                                      decoration: const BoxDecoration(
                                        color: Color.fromRGBO(0, 0, 0, 0.72),
                                        shape: BoxShape.circle,
                                      ),
                                      alignment: Alignment.center,
                                      child: const MeetifyyIcon(
                                        MeetifyyIcons.x,
                                        size: 12,
                                        color: Color(0xFFFFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (slot.error != null)
                              SizedBox(
                                width: 84,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    slot.error!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeetifyyFonts.interStyle(
                                      size: 11,
                                      color: colors.danger,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      if (_attachments.length < limits.maxFiles)
                        Pressable(
                          onTap: _submitting ? null : () => unawaited(_pickAttachment(limits)),
                          child: Container(
                            width: 76,
                            height: 76,
                            decoration: BoxDecoration(
                              color: colors.bgSoft,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.border),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                MeetifyyIcon(
                                  MeetifyyIcons.imagePlus,
                                  size: 20,
                                  color: colors.textMuted,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Add',
                                  style: MeetifyyFonts.interStyle(
                                    size: 11.5,
                                    weight: TypeScale.medium,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_isProblem) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Pressable(
                            onTap: () => setState(
                              () => _diagnosticsExpanded = !_diagnosticsExpanded,
                            ),
                            child: Row(
                              children: [
                                MeetifyyIcon(
                                  MeetifyyIcons.info,
                                  size: 15,
                                  color: colors.textMuted,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Your app version and device details are included to help us fix this.',
                                    style: MeetifyyFonts.interStyle(
                                      size: 12.4,
                                      height: 1.4,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                                if (!_diagnosticsExpanded) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    'What’s included',
                                    style: MeetifyyFonts.interStyle(
                                      size: 12.2,
                                      weight: TypeScale.semibold,
                                      color: colors.primaryInk,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_diagnosticsExpanded) ...[
                            const SizedBox(height: 10),
                            _DiagRow(label: 'App', value: formatAppVersionLabel(appVersion, patch: patch)),
                            const _DiagRow(label: 'Device', value: 'Android phone'),
                            _DiagRow(label: 'Screen', value: screenLabel),
                            _DiagRow(label: 'Language', value: langLabel),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Container(height: 1, color: colors.borderLight),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(
                  child: ActionButton(
                    label: 'Cancel',
                    tone: ActionButtonTone.secondary,
                    onPressed: (_submitting || _uploadingAny)
                        ? null
                        : () => DragSheet.of(context).close(null),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ActionButton(
                    label: _uploadingAny
                        ? 'Uploading…'
                        : (_submitting
                            ? 'Sending…'
                            : (_isProblem ? 'Send report' : 'Send idea')),
                    tone: ActionButtonTone.primary,
                    onPressed: (_submitting || _uploadingAny)
                        ? null
                        : () => unawaited(_submit()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _clearError(String key) {
    if (_errors.containsKey(key)) {
      setState(() {
        _errors = Map<String, String>.of(_errors)..remove(key);
      });
    }
  }
}

class _SheetField extends StatelessWidget {
  const _SheetField({
    required this.label,
    required this.controller,
    required this.focusNode,
    this.hint,
    this.placeholder,
    this.maxLength,
    this.minLines = 1,
    this.maxLines = 1,
    this.showCounter = false,
    this.keyboardType = TextInputType.text,
    this.enabled = true,
    this.error,
    this.onChanged,
  });

  final String label;
  final String? hint;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String? placeholder;
  final int? maxLength;
  final int minLines;
  final int maxLines;
  final bool showCounter;
  final TextInputType keyboardType;
  final bool enabled;
  final String? error;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: MeetifyyFonts.interStyle(
                  size: 13,
                  weight: TypeScale.semibold,
                  color: colors.textMain,
                ),
              ),
            ),
            if (showCounter && maxLength != null)
              Text(
                '${_formatCount(controller.text.length)} / ${_formatCount(maxLength!)}',
                style: MeetifyyFonts.interStyle(
                  size: 11.8,
                  color: colors.textMuted,
                ),
              ),
          ],
        ),
        if (hint != null) ...[
          const SizedBox(height: 2),
          Text(
            hint!,
            style: MeetifyyFonts.interStyle(
              size: 12.2,
              height: 1.4,
              color: colors.textMuted,
            ),
          ),
        ],
        const SizedBox(height: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => openKeyboard(focusNode) : null,
          child: ListenableBuilder(
            listenable: Listenable.merge([controller, focusNode]),
            builder: (context, _) {
              final focused = focusNode.hasFocus;
              return Container(
                constraints: BoxConstraints(minHeight: minLines > 1 ? 110 : 46),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(
                    color: error != null
                        ? colors.danger
                        : (focused ? colors.primaryInk : colors.border),
                  ),
                ),
                alignment: minLines > 1 ? Alignment.topLeft : Alignment.centerLeft,
                child: Stack(
                  alignment: minLines > 1 ? Alignment.topLeft : Alignment.centerLeft,
                  children: [
                    if (controller.text.isEmpty && placeholder != null)
                      IgnorePointer(
                        child: Text(
                          placeholder!,
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            color: colors.textLight,
                          ),
                        ),
                      ),
                    EditableText(
                      controller: controller,
                      focusNode: focusNode,
                      readOnly: !enabled,
                      minLines: minLines,
                      maxLines: maxLines,
                      keyboardType:
                          minLines > 1 ? TextInputType.multiline : keyboardType,
                      style: MeetifyyFonts.interStyle(
                        size: 14.5,
                        height: 1.45,
                        color: colors.textMain,
                      ),
                      cursorColor: colors.primaryInk,
                      backgroundCursorColor: colors.textLight,
                      selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                      selectionControls: materialTextSelectionHandleControls,
                      contextMenuBuilder: (ctx, state) =>
                          AdaptiveTextSelectionToolbar.editableText(
                        editableTextState: state,
                      ),
                      onChanged: (value) {
                        var next = value;
                        if (maxLength != null && next.length > maxLength!) {
                          next = next.substring(0, maxLength!);
                          controller.value = TextEditingValue(
                            text: next,
                            selection: TextSelection.collapsed(offset: next.length),
                          );
                        }
                        onChanged?.call(next);
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 5),
          Text(
            error!,
            style: MeetifyyFonts.interStyle(size: 12.4, color: colors.danger),
          ),
        ],
      ],
    );
  }
}

String _formatCount(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 12.2,
                weight: TypeScale.semibold,
                color: colors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: MeetifyyFonts.interStyle(
                size: 12.2,
                color: colors.textMain,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
