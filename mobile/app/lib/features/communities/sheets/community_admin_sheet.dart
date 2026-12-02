import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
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
import '../../../shared/media/media_cropper.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/community_detail_controller.dart';
import '../domain/community_meta.dart';
import '../widgets/community_avatar.dart';
import '../../../core/network/retry_hint.dart';

enum CommunityAdminTab { details, appearance, requests, danger }

/// Opens Community Settings / Moderation drag sheet (`CommunityAdminModal.jsx`):
/// - Owners see Details, Appearance, Join Requests (when private), Danger Zone.
/// - Moderators on private communities see Join Requests.
Future<void> showCommunityAdminSheet(
  BuildContext context, {
  required String communityId,
  CommunityAdminTab initialTab = CommunityAdminTab.details,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Community settings',
    builder: (sheetCtx) => _CommunityAdminBody(
      communityId: communityId,
      initialTab: initialTab,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _CommunityAdminBody extends ConsumerStatefulWidget {
  const _CommunityAdminBody({
    required this.communityId,
    required this.initialTab,
    required this.onClose,
  });

  final String communityId;
  final CommunityAdminTab initialTab;
  final VoidCallback onClose;

  @override
  ConsumerState<_CommunityAdminBody> createState() => _CommunityAdminBodyState();
}

class _CommunityAdminBodyState extends ConsumerState<_CommunityAdminBody> {
  late CommunityAdminTab _tab;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  final FocusNode _nameFocus = FocusNode();
  final FocusNode _descFocus = FocusNode();
  bool _initialized = false;
  bool _uploadingAvatar = false;
  bool _uploadingCover = false;
  String? _avatarKey;
  String? _coverKey;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _nameCtrl = TextEditingController();
    _descCtrl = TextEditingController();
    if (_tab == CommunityAdminTab.requests) {
      unawaited(
        Future.microtask(() {
          if (mounted) {
            unawaited(
              ref
                  .read(communityDetailProvider(widget.communityId).notifier)
                  .loadJoinRequests(),
            );
          }
        }),
      );
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _nameFocus.dispose();
    _descFocus.dispose();
    super.dispose();
  }

  void _seedFields(CommunityDetail comm) {
    if (_initialized) return;
    _initialized = true;
    _nameCtrl.text = comm.name;
    _descCtrl.text = limitLineBreaks(normalizeMultilineText(comm.description));
    _avatarKey = comm.avatar;
    _coverKey = comm.coverImage;
  }

  void _selectTab(CommunityAdminTab tab) {
    setState(() => _tab = tab);
    if (tab == CommunityAdminTab.requests) {
      unawaited(
        ref
            .read(communityDetailProvider(widget.communityId).notifier)
            .loadJoinRequests(),
      );
    }
  }

  bool _hasChanges(CommunityDetail comm) {
    final trimmedName = _nameCtrl.text.trim();
    final normDesc = normalizeMultilineText(_descCtrl.text);
    final origDesc = normalizeMultilineText(comm.description);
    return trimmedName != comm.name ||
        normDesc != origDesc ||
        _avatarKey != comm.avatar ||
        _coverKey != comm.coverImage;
  }

  bool get _hasValidDetails {
    final trimmedName = _nameCtrl.text.trim();
    if (trimmedName.isEmpty || validateCommunityName(trimmedName) != null) {
      return false;
    }
    final descLen = normalizeMultilineText(_descCtrl.text).length;
    return descLen >= communityDescriptionMin &&
        descLen <= communityDescriptionMax;
  }

  Future<void> _saveDetails(CommunityDetailController ctrl) async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ref.read(toastsProvider).error('Name is required');
      return;
    }
    final problem = validateCommunityName(name);
    if (problem != null) {
      ref.read(toastsProvider).error(problem);
      return;
    }
    final ok = await ctrl.updateDetails(
      name: name,
      description: normalizeMultilineText(_descCtrl.text),
      avatarKey: _avatarKey,
      coverKey: _coverKey,
    );
    if (ok && mounted) {
      widget.onClose();
    }
  }

  Future<void> _pickAndUpload({required bool isCover}) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    try {
      final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
      if (picked == null || !mounted) return;
      final cropped = await showMediaCropper(
        context: context,
        imageBytes: picked.bytes,
        aspect: isCover ? 5.0 : 1.0,
        cropShape: isCover ? CropShape.rect : CropShape.round,
        maxOutputEdge: isCover ? 1920 : 512,
        onError: (msg) => ref.read(toastsProvider).error(msg),
      );
      if (cropped == null || !mounted) return;
      setState(() {
        if (isCover) {
          _uploadingCover = true;
        } else {
          _uploadingAvatar = true;
        }
      });
      final uploaded = await uploadProcessedImage(
        mediaApi: ref.read(apiProvider).media,
        bytes: cropped.bytes,
        filename: cropped.filename,
        contentType: cropped.contentType,
        folder: isCover ? 'community-covers' : 'community-icons',
        maxEdge: isCover ? 1920 : 512,
      );
      if (!mounted) return;
      setState(() {
        if (isCover) {
          _coverKey = uploaded.media.publicUrl;
        } else {
          _avatarKey = uploaded.media.publicUrl;
        }
      });
    } on ApiFailure catch (f) {
      if (mounted) {
        ref.read(toastsProvider).error(
              f.message.isNotEmpty ? f.message : 'Upload failed',
            );
      }
    } on ImageUploadException catch (e) {
      if (mounted) ref.read(toastsProvider).error(e.message);
    } on Object {
      if (mounted) ref.read(toastsProvider).error('Upload failed');
    } finally {
      if (mounted) {
        setState(() {
          _uploadingAvatar = false;
          _uploadingCover = false;
        });
      }
    }
  }

  Future<void> _confirmDelete(
    CommunityDetailController ctrl,
    CommunityDetail comm,
  ) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete Community',
      description:
          '"${comm.name}" and all of its content will be permanently removed.',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      destructive: true,
      icon: MeetifyyIcons.trash2,
    );
    if (!confirmed || !mounted) return;
    final ok = await ctrl.deleteCommunity();
    if (!ok || !mounted) return;
    final router = GoRouter.of(context);
    widget.onClose();
    router.go(Routes.communities);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final me = ref.watch(sessionControllerProvider.select((s) => s.user));
    final state = ref.watch(communityDetailProvider(widget.communityId));
    final ctrl = ref.read(communityDetailProvider(widget.communityId).notifier);
    final comm = state.community;
    if (comm == null) return const SizedBox.shrink();
    _seedFields(comm);

    final isOwner =
        (me != null && comm.ownerId == me.id) || comm.userRole == 'OWNER';
    final tabs = isOwner
        ? <CommunityAdminTab>[
            CommunityAdminTab.details,
            CommunityAdminTab.appearance,
            if (comm.isPrivate) CommunityAdminTab.requests,
            CommunityAdminTab.danger,
          ]
        : <CommunityAdminTab>[CommunityAdminTab.requests];

    if (!tabs.contains(_tab)) {
      _tab = tabs.first;
    }

    final sheetH = MediaQuery.sizeOf(context).height * 0.85;

    return SizedBox(
      height: sheetH,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  isOwner ? 'Community Settings' : 'Join Requests',
                  style: MeetifyyFonts.interStyle(
                    size: 18,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
              ),
              Pressable(
                onTap: widget.onClose,
                semanticLabel: 'Close',
                child: SizedBox.square(
                  dimension: 34,
                  child: Center(
                    child: MeetifyyIcon(
                      MeetifyyIcons.x,
                      size: 20,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (tabs.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final t in tabs)
                    _AdminTabChip(
                      tab: t,
                      active: _tab == t,
                      pendingCount:
                          t == CommunityAdminTab.requests && state.hasLoadedRequests
                              ? state.joinRequests.length
                              : null,
                      onTap: () => _selectTab(t),
                    ),
                ],
              ),
            ),
          if (tabs.length > 1) ...[
            Container(height: 1, color: colors.borderLight),
            const SizedBox(height: 14),
          ],
          Expanded(
            child: SingleChildScrollView(
              child: switch (_tab) {
                CommunityAdminTab.details =>
                  _buildDetailsTab(colors, comm, state, ctrl),
                CommunityAdminTab.appearance =>
                  _buildAppearanceTab(colors, comm, state, ctrl),
                CommunityAdminTab.requests =>
                  _buildRequestsTab(colors, state, ctrl),
                CommunityAdminTab.danger =>
                  _buildDangerTab(colors, comm, state, ctrl),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailsTab(
    MeetifyyColors colors,
    CommunityDetail comm,
    CommunityDetailState state,
    CommunityDetailController ctrl,
  ) {
    final descLen = normalizeMultilineText(_descCtrl.text).length;
    final canSave = _hasChanges(comm) &&
        _hasValidDetails &&
        !_uploadingAvatar &&
        !_uploadingCover &&
        !state.updatingDetails;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Name',
          style: MeetifyyFonts.interStyle(
            size: 13.5,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: _nameFocus.requestFocus,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: EditableText(
              controller: _nameCtrl,
              focusNode: _nameFocus,
              maxLines: 1,
              style: MeetifyyFonts.interStyle(size: 15, color: colors.textMain),
              cursorColor: colors.primaryInk,
              selectionColor: colors.primaryInk.withValues(alpha: 0.25),
              backgroundCursorColor: colors.bgSoft,
              onChanged: (v) {
                if (v.length > communityNameMax) {
                  _nameCtrl.text = v.substring(0, communityNameMax);
                  _nameCtrl.selection = const TextSelection.collapsed(
                    offset: communityNameMax,
                  );
                }
                setState(() {});
              },
            ),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '${_nameCtrl.text.length} / $communityNameMax',
            style: MeetifyyFonts.interStyle(size: 12, color: colors.textMuted),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Description',
          style: MeetifyyFonts.interStyle(
            size: 13.5,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: _descFocus.requestFocus,
          child: Container(
            constraints: const BoxConstraints(minHeight: 88),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: EditableText(
              controller: _descCtrl,
              focusNode: _descFocus,
              maxLines: null,
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                height: 1.4,
                color: colors.textMain,
              ),
              cursorColor: colors.primaryInk,
              selectionColor: colors.primaryInk.withValues(alpha: 0.25),
              backgroundCursorColor: colors.bgSoft,
              onChanged: (v) {
                var capped = limitLineBreaks(v);
                if (capped.length > communityDescriptionMax) {
                  capped = capped.substring(0, communityDescriptionMax);
                }
                if (capped != v) {
                  _descCtrl.value = TextEditingValue(
                    text: capped,
                    selection: TextSelection.collapsed(offset: capped.length),
                  );
                }
                setState(() {});
              },
            ),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '$descLen / $communityDescriptionMax',
            style: MeetifyyFonts.interStyle(size: 12, color: colors.textMuted),
          ),
        ),
        const SizedBox(height: 18),
        _SaveActionRow(
          saving: state.updatingDetails,
          disabled: !canSave,
          onCancel: state.updatingDetails ? null : widget.onClose,
          onSave: () => unawaited(_saveDetails(ctrl)),
        ),
      ],
    );
  }

  Widget _buildAppearanceTab(
    MeetifyyColors colors,
    CommunityDetail comm,
    CommunityDetailState state,
    CommunityDetailController ctrl,
  ) {
    final previewSummary = comm.toSummary().copyWithPatch({
      'avatar': _avatarKey,
      'coverImage': _coverKey,
    });
    final loader = ref.watch(mediaLoaderProvider);
    final coverSources = loader.communityCoverSources(_coverKey);
    final canSave = _hasChanges(comm) &&
        _hasValidDetails &&
        !_uploadingAvatar &&
        !_uploadingCover &&
        !state.updatingDetails;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Community Icon',
          style: MeetifyyFonts.interStyle(
            size: 14,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius:
                    BorderRadius.circular(Radii.communityAvatar(80) + 1.5),
                border: Border.all(color: colors.border, width: 1.5),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CommunityAvatar(community: previewSummary, size: 80),
                  if (_uploadingAvatar)
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(0, 0, 0, 0.45),
                        borderRadius: BorderRadius.circular(
                          Radii.communityAvatar(80),
                        ),
                      ),
                      child: const Center(
                        child: MeetifyySpinner(
                          size: 20,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Pressable(
              enabled: !_uploadingAvatar && !_uploadingCover,
              onTap: () => unawaited(_pickAndUpload(isCover: false)),
              semanticLabel: 'Change',
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_uploadingAvatar)
                      MeetifyySpinner(size: 14, color: colors.textMain)
                    else
                      MeetifyyIcon(
                        MeetifyyIcons.pencil,
                        size: 15,
                        color: colors.textMain,
                      ),
                    const SizedBox(width: 6),
                    Text(
                      _uploadingAvatar ? 'Uploading…' : 'Change',
                      style: MeetifyyFonts.interStyle(
                        size: 13.5,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          'Cover Image',
          style: MeetifyyFonts.interStyle(
            size: 14,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 120,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors.isDark
                    ? const [Color(0xFF1F2433), Color(0xFF141824)]
                    : const [
                        Color(0xFFEEF2FF),
                        Color(0xFFE0E7FF),
                        Color(0xFFF1F5F9),
                      ],
              ),
              border: Border.all(color: colors.border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (coverSources.isNotEmpty)
                  Image(
                    image: MediaImage(
                      ref: _coverKey!,
                      variant: 'communityCover',
                      sources: coverSources,
                      loader: loader,
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                if (_uploadingCover)
                  const ColoredBox(
                    color: Color.fromRGBO(0, 0, 0, 0.45),
                    child: Center(
                      child: MeetifyySpinner(
                        size: 20,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Pressable(
            enabled: !_uploadingAvatar && !_uploadingCover,
            onTap: () => unawaited(_pickAndUpload(isCover: true)),
            semanticLabel: 'Change Cover',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_uploadingCover)
                    MeetifyySpinner(size: 14, color: colors.textMain)
                  else
                    MeetifyyIcon(
                      MeetifyyIcons.image,
                      size: 16,
                      color: colors.textMain,
                    ),
                  const SizedBox(width: 6),
                  Text(
                    _uploadingCover ? 'Uploading…' : 'Change Cover',
                    style: MeetifyyFonts.interStyle(
                      size: 13.5,
                      weight: FontWeight.w600,
                      color: colors.textMain,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _SaveActionRow(
          saving: state.updatingDetails,
          disabled: !canSave,
          onCancel: state.updatingDetails ? null : widget.onClose,
          onSave: () => unawaited(_saveDetails(ctrl)),
        ),
      ],
    );
  }

  Widget _buildRequestsTab(
    MeetifyyColors colors,
    CommunityDetailState state,
    CommunityDetailController ctrl,
  ) {
    final reqs = state.joinRequests;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          state.loadingRequests && !state.hasLoadedRequests
              ? 'Pending Requests'
              : 'Pending Requests (${reqs.length})',
          style: MeetifyyFonts.interStyle(
            size: 15,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 12),
        if (state.loadingRequests && !state.hasLoadedRequests)
          const RowSkeleton(count: 3, rowHeight: 60)
        else if (state.requestsError != null && reqs.isEmpty)
          ErrorState(
            title: "Couldn't load requests",
            message: retryHint(state.requestsError),
            onRetry: () => unawaited(ctrl.loadJoinRequests()),
          )
        else if (reqs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(
              'No pending join requests.',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14,
                color: colors.textMuted,
              ),
            ),
          )
        else
          for (var i = 0; i < reqs.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final r = reqs[i];
                final busy = state.busyRequestIds.contains(r.id);
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      UserAvatar(
                        avatar: r.user.avatar,
                        size: 40,
                        name: r.user.shownName,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.user.shownName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 14,
                                weight: FontWeight.w600,
                                color: colors.textMain,
                              ),
                            ),
                            if (r.user.username.isNotEmpty)
                              Text(
                                '@${r.user.username}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 12.2,
                                  color: colors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Pressable(
                        enabled: !busy,
                        onTap: () => unawaited(ctrl.acceptJoinRequest(r)),
                        semanticLabel: 'Accept ${r.user.shownName}',
                        child: Opacity(
                          opacity: busy ? 0.6 : 1,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Accept',
                              style: MeetifyyFonts.interStyle(
                                size: 12.8,
                                weight: FontWeight.w600,
                                color: const Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Pressable(
                        enabled: !busy,
                        onTap: () => unawaited(ctrl.declineJoinRequest(r)),
                        semanticLabel: 'Decline ${r.user.shownName}',
                        child: Opacity(
                          opacity: busy ? 0.6 : 1,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: colors.border),
                            ),
                            child: Text(
                              'Decline',
                              style: MeetifyyFonts.interStyle(
                                size: 12.8,
                                weight: FontWeight.w600,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
      ],
    );
  }

  Widget _buildDangerTab(
    MeetifyyColors colors,
    CommunityDetail comm,
    CommunityDetailState state,
    CommunityDetailController ctrl,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.danger.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Danger Zone',
            style: MeetifyyFonts.interStyle(
              size: 16,
              weight: FontWeight.w700,
              color: colors.danger,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Delete Community',
            style: MeetifyyFonts.interStyle(
              size: 14.8,
              weight: FontWeight.w600,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Once deleted, "${comm.name}" and all of its posts and memberships are permanently removed.',
            style: MeetifyyFonts.interStyle(
              size: 13.4,
              height: 1.4,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Want to step down instead? Open Members, tap ⋯ next to someone, and choose Make owner. You will stay on as a moderator and can then leave.',
            style: MeetifyyFonts.interStyle(
              size: 13.4,
              height: 1.4,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: Pressable(
              enabled: !state.deletingCommunity,
              onTap: () => unawaited(_confirmDelete(ctrl, comm)),
              semanticLabel: 'Delete Community',
              child: Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: colors.danger,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      state.deletingCommunity ? 'Deleting…' : 'Delete Community',
                      style: MeetifyyFonts.interStyle(
                        size: 14,
                        weight: FontWeight.w600,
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

class _AdminTabChip extends StatelessWidget {
  const _AdminTabChip({
    required this.tab,
    required this.active,
    this.pendingCount,
    required this.onTap,
  });

  final CommunityAdminTab tab;
  final bool active;
  final int? pendingCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = switch (tab) {
      CommunityAdminTab.details => 'Details',
      CommunityAdminTab.appearance => 'Appearance',
      CommunityAdminTab.requests => 'Join Requests',
      CommunityAdminTab.danger => 'Danger Zone',
    };
    final activeColor =
        tab == CommunityAdminTab.danger ? colors.danger : colors.primaryInk;

    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? activeColor : const Color(0x00000000),
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 13.8,
                weight: active ? FontWeight.w600 : FontWeight.w400,
                color: active ? activeColor : colors.textMuted,
              ),
            ),
            if (pendingCount != null && pendingCount! > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$pendingCount',
                  style: MeetifyyFonts.interStyle(
                    size: 11,
                    weight: FontWeight.w700,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SaveActionRow extends StatelessWidget {
  const _SaveActionRow({
    required this.saving,
    required this.disabled,
    required this.onCancel,
    required this.onSave,
  });

  final bool saving;
  final bool disabled;
  final VoidCallback? onCancel;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // A Wrap: with large text Save moves under Cancel instead of running
    // off the sheet (D-099).
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 10,
      runSpacing: 8,
      children: [
        Pressable(
          enabled: onCancel != null,
          onTap: onCancel,
          semanticLabel: 'Cancel',
          child: Opacity(
            opacity: onCancel == null ? 0.5 : 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Cancel',
                style: MeetifyyFonts.interStyle(
                  size: 14,
                  weight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
          ),
        ),
        Pressable(
          enabled: !disabled && !saving,
          onTap: onSave,
          semanticLabel: 'Save Changes',
          child: Opacity(
            opacity: (disabled || saving) ? 0.5 : 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (saving) ...[
                    const MeetifyySpinner(
                      size: 14,
                      color: Color(0xFFFFFFFF),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    saving ? 'Saving…' : 'Save Changes',
                    style: MeetifyyFonts.interStyle(
                      size: 14,
                      weight: FontWeight.w600,
                      color: const Color(0xFFFFFFFF),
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
