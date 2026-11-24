import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/system_ui/system_bars.dart';
import '../application/events_controller.dart';
import '../domain/event_date_time.dart';
import '../widgets/event_date_time_fields.dart';

/// Opens the full-screen Create / Edit Campus Event form sheet (`CampusEventForm.jsx`).
Future<CampusEvent?> showCampusEventFormSheet(
  BuildContext context, {
  CampusEvent? event,
}) {
  return Navigator.of(context, rootNavigator: true).push<CampusEvent?>(
    _EventFormRoute(event: event),
  );
}

class _EventFormRoute extends PageRoute<CampusEvent?> {
  _EventFormRoute({this.event});

  final CampusEvent? event;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get opaque => true;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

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
      child: _CampusEventFormPage(event: event),
    );
  }
}

class _CampusEventFormPage extends ConsumerStatefulWidget {
  const _CampusEventFormPage({this.event});

  final CampusEvent? event;

  @override
  ConsumerState<_CampusEventFormPage> createState() =>
      _CampusEventFormPageState();
}

class _CampusEventFormPageState extends ConsumerState<_CampusEventFormPage> {
  late final bool _isEdit = widget.event != null;
  late final MediaApi _mediaApi;

  @override
  void initState() {
    super.initState();
    _mediaApi = ref.read(apiProvider).media;
  }

  late final TextEditingController _titleCtrl =
      TextEditingController(text: widget.event?.title ?? '');
  late final TextEditingController _hostedByCtrl =
      TextEditingController(text: widget.event?.hostedBy ?? '');
  late final TextEditingController _descCtrl =
      TextEditingController(text: widget.event?.description ?? '');
  late final TextEditingController _venueCtrl =
      TextEditingController(text: widget.event?.venue ?? '');
  late final TextEditingController _regUrlCtrl =
      TextEditingController(text: widget.event?.registrationUrl ?? '');

  final FocusNode _titleFocus = FocusNode();
  final FocusNode _hostedFocus = FocusNode();
  final FocusNode _descFocus = FocusNode();
  final FocusNode _venueFocus = FocusNode();
  final FocusNode _regFocus = FocusNode();

  late bool _multiDay = widget.event?.endTime != null &&
      toIsoDateString(widget.event!.startTime) !=
          toIsoDateString(widget.event!.endTime!);
  late String _startDate = widget.event != null
      ? toIsoDateString(widget.event!.startTime)
      : '';
  late String _startTime = widget.event != null
      ? toLocalTimeString(widget.event!.startTime)
      : '';
  late String _endDate = widget.event?.endTime != null
      ? toIsoDateString(widget.event!.endTime!)
      : _startDate;
  late String _endTime = widget.event?.endTime != null
      ? toLocalTimeString(widget.event!.endTime!)
      : '';

  PickedImage? _pickedImage;
  String? _uploadedPosterKey;
  late final String? _initialPosterRef = widget.event?.posterUrl;
  bool _uploading = false;
  int _uploadProgress = 0;
  String _uploadPhase = 'Preparing';
  bool _uploadFailed = false;
  CancelToken? _uploadCancel;
  Future<void>? _activeUploadFuture;

  bool _submitting = false;
  String? _error;
  String? _submissionSignature;
  String? _idempotencyKey;

  @override
  void dispose() {
    _uploadCancel?.cancel();
    _discardUncommittedPoster();
    _titleCtrl.dispose();
    _hostedByCtrl.dispose();
    _descCtrl.dispose();
    _venueCtrl.dispose();
    _regUrlCtrl.dispose();
    _titleFocus.dispose();
    _hostedFocus.dispose();
    _descFocus.dispose();
    _venueFocus.dispose();
    _regFocus.dispose();
    super.dispose();
  }

  void _discardUncommittedPoster() {
    final key = _uploadedPosterKey;
    if (key == null || key.isEmpty) return;
    _uploadedPosterKey = null;
    unawaited(
      _mediaApi.discard(key).catchError((Object _) {}),
    );
  }

