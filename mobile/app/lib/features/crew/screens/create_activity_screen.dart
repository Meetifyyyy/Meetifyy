import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../../../core/system_ui/system_bars.dart';
import '../../../shared/covers/activity_covers.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/widgets/activity_cover.dart';
import '../../campus/campus.dart';
import '../application/crew_controller.dart';
import '../domain/activity_date_options.dart';
import '../sheets/activity_date_time_sheet.dart';
import '../sheets/capacity_sheet.dart';
import '../sheets/image_search_sheet.dart';
import '../sheets/invite_friends_sheet.dart';

const String _lastCoverPickKey = 'meetifyy_last_cover_pick';

/// `/crew/create` — always-dark liquid-glass Create Activity screen
/// (`CreateActivityPage.jsx`).
class CreateActivityScreen extends ConsumerStatefulWidget {
  const CreateActivityScreen({super.key, this.defaultCollegeOnly = false});

  final bool defaultCollegeOnly;

  @override
  ConsumerState<CreateActivityScreen> createState() =>
      _CreateActivityScreenState();
}

class _CreateActivityScreenState extends ConsumerState<CreateActivityScreen> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _locCtrl = TextEditingController();
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _descFocus = FocusNode();
  final FocusNode _locFocus = FocusNode();
  final GlobalKey _visibilityKey = GlobalKey();

  String? _coverImageUrl;
  Uint8List? _coverUploadBytes;
  String? _coverUploadFilename;
  String? _coverUploadContentType;
  String? _coverColor;

  ActivityDateRangeDraft _dateRange = const ActivityDateRangeDraft();
  ActivityVisibility _visibility = ActivityVisibility.public;
  int? _maxMembers;

  String? _publishHint;
  Timer? _hintTimer;
  Timer? _clockTimer;
  bool _publishing = false;

  // One key per activity, kept across "Publish" retries while the body is
  // unchanged (CreateActivityPage.jsx `createKey.keyFor(body)`): an edited
  // retry is a new submission, and reusing the old key would be refused.
  final SubmissionKey _submissionKey = SubmissionKey();
  // Preserved across retry if cover upload succeeded before API failure.
  ({String url, String? mediaId})? _committedUpload;

  @override
  void initState() {
    super.initState();
    unawaited(_pickInitialCover());
    _clockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = ref.read(sessionControllerProvider).user;
      if (user == null || !user.isVerified) {
        unawaited(
          showVerificationSheet(
            context,
            message: 'Verify with a live selfie to create activities.',
          ),
        );
        _goBack();
        return;
      }
      if (widget.defaultCollegeOnly) {
        final aff = ref.read(campusAffiliationProvider);
        if (aff.isActiveFor(user)) {
          setState(() => _visibility = ActivityVisibility.collegeOnly);
        }
      }
    });
  }

  Future<void> _pickInitialCover() async {
    final rng = math.Random();
    String? last;
    try {
      last = await ref.read(localFlagsProvider).readString(_lastCoverPickKey);
    } on Object {
      last = null;
    }
    final candidates = [
      for (final u in defaultActivityCoverPool)
        if (u != last) u,
    ];
    final pool = candidates.isNotEmpty ? candidates : defaultActivityCoverPool;
    final picked = pool[rng.nextInt(pool.length)];
    if (mounted) {
      setState(() => _coverImageUrl = picked);
    }
    unawaited(
      ref.read(localFlagsProvider).writeString(_lastCoverPickKey, picked),
    );
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _clockTimer?.cancel();
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _locCtrl.dispose();
    _titleFocus.dispose();
    _descFocus.dispose();
    _locFocus.dispose();
    super.dispose();
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.crew);
    }
  }

  void _showHint(String msg) {
    _hintTimer?.cancel();
    setState(() => _publishHint = msg);
    _hintTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _publishHint = null);
    });
  }

  Future<void> _pickCover() async {
    final res = await showActivityCoverPickerSheet(context: context);
    if (res == null || !mounted) return;
    _committedUpload = null;
    switch (res) {
      case PresetCoverSelection(:final url):
        setState(() {
          _coverImageUrl = url;
          _coverUploadBytes = null;
          _coverUploadFilename = null;
          _coverUploadContentType = null;
          _coverColor = null;
        });
      case UploadedCoverSelection(:final bytes, :final filename, :final contentType):
        setState(() {
          _coverUploadBytes = bytes;
          _coverUploadFilename = filename;
          _coverUploadContentType = contentType;
          _coverImageUrl = null;
          _coverColor = null;
        });
    }
  }

  void _removeCoverToColor() {
    final rng = math.Random();
    final nextColor =
        activityCoverColors[rng.nextInt(activityCoverColors.length)];
    _committedUpload = null;
    setState(() {
      _coverImageUrl = null;
      _coverUploadBytes = null;
      _coverUploadFilename = null;
      _coverUploadContentType = null;
      _coverColor = nextColor;
    });
  }

  Future<void> _openDateTime() async {
    final next = await showActivityDateTimeSheet(
      context: context,
      initial: _dateRange,
    );
    if (next == null || !mounted) return;
    setState(() => _dateRange = next);
  }

  Future<void> _openCapacity() async {
    final res = await showActivityCapacitySheet(
      context: context,
      initialMaxMembers: _maxMembers,
    );
    if (res == null || !mounted) return;
    setState(() => _maxMembers = res.maxMembers);
  }

  void _openVisibilityMenu({required bool hasCampus, String? collegeName}) {
    final box = _visibilityKey.currentContext?.findRenderObject();
    Rect? anchor;
    if (box is RenderBox && box.hasSize) {
      final offset = box.localToGlobal(Offset.zero);
      anchor = offset & box.size;
    }
    unawaited(
      showPopoverMenu(
        context: context,
        anchor: anchor,
        point: anchor == null ? const Offset(200, 420) : null,
        semanticLabel: 'Who can see this activity',
        children: [
          PopoverMenuItem(
            label: 'Anyone',
            icon: MeetifyyIcons.eye,
            onSelected: () =>
                setState(() => _visibility = ActivityVisibility.public),
          ),
          if (hasCampus)
            PopoverMenuItem(
              label: collegeName ?? 'College',
              icon: MeetifyyIcons.users,
              onSelected: () =>
                  setState(() => _visibility = ActivityVisibility.collegeOnly),
            ),
          PopoverMenuItem(
            label: 'Private',
            icon: MeetifyyIcons.lock,
            onSelected: () =>
                setState(() => _visibility = ActivityVisibility.private),
          ),
        ],
      ),
    );
  }

  String _visibilityLabel({required bool hasCampus, String? collegeName}) =>
      switch (_visibility) {
        ActivityVisibility.public => 'Anyone',
        ActivityVisibility.collegeOnly =>
          hasCampus ? (collegeName ?? 'College') : 'Anyone',
        ActivityVisibility.private => 'Private',
      };

  String _capacityLabel() {
    if (_maxMembers == null || _maxMembers == 999) return 'Unlimited';
    if (_maxMembers == 2) return 'One-on-one';
    return 'Total $_maxMembers people';
  }

  Future<void> _publish() async {
    if (_publishing) return;
    final reason = activityPublishBlockReason(
      title: _titleCtrl.text,
      location: _locCtrl.text,
      description: _descCtrl.text,
      dateRange: _dateRange,
    );
    if (reason != null) {
      _showHint(reason);
      return;
    }
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }

    final me = ref.read(sessionControllerProvider).user;
    if (me == null) return;
    final aff = ref.read(campusAffiliationProvider);
    final effectiveVisibility =
        (_visibility == ActivityVisibility.collegeOnly && !aff.isActiveFor(me))
            ? ActivityVisibility.public
            : _visibility;

    final title = _titleCtrl.text.trim();
    final description = _descCtrl.text.trim();
    final location = _locCtrl.text.trim();
    final start = _dateRange.startDateTime!;
    final end = _dateRange.endDateTime!;
    final maxMembers = (_maxMembers == null || _maxMembers == 999)
        ? null
        : _maxMembers;

    final tempId = 'optimistic_${DateTime.now().millisecondsSinceEpoch}';
    final optimistic = CrewActivity(
      id: tempId,
      creatorId: me.id,
      title: title,
      description: description.isEmpty ? null : description,
      location: location,
      maxMembers: maxMembers,
      coverImage: _coverImageUrl,
      coverColor: _coverColor,
      startDate: start.toUtc(),
      endDate: end.toUtc(),
      visibility: effectiveVisibility,
      shareToCampus: effectiveVisibility == ActivityVisibility.collegeOnly,
      creator: ActivityUserSummary(
        id: me.id,
        username: me.username,
        displayName: me.shownName,
        avatar: me.avatar,
        isCampusRep: me.isCampusRep,
      ),
      memberCount: 1,
      isJoined: true,
      myStatus: CrewMemberStatus.member,
    );

    // Optimistically insert into caches.
    ref.read(crewDiscoverProvider.notifier).insertOptimistic(optimistic);
    ref.read(myActivitiesProvider.notifier).upsertLocal(optimistic);

    setState(() => _publishing = true);

    Object? creationError;
    final creationCompleter = Completer<CrewActivity?>();

    Future<void> runCreate() async {
      try {
        final api = ref.read(apiProvider);
        var finalCoverUrl = _coverImageUrl;
        String? finalCoverMediaId;

        if (_coverUploadBytes != null) {
          if (_committedUpload != null) {
            finalCoverUrl = _committedUpload!.url;
            finalCoverMediaId = _committedUpload!.mediaId;
          } else {
            // Through the upload encoder (WebP, D-098), not the cropper's PNG.
            final uploaded = (await uploadProcessedImage(
              mediaApi: api.media,
              bytes: _coverUploadBytes!,
              filename: _coverUploadFilename ?? 'activity_cover.webp',
              contentType: _coverUploadContentType,
              folder: 'activities',
              maxEdge: 1080,
              thumbEdge: null,
            ))
                .media;
            finalCoverUrl = uploaded.publicUrl;
            finalCoverMediaId = uploaded.mediaId;
            _committedUpload = (url: uploaded.publicUrl, mediaId: uploaded.mediaId);
          }
        }

        final created = await api.activities.create(
          title: title,
          description: description.isEmpty ? null : description,
          location: location,
          maxMembers: maxMembers,
          coverImage: _coverColor == null ? finalCoverUrl : null,
          coverMediaId: _coverColor == null ? finalCoverMediaId : null,
          coverColor: _coverColor,
          startDate: start,
          endDate: end,
          visibility: effectiveVisibility,
          idempotencyKey: _submissionKey.keyFor({
            'title': title,
            'description': description,
            'location': location,
            'maxMembers': maxMembers,
            'coverImage': _coverColor == null ? finalCoverUrl : null,
            'coverMediaId': _coverColor == null ? finalCoverMediaId : null,
            'coverColor': _coverColor,
            'startDate': start.toUtc().toIso8601String(),
            'endDate': end.toUtc().toIso8601String(),
            'visibility': effectiveVisibility.name,
          }),
        );
        _submissionKey.done();
        if (mounted) {
          ref
              .read(crewDiscoverProvider.notifier)
              .replaceActivity(tempId, created);
          ref
              .read(myActivitiesProvider.notifier)
              .replaceActivity(tempId, created);
          refreshAllLoadedCrewFeedsWidget(ref);
        }
        creationCompleter.complete(created);
      } on Object catch (err) {
        creationError = err;
        if (mounted) {
          ref.read(crewDiscoverProvider.notifier).removeActivity(tempId);
          ref.read(myActivitiesProvider.notifier).removeActivity(tempId);
        }
        creationCompleter.complete(null);
      }
    }

    unawaited(runCreate());

    // Open Invite Friends sheet immediately while publish runs in background.
    final invited = await showInviteFriendsSheet(
      context: context,
      pendingActivityFuture: creationCompleter.future,
      title: 'Invite your crew',
    );
    final created = await creationCompleter.future;
    if (!mounted) return;

    if (created == null) {
      setState(() => _publishing = false);
      final msg = creationError is HttpFailure &&
              (creationError as HttpFailure).message.isNotEmpty
          ? (creationError as HttpFailure).message
          : "Couldn't publish activity. Try again.";
      ref.read(toastsProvider).error(msg);
      return;
    }

    ref.read(toastsProvider).success(
          invited ? 'Activity published · invites sent' : 'Activity published',
        );
    _goBack();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final aff = ref.watch(campusAffiliationProvider);
    final hasCampus = aff.isActiveFor(user);
    final collegeName = aff.collegeNameFor(user);
    final blockReason = activityPublishBlockReason(
      title: _titleCtrl.text,
      location: _locCtrl.text,
      description: _descCtrl.text,
      dateRange: _dateRange,
    );
    final isValid = blockReason == null;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final kbInset = KeyboardInset.of(context);

    final ambientColor = resolveActivityAmbientColor(
      coverImage: _coverImageUrl,
      coverColor: _coverColor,
    );

    return SystemBarsRegion(
      dark: true,
      child: MeetifyyTheme(
        data: MeetifyyThemeData.dark,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Pinned full-height ambient dark liquid-glass canvas.
            _CreateAmbientCanvas(
              coverImageUrl: _coverImageUrl,
              coverUploadBytes: _coverUploadBytes,
              coverColor: _coverColor,
              ambientColor: ambientColor,
            ),

            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top bar: Back + "New activity" + Publish pill.
                Padding(
                  padding: EdgeInsets.fromLTRB(14, topInset + 10, 14, 10),
                  child: Row(
                    children: [
                      Pressable(
                        onTap: _goBack,
                        semanticLabel: 'Back',
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: const BoxDecoration(
                            color: Color.fromRGBO(255, 255, 255, 0.12),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: const MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 20,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'New activity',
                          style: MeetifyyFonts.interStyle(
                            size: 18.5,
                            weight: FontWeight.w800,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                      Pressable(
                        onTap: _publishing ? null : _publish,
                        semanticLabel: 'Publish',
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: isValid
                                ? MeetifyyColors.dark.primary
                                : const Color.fromRGBO(255, 255, 255, 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const MeetifyyIcon(
                                MeetifyyIcons.send,
                                size: 13.5,
                                color: Color(0xFFFFFFFF),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _publishing ? 'Publishing…' : 'Publish',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.5,
                                  weight: FontWeight.w700,
                                  color: isValid
                                      ? const Color(0xFFFFFFFF)
                                      : const Color.fromRGBO(
                                          255,
                                          255,
                                          255,
                                          0.62,
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                if (_publishHint != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(239, 68, 68, 0.22),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color.fromRGBO(248, 113, 113, 0.45),
                        ),
                      ),
                      child: Text(
                        _publishHint!,
                        textAlign: TextAlign.center,
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          weight: FontWeight.w600,
                          color: const Color(0xFFFECACA),
                        ),
                      ),
                    ),
                  ),

                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      18,
                      8,
                      18,
                      math.max(bottomInset, kbInset) + 32,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Title input centered above cover on phone.
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 255, 255, 0.06),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: const Color.fromRGBO(255, 255, 255, 0.12),
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              if (_titleCtrl.text.isEmpty)
                                IgnorePointer(
                                  child: Text(
                                    'Untitled activity',
                                    textAlign: TextAlign.center,
                                    style: MeetifyyFonts.interStyle(
                                      size: 17,
                                      weight: FontWeight.w700,
                                      color: const Color.fromRGBO(
                                        255,
                                        255,
                                        255,
                                        0.45,
                                      ),
                                    ),
                                  ),
                                ),
                              EditableText(
                                controller: _titleCtrl,
                                focusNode: _titleFocus,
                                textAlign: TextAlign.center,
                                style: MeetifyyFonts.interStyle(
                                  size: 17,
                                  weight: FontWeight.w700,
                                  color: const Color(0xFFFFFFFF),
                                ),
                                cursorColor: const Color(0xFF60A5FA),
                                backgroundCursorColor: const Color(0xFF1E3A8A),
                                inputFormatters: [
                                  LengthLimitingTextInputFormatter(
                                    maxActivityTitleLength,
                                  ),
                                ],
                                selectionControls:
                                    materialTextSelectionHandleControls,
                                contextMenuBuilder: (ctx, editable) =>
                                    AdaptiveTextSelectionToolbar.editableText(
                                  editableTextState: editable,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 280px square cover preview with Change & Remove buttons.
                        Center(
                          child: SizedBox(
                            width: 260,
                            height: 260,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(24),
                                  child: _coverUploadBytes != null
                                      ? Image.memory(
                                          _coverUploadBytes!,
                                          fit: BoxFit.cover,
                                        )
                                      : ActivityCoverImage(
                                          seed: _titleCtrl.text.isNotEmpty
                                              ? _titleCtrl.text
                                              : 'new-activity',
                                          size: 260,
                                          borderRadius: 24,
                                          coverImage: _coverImageUrl,
                                          coverColor: _coverColor,
                                        ),
                                ),
                                Positioned(
                                  right: 10,
                                  bottom: 10,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Pressable(
                                        onTap: _pickCover,
                                        semanticLabel: _coverImageUrl != null ||
                                                _coverUploadBytes != null
                                            ? 'Change cover'
                                            : 'Add cover',
                                        child: Container(
                                          height: 32,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color.fromRGBO(
                                              15,
                                              17,
                                              23,
                                              0.78,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: const Color.fromRGBO(
                                                255,
                                                255,
                                                255,
                                                0.18,
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const MeetifyyIcon(
                                                MeetifyyIcons.pencil,
                                                size: 11.5,
                                                color: Color(0xFFFFFFFF),
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                (_coverImageUrl != null ||
                                                        _coverUploadBytes !=
                                                            null)
                                                    ? 'Change'
                                                    : 'Add',
                                                style: MeetifyyFonts.interStyle(
                                                  size: 12,
                                                  weight: FontWeight.w600,
                                                  color:
                                                      const Color(0xFFFFFFFF),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (_coverImageUrl != null ||
                                          _coverUploadBytes != null) ...[
                                        const SizedBox(width: 6),
                                        Pressable(
                                          onTap: _removeCoverToColor,
                                          semanticLabel: 'Remove cover',
                                          child: Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              color: const Color.fromRGBO(
                                                15,
                                                17,
                                                23,
                                                0.78,
                                              ),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: const Color.fromRGBO(
                                                  255,
                                                  255,
                                                  255,
                                                  0.18,
                                                ),
                                              ),
                                            ),
                                            alignment: Alignment.center,
                                            child: const MeetifyyIcon(
                                              MeetifyyIcons.x,
                                              size: 14,
                                              color: Color(0xFFFFFFFF),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Description textarea.
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 255, 255, 0.06),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: const Color.fromRGBO(255, 255, 255, 0.10),
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.topLeft,
                            children: [
                              if (_descCtrl.text.isEmpty)
                                IgnorePointer(
                                  child: Text(
                                    'Add a description',
                                    style: MeetifyyFonts.interStyle(
                                      size: 14.5,
                                      color: const Color.fromRGBO(
                                        255,
                                        255,
                                        255,
                                        0.45,
                                      ),
                                    ),
                                  ),
                                ),
                              EditableText(
                                controller: _descCtrl,
                                focusNode: _descFocus,
                                minLines: 3,
                                maxLines: 5,
                                style: MeetifyyFonts.interStyle(
                                  size: 14.5,
                                  height: 1.45,
                                  color: const Color(0xFFFFFFFF),
                                ),
                                cursorColor: const Color(0xFF60A5FA),
                                backgroundCursorColor: const Color(0xFF1E3A8A),
                                inputFormatters: [
                                  LengthLimitingTextInputFormatter(
                                    maxActivityDescriptionLength,
                                  ),
                                ],
                                selectionControls:
                                    materialTextSelectionHandleControls,
                                contextMenuBuilder: (ctx, editable) =>
                                    AdaptiveTextSelectionToolbar.editableText(
                                  editableTextState: editable,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Date & Time picker row.
                        _FormGlassRow(
                          icon: MeetifyyIcons.calendarClock,
                          label: _dateRange.formattedSummary(),
                          isPlaceholder: _dateRange.isEmpty,
                          onTap: _openDateTime,
                          semanticLabel: 'Date & Time',
                        ),
                        const SizedBox(height: 10),

                        // Location input row.
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 255, 255, 0.06),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: const Color.fromRGBO(255, 255, 255, 0.10),
                            ),
                          ),
                          child: Row(
                            children: [
                              const MeetifyyIcon(
                                MeetifyyIcons.mapPin,
                                size: 16,
                                color: Color.fromRGBO(255, 255, 255, 0.72),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    if (_locCtrl.text.isEmpty)
                                      IgnorePointer(
                                        child: Text(
                                          'Add location',
                                          style: MeetifyyFonts.interStyle(
                                            size: 14.5,
                                            color: const Color.fromRGBO(
                                              255,
                                              255,
                                              255,
                                              0.45,
                                            ),
                                          ),
                                        ),
                                      ),
                                    EditableText(
                                      controller: _locCtrl,
                                      focusNode: _locFocus,
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.5,
                                        color: const Color(0xFFFFFFFF),
                                      ),
                                      cursorColor: const Color(0xFF60A5FA),
                                      backgroundCursorColor:
                                          const Color(0xFF1E3A8A),
                                      inputFormatters: [
                                        LengthLimitingTextInputFormatter(
                                          maxActivityLocationLength,
                                        ),
                                      ],
                                      selectionControls:
                                          materialTextSelectionHandleControls,
                                      contextMenuBuilder: (ctx, editable) =>
                                          AdaptiveTextSelectionToolbar
                                              .editableText(
                                        editableTextState: editable,
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Visibility selector row.
                        _FormGlassRow(
                          key: _visibilityKey,
                          icon: MeetifyyIcons.eye,
                          label: 'Who can see this activity',
                          trailing: _visibilityLabel(
                            hasCampus: hasCampus,
                            collegeName: collegeName,
                          ),
                          onTap: () => _openVisibilityMenu(
                            hasCampus: hasCampus,
                            collegeName: collegeName,
                          ),
                          semanticLabel: 'Who can see this activity',
                        ),
                        const SizedBox(height: 10),

                        // Capacity row.
                        _FormGlassRow(
                          icon: MeetifyyIcons.users,
                          label: 'Capacity',
                          trailing: _capacityLabel(),
                          onTap: _openCapacity,
                          semanticLabel: 'Capacity',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FormGlassRow extends StatelessWidget {
  const _FormGlassRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.semanticLabel,
    this.trailing,
    this.isPlaceholder = false,
  });

  final IconPathData icon;
  final String label;
  final VoidCallback onTap;
  final String semanticLabel;
  final String? trailing;
  final bool isPlaceholder;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: const Color.fromRGBO(255, 255, 255, 0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.10),
          ),
        ),
        child: Row(
          children: [
            MeetifyyIcon(
              icon,
              size: 16,
              color: const Color.fromRGBO(255, 255, 255, 0.72),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(
                  size: 14.5,
                  weight: FontWeight.w500,
                  color: isPlaceholder
                      ? const Color.fromRGBO(255, 255, 255, 0.48)
                      : const Color(0xFFFFFFFF),
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Text(
                trailing!,
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  weight: FontWeight.w600,
                  color: const Color.fromRGBO(255, 255, 255, 0.72),
                ),
              ),
              const SizedBox(width: 4),
            ],
            const MeetifyyIcon(
              MeetifyyIcons.chevronRight,
              size: 16,
              color: Color.fromRGBO(255, 255, 255, 0.48),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateAmbientCanvas extends ConsumerWidget {
  const _CreateAmbientCanvas({
    required this.coverImageUrl,
    required this.coverUploadBytes,
    required this.coverColor,
    required this.ambientColor,
  });

  final String? coverImageUrl;
  final Uint8List? coverUploadBytes;
  final String? coverColor;
  final Color ambientColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaLoaderProvider);
    final solid = parseCssColor(coverColor);
    final sources = coverImageUrl != null
        ? loader.signedSources(coverImageUrl!)
        : const <MediaSource>[];

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: solid ?? const Color(0xFF0B0D14)),
          if (coverUploadBytes != null)
            Opacity(
              opacity: 0.65,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 36, sigmaY: 36),
                child: Transform.scale(
                  scale: 1.18,
                  child: Image.memory(coverUploadBytes!, fit: BoxFit.cover),
                ),
              ),
            )
          else if (sources.isNotEmpty)
            Opacity(
              opacity: 0.65,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 36, sigmaY: 36),
                child: Transform.scale(
                  scale: 1.18,
                  child: Image(
                    image: ResizeImage(
                      MediaImage(
                        ref: coverImageUrl!,
                        variant: 'activity-create-ambient',
                        sources: sources,
                        loader: loader,
                      ),
                      width: 200,
                      height: 200,
                      policy: ResizeImagePolicy.fit,
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.7, -0.5),
                radius: 0.9,
                colors: [
                  ambientColor.withValues(alpha: 0.28),
                  const Color(0x00000000),
                ],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.fromRGBO(11, 13, 20, 0.55),
                  Color.fromRGBO(11, 13, 20, 0.85),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