  Future<void> _pickPoster() async {
    if (_submitting) return;
    try {
      final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
      if (picked == null || !mounted) return;
      if (picked.bytes.lengthInBytes > maxCoveredImageBytes) {
        setState(() => _error = fileTooLargeMessage);
        ref.read(toastsProvider).error(fileTooLargeMessage);
        return;
      }
      _startUpload(picked);
    } on ImageUploadException catch (err) {
      if (!mounted) return;
      setState(() => _error = err.message);
      ref.read(toastsProvider).error(err.message);
    } on Object {
      if (!mounted) return;
      ref.read(toastsProvider).error('Could not pick poster image');
    }
  }

  void _startUpload(PickedImage picked) {
    _uploadCancel?.cancel();
    _discardUncommittedPoster();
    final cancel = CancelToken();
    _uploadCancel = cancel;

    setState(() {
      _pickedImage = picked;
      _uploadedPosterKey = null;
      _uploading = true;
      _uploadFailed = false;
      _uploadProgress = 0;
      _uploadPhase = 'Preparing';
      _error = null;
    });

    final future = () async {
      try {
        final result = await uploadProcessedImage(
          mediaApi: ref.read(apiProvider).media,
          bytes: picked.bytes,
          filename: picked.filename,
          contentType: picked.contentType,
          folder: 'events',
          maxEdge: 1920,
          thumbEdge: 640,
          maxBytes: maxCoveredImageBytes,
          cancel: cancel,
          onSendProgress: (sent, total) {
            if (!mounted || total <= 0) return;
            final pct = ((sent / total) * 100).round().clamp(0, 100);
            setState(() {
              _uploadProgress = pct;
              _uploadPhase = pct >= 100 ? 'Finishing' : 'Uploading';
            });
          },
        );
        if (!mounted || cancel.isCancelled) return;
        setState(() {
          _uploadedPosterKey = result.media.key;
          _uploadPhase = 'Done';
          _uploadProgress = 100;
          _uploadFailed = false;
        });
      } on CancelledFailure {
        // Ignored cleanly.
      } on Object catch (err) {
        if (!mounted || cancel.isCancelled) return;
        final msg = err is ApiFailure && err.message.isNotEmpty
            ? err.message
            : 'Poster upload failed';
        setState(() {
          _uploadFailed = true;
          _error = msg;
        });
        ref.read(toastsProvider).error(msg);
      } finally {
        if (mounted) {
          setState(() => _uploading = false);
        }
      }
    }();

    _activeUploadFuture = future;
  }

  String _validate() {
    if (_titleCtrl.text.trim().isEmpty) return 'Event title is required.';
    if (_hostedByCtrl.text.trim().isEmpty) return 'Organizer name is required.';
    if (_venueCtrl.text.trim().isEmpty) return 'Venue is required.';
    if (_startDate.isEmpty) return 'Start date is required.';
    if (_startTime.isEmpty) return 'Start time is required.';
    if (_multiDay && _endDate.isEmpty) return 'End date is required.';
    if (_endTime.isEmpty) return 'End time is required.';

    final start = combineDateAndTime(_startDate, _startTime);
    final end = combineDateAndTime(
      _multiDay ? _endDate : _startDate,
      _endTime,
    );
    if (start == null) return 'Start date or time is invalid.';
    if (end == null) return 'End date or time is invalid.';

    final fiveMinutesAgo = DateTime.now().subtract(const Duration(minutes: 5));
    if (start.isBefore(fiveMinutesAgo)) {
      return 'Event start date and time cannot be in the past.';
    }
    if (!end.isAfter(start)) return 'End time must be after start time.';

    final reg = _regUrlCtrl.text.trim();
    if (reg.isNotEmpty && !isSafeRegistrationUrl(reg)) {
      return 'Registration link must be a valid http or https URL.';
    }
    return '';
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final validationError = _validate();
    if (validationError.isNotEmpty) {
      setState(() => _error = validationError);
      ref.read(toastsProvider).error(validationError);
      return;
    }

    if (!ref.read(onlineProvider)) {
      const msg = "You're offline. Connect to save your event.";
      setState(() => _error = msg);
      ref.read(toastsProvider).notice(msg);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    if (_activeUploadFuture != null) {
      await _activeUploadFuture;
    }
    if (!mounted) return;

    if (_pickedImage != null &&
        (_uploadedPosterKey == null || _uploadedPosterKey!.isEmpty)) {
      setState(() {
        _submitting = false;
        _error = 'Poster upload failed';
      });
      ref.read(toastsProvider).error('Poster upload failed');
      return;
    }

    final start = combineDateAndTime(_startDate, _startTime)!;
    final end = combineDateAndTime(_multiDay ? _endDate : _startDate, _endTime)!;
    final title = _titleCtrl.text.trim();
    final hostedBy = _hostedByCtrl.text.trim();
    final venue = _venueCtrl.text.trim();
    final desc = _descCtrl.text.trim();
    final regUrl = _regUrlCtrl.text.trim();
    final posterKey = _uploadedPosterKey ?? _initialPosterRef;

    try {
      final api = ref.read(apiProvider).campusEvents;
      final CampusEvent saved;
      if (_isEdit) {
        var updated = await api.update(
          widget.event!.id,
          title: title,
          startTime: start,
          endTime: end,
          hostedBy: hostedBy,
          venue: venue,
          description: desc,
          posterKey: _uploadedPosterKey,
          registrationUrl: regUrl,
          clearRegistrationUrl: regUrl.isEmpty,
        );
        if (updated.status == CampusEventStatus.draft) {
          updated = await api.publish(updated.id);
        }
        saved = updated;
      } else {
        final sig =
            '$title|$hostedBy|$venue|${start.toIso8601String()}|${end.toIso8601String()}|${posterKey ?? ''}|$desc|$regUrl';
        if (_idempotencyKey == null || _submissionSignature != sig) {
          _submissionSignature = sig;
          _idempotencyKey = newIdempotencyKey();
        }
        saved = await api.create(
          title: title,
          startTime: start,
          endTime: end,
          hostedBy: hostedBy,
          venue: venue,
          description: desc.isEmpty ? null : desc,
          posterKey: posterKey,
          registrationUrl: regUrl.isEmpty ? null : regUrl,
          publish: true,
          idempotencyKey: _idempotencyKey!,
        );
      }

      // Saved successfully: keep the uploaded media key instead of discarding it.
      _uploadedPosterKey = null;
      syncEventAcrossScopes(ref, saved);
      ref.read(toastsProvider).success(
            _isEdit ? 'Event updated' : 'Event published',
          );
      if (mounted) Navigator.of(context, rootNavigator: true).pop(saved);
    } on ApiFailure catch (err) {
      if (!mounted) return;
      final msg = err.message.isNotEmpty
          ? err.message
          : "Couldn't save event. Please try again.";
      setState(() => _error = msg);
    } on Object {
      if (!mounted) return;
      setState(() => _error = "Couldn't save event. Please try again.");
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final todayIso = toIsoDateString(DateTime.now());
    final surface =
        colors.isDark ? const Color(0xFF000000) : colors.bgWhite;

    return SystemBarsRegion(
      dark: colors.isDark,
      child: ColoredBox(
        color: surface,
        child: Column(
          children: [
            // Header.
            Container(
              padding: EdgeInsets.fromLTRB(16, padding.top + 10, 16, 10),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.borderLight)),
              ),
              child: Row(
                children: [
                  Pressable(
                    onTap: _submitting
                        ? null
                        : () => Navigator.of(context, rootNavigator: true).pop(),
                    enabled: !_submitting,
                    semanticLabel: 'Close',
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: MeetifyyIcon(
                        MeetifyyIcons.x,
                        size: 18,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _isEdit ? 'Edit event' : 'Create event',
                      style: MeetifyyFonts.interStyle(
                        size: 18,
                        weight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Scrollable form body.
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  Center(
                    child: _PosterPickerBox(
                      pickedBytes: _pickedImage?.bytes,
                      existingPosterRef: _initialPosterRef,
                      uploading: _uploading,
                      uploadFailed: _uploadFailed,
                      uploadPhase: _uploadPhase,
                      uploadProgress: _uploadProgress,
                      onPick: () => unawaited(_pickPoster()),
                      onRetry: _pickedImage == null
                          ? null
                          : () => _startUpload(_pickedImage!),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _FormTextField(
                    label: 'Event title *',
                    placeholder: 'TechFest Hackathon 2026',
                    controller: _titleCtrl,
                    focusNode: _titleFocus,
                    maxLength: 50,
                    enabled: !_submitting,
                    onChanged: _clearError,
                  ),
                  const SizedBox(height: 14),
                  _FormTextField(
                    label: 'Hosted by *',
                    placeholder: 'ACM Student Chapter',
                    controller: _hostedByCtrl,
                    focusNode: _hostedFocus,
                    maxLength: 50,
                    enabled: !_submitting,
                    onChanged: _clearError,
                  ),
                  const SizedBox(height: 14),
                  _FormTextField(
                    label: 'Description',
                    placeholder: 'Tell students what to expect…',
                    controller: _descCtrl,
                    focusNode: _descFocus,
                    maxLength: 500,
                    maxLines: 4,
                    enabled: !_submitting,
                    onChanged: _clearError,
                  ),
                  const SizedBox(height: 16),
                  EventDateTimeFields(
                    multiDay: _multiDay,
                    startDate: _startDate,
                    startTime: _startTime,
                    endDate: _endDate,
                    endTime: _endTime,
                    minDateIso: todayIso,
                    onMultiDayChanged: (val) => setState(() {
                      _multiDay = val;
                      if (!val) _endDate = _startDate;
                      _error = null;
                    }),
                    onStartDateChanged: (val) => setState(() {
                      _startDate = val;
                      if (!_multiDay ||
                          _endDate.isEmpty ||
                          _endDate.compareTo(val) < 0) {
                        _endDate = val;
                      }
                      _error = null;
                    }),
                    onStartTimeChanged: (val) => setState(() {
                      final prevStart = _startTime;
                      _startTime = val;
                      final sameDay = !_multiDay || _endDate == _startDate;
                      final shifted = shiftEndKeepingDuration(
                        prevStartTime: prevStart,
                        nextStartTime: val,
                        currentEndTime: _endTime,
                        sameDay: sameDay,
                      );
                      if (shifted != null) _endTime = shifted;
                      _error = null;
                    }),
                    onEndDateChanged: (val) => setState(() {
                      _endDate = val;
                      _error = null;
                    }),
                    onEndTimeChanged: (val) => setState(() {
                      _endTime = val;
                      _error = null;
                    }),
                  ),
                  const SizedBox(height: 16),
                  _FormTextField(
                    label: 'Venue *',
                    placeholder: 'Main Auditorium',
                    controller: _venueCtrl,
                    focusNode: _venueFocus,
                    maxLength: 100,
                    enabled: !_submitting,
                    onChanged: _clearError,
                  ),
                  const SizedBox(height: 14),
                  _FormTextField(
                    label: 'Registration link',
                    placeholder: 'https://…',
                    controller: _regUrlCtrl,
                    focusNode: _regFocus,
                    maxLength: 2048,
                    keyboardType: TextInputType.url,
                    enabled: !_submitting,
                    onChanged: _clearError,
                  ),
                ],
              ),
            ),

            // Pinned footer with inline error + submit button.
            Container(
              padding: EdgeInsets.fromLTRB(
                16,
                10,
                16,
                math.max(padding.bottom, kbBottom) + 12,
              ),
              decoration: BoxDecoration(
                color: surface,
                border: Border(top: BorderSide(color: colors.borderLight)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null) ...[
                    Text(
                      _error!,
                      style: MeetifyyFonts.interStyle(
                        size: 13.2,
                        color: colors.danger,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  ActionButton(
                    label: _submitting
                        ? (_isEdit ? 'Saving…' : 'Publishing…')
                        : (_isEdit ? 'Save changes' : 'Publish event'),
                    tone: ActionButtonTone.primary,
                    onPressed: _submitting ? null : () => unawaited(_submit()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }
}

class _PosterPickerBox extends ConsumerWidget {
  const _PosterPickerBox({
    required this.pickedBytes,
    required this.existingPosterRef,
    required this.uploading,
    required this.uploadFailed,
    required this.uploadPhase,
    required this.uploadProgress,
    required this.onPick,
    this.onRetry,
  });

  final Uint8List? pickedBytes;
  final String? existingPosterRef;
  final bool uploading;
  final bool uploadFailed;
  final String uploadPhase;
  final int uploadProgress;
  final VoidCallback onPick;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final existingSources = loader.signedSources(existingPosterRef);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Pressable(
          onTap: onPick,
          semanticLabel: 'Choose event poster',
          child: SizedBox(
            width: 170,
            child: AspectRatio(
              aspectRatio: 4 / 5,
              child: Container(
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: uploadFailed ? colors.danger : colors.border,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (pickedBytes != null)
                      Image.memory(
                        pickedBytes!,
                        fit: BoxFit.cover,
                      )
                    else if (existingSources.isNotEmpty)
                      Image(
                        image: MediaImage(
                          ref: existingPosterRef!,
                          variant: 'event-form',
                          sources: existingSources,
                          loader: loader,
                        ),
                        fit: BoxFit.cover,
                      )
                    else
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          MeetifyyIcon(
                            MeetifyyIcons.imagePlus,
                            size: 28,
                            color: colors.textMuted,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Add 4:5 poster',
                            style: MeetifyyFonts.interStyle(
                              size: 13,
                              weight: FontWeight.w600,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    if (uploading)
                      ColoredBox(
                        color: const Color.fromRGBO(0, 0, 0, 0.56),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const MeetifyySpinner(
                                size: 22,
                                color: Color(0xFFFFFFFF),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '$uploadPhase${uploadProgress > 0 ? ' $uploadProgress%' : ''}',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.5,
                                  weight: FontWeight.w600,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (uploadFailed && onRetry != null) ...[
          const SizedBox(height: 8),
          ActionButton(
            label: 'Retry upload',
            tone: ActionButtonTone.secondary,
            onPressed: onRetry,
          ),
        ],
      ],
    );
  }
}

class _FormTextField extends StatelessWidget {
  const _FormTextField({
    required this.label,
    required this.placeholder,
    required this.controller,
    required this.focusNode,
    required this.maxLength,
    required this.enabled,
    required this.onChanged,
    this.maxLines = 1,
    this.keyboardType = TextInputType.text,
  });

  final String label;
  final String placeholder;
  final TextEditingController controller;
  final FocusNode focusNode;
  final int maxLength;
  final bool enabled;
  final VoidCallback onChanged;
  final int maxLines;
  final TextInputType keyboardType;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: 13,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        ListenableBuilder(
          listenable: focusNode,
          builder: (context, child) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: focusNode.hasFocus
                    ? colors.primary
                    : (colors.isDark
                        ? const Color.fromRGBO(255, 255, 255, 0.12)
                        : colors.border),
              ),
            ),
            child: child,
          ),
          child: Stack(
            alignment: maxLines > 1 ? Alignment.topLeft : Alignment.centerLeft,
            children: [
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) => controller.text.isEmpty
                    ? Text(
                        placeholder,
                        style: MeetifyyFonts.interStyle(
                          size: 15.2,
                          color: colors.textMuted,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              EditableText(
                controller: controller,
                focusNode: focusNode,
                maxLines: maxLines,
                keyboardType: keyboardType,
                readOnly: !enabled,
                style: MeetifyyFonts.interStyle(
                  size: 15.2,
                  height: 1.4,
                  color: colors.textMain,
                ),
                cursorColor: colors.primary,
                backgroundCursorColor: colors.textLight,
                selectionColor: colors.primary.withValues(alpha: 0.25),
                selectionControls: materialTextSelectionHandleControls,
                contextMenuBuilder: (ctx, state) =>
                    AdaptiveTextSelectionToolbar.editableText(
                  editableTextState: state,
                ),
                onChanged: (v) {
                  if (v.length > maxLength) {
                    controller.text = v.substring(0, maxLength);
                    controller.selection = TextSelection.collapsed(
                      offset: controller.text.length,
                    );
                  }
                  onChanged();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
