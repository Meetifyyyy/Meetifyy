import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_gate.dart';
import '../../../shared/media/media_cropper.dart';
import '../application/explore_communities_controller.dart';
import '../application/my_communities.dart';
import '../domain/community_meta.dart';
import '../widgets/community_avatar.dart';

/// Opens the 4-step Create Community wizard sheet (`CreateCommunityModal.jsx`).
Future<void> showCreateCommunitySheet(
  BuildContext context, {
  bool isCampusCommunity = false,
}) {
  return showDragSheet<void>(
    context: context,
    drag: false,
    handle: false,
    dismissible: true,
    semanticLabel: 'Create community',
    builder: (sheetCtx) => _CreateCommunityBody(
      initialCampusCommunity: isCampusCommunity,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _CreateCommunityBody extends ConsumerStatefulWidget {
  const _CreateCommunityBody({
    required this.initialCampusCommunity,
    required this.onClose,
  });

  final bool initialCampusCommunity;
  final VoidCallback onClose;

  @override
  ConsumerState<_CreateCommunityBody> createState() =>
      _CreateCommunityBodyState();
}

class _CreateCommunityBodyState extends ConsumerState<_CreateCommunityBody> {
  int _step = 1;
  CommunityCategoryOption? _selectedCategory;
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  final FocusNode _descFocus = FocusNode();

  int _gradientIndex = 0;
  PickedImage? _pickedIcon;
  String _privacy = 'public'; // 'public' | 'private' | 'campus'
  bool _submitting = false;

  String? _idempotencyKey;
  String? _lastPayloadSignature;
  String? _cachedDefaultSignature;
  String? _cachedDefaultUrl;
  PickedImage? _cachedPickedIcon;
  String? _cachedPickedUrl;

  @override
  void initState() {
    super.initState();
    _gradientIndex =
        math.Random().nextInt(communityAvatarGradients.length);
    if (widget.initialCampusCommunity) {
      _privacy = 'campus';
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

  String? get _nameProblem {
    final trimmed = _nameCtrl.text.trim();
    if (trimmed.isEmpty) return null;
    return validateCommunityName(trimmed);
  }

  bool get _isNameValid =>
      _nameCtrl.text.trim().isNotEmpty && _nameProblem == null;

  bool get _isDescValid {
    final normalized = normalizeMultilineText(_descCtrl.text);
    return normalized.length >= communityDescriptionMin &&
        normalized.length <= communityDescriptionMax;
  }

  bool get _canContinue {
    return switch (_step) {
      1 => _selectedCategory != null,
      2 => _isNameValid && _isDescValid,
      3 => true,
      _ => false,
    };
  }

  void _handleBack() {
    if (_submitting) return;
    if (_step > 1) {
      setState(() => _step--);
    } else {
      widget.onClose();
    }
  }

  void _goNext() {
    if (!_canContinue || _step >= 4) return;
    final nextStep = _step + 1;
    setState(() => _step = nextStep);
    if (nextStep == 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nameFocus.requestFocus();
      });
    }
  }

  Future<void> _pickAndCropIcon() async {
    try {
      final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
      if (picked == null || !mounted) return;
      final cropped = await showMediaCropper(
        context: context,
        imageBytes: picked.bytes,
        aspect: 1.0,
        cropShape: CropShape.rect,
        maxOutputEdge: 512,
        onError: (msg) => ref.read(toastsProvider).error(msg),
      );
      if (cropped == null || !mounted) return;
      setState(() {
        _pickedIcon = cropped;
        _cachedPickedIcon = null;
        _cachedPickedUrl = null;
      });
    } on ImageUploadException catch (e) {
      if (mounted) ref.read(toastsProvider).error(e.message);
    } on Object {
      if (mounted) {
        ref.read(toastsProvider).error('Could not open image picker.');
      }
    }
  }

  Future<String?> _resolveAvatarUrl(
    MeetifyyApi api,
    String trimmedName,
    String gradientCss,
  ) async {
    final icon = _pickedIcon;
    if (icon != null) {
      if (identical(_cachedPickedIcon, icon) && _cachedPickedUrl != null) {
        return _cachedPickedUrl;
      }
      final uploaded = await uploadProcessedImage(
        mediaApi: api.media,
        bytes: icon.bytes,
        filename: icon.filename,
        contentType: icon.contentType,
        folder: 'communities',
        maxEdge: 512,
      );
      _cachedPickedIcon = icon;
      _cachedPickedUrl = uploaded.media.publicUrl;
      return uploaded.media.publicUrl;
    }

    final letter = trimmedName.isEmpty
        ? '?'
        : trimmedName.characters.first.toUpperCase();
    final defaultSig = '$letter|$gradientCss';
    if (_cachedDefaultUrl != null && _cachedDefaultSignature == defaultSig) {
      return _cachedDefaultUrl;
    }

    final Uint8List? png = await generateCommunityInitialAvatarPng(
      trimmedName,
      gradientCss,
    );
    if (png == null || png.isEmpty) return null;

    final uploaded = await api.media.uploadWithFallback(
      png,
      filename: 'community-icon.png',
      contentType: 'image/png',
      folder: 'communities',
      width: 512,
      height: 512,
    );
    _cachedDefaultSignature = defaultSig;
    _cachedDefaultUrl = uploaded.publicUrl;
    return uploaded.publicUrl;
  }

  Future<void> _submit() async {
    if (_submitting || _selectedCategory == null || !_isNameValid || !_isDescValid) {
      return;
    }
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }

    final user = ref.read(sessionControllerProvider).user;
    final hasVerifiedCollege = hasActiveCampusAffiliation(user);
    final effectivePrivacy =
        (!hasVerifiedCollege && _privacy == 'campus') ? 'public' : _privacy;

    final trimmedName = _nameCtrl.text.trim();
    final normalizedDesc = normalizeMultilineText(_descCtrl.text);
    final gradient = communityAvatarGradients[_gradientIndex];
    final signature =
        '$trimmedName|$normalizedDesc|$effectivePrivacy|$gradient|${_pickedIcon?.bytes.length ?? 0}|${_pickedIcon?.filename ?? ''}';
    if (_idempotencyKey == null || _lastPayloadSignature != signature) {
      _lastPayloadSignature = signature;
      _idempotencyKey =
          'create-comm-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(99999)}';
    }

    setState(() => _submitting = true);

    try {
      final api = ref.read(apiProvider);
      final avatarUrl = await _resolveAvatarUrl(api, trimmedName, gradient);
      final isCampus =
          hasVerifiedCollege && (widget.initialCampusCommunity || effectivePrivacy == 'campus');
      final isPrivate = effectivePrivacy == 'private';

      final created = await api.communities.create(
        name: trimmedName,
        description: normalizedDesc,
        avatarKey: avatarUrl,
        color: gradient,
        isPrivate: isPrivate,
        isCampusCommunity: isCampus,
        privacy: effectivePrivacy,
        idempotencyKey: _idempotencyKey,
      );
      if (!mounted) return;

      ref.read(myCommunitiesProvider.notifier).applyJoinLeave(
            created.id,
            joined: true,
            memberCount: math.max(1, created.memberCount),
            seed: created.toSummary(),
          );
      unawaited(ref.read(myCommunitiesProvider.notifier).refresh());
      unawaited(ref.read(exploreCommunitiesProvider.notifier).refresh());
      ref.read(toastsProvider).success('Community created!');

      final router = GoRouter.of(context);
      widget.onClose();
      unawaited(
        router.push<void>(Routes.community(created.id), extra: const PageOpen()),
      );
    } on ApiFailure catch (f) {
      if (!mounted) return;
      final message = (f is HttpFailure && f.status == 400 && f.message.isNotEmpty)
          ? f.message
          : "Couldn't create community";
      ref.read(toastsProvider).error(message);
    } on Object {
      if (!mounted) return;
      ref.read(toastsProvider).error("Couldn't create community");
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final hasVerifiedCollege = hasActiveCampusAffiliation(user);
    if (!hasVerifiedCollege && _privacy == 'campus') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _privacy == 'campus') {
          setState(() => _privacy = 'public');
        }
      });
    }
    final gradientCss = communityAvatarGradients[_gradientIndex];
    final sheetH = MediaQuery.sizeOf(context).height * 0.85;

    final closeButton = Pressable(
      enabled: !_submitting,
      onTap: widget.onClose,
      semanticLabel: 'Close',
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: colors.bgSoft,
          shape: BoxShape.circle,
        ),
        child: Center(
          child: MeetifyyIcon(
            MeetifyyIcons.x,
            size: 18,
            color: colors.textMuted,
          ),
        ),
      ),
    );

    if (user?.isVerified != true) {
      return SizedBox(
        height: sheetH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [closeButton],
            ),
            const Expanded(
              child: Center(
                child: VerificationGate(
                  message: 'Verify your account to create a community.',
                  child: SizedBox.shrink(),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return PopScope(
      canPop: _step == 1 && !_submitting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_submitting && _step > 1) {
          setState(() => _step--);
        }
      },
      child: SizedBox(
        height: sheetH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [closeButton],
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 12),
                child: switch (_step) {
                  1 => _buildStepCategory(colors),
                  2 => _buildStepDetails(colors),
                  3 => _buildStepIcon(colors, gradientCss),
                  _ => _buildStepPrivacy(colors, hasVerifiedCollege),
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: colors.borderLight, width: 1),
                ),
              ),
              child: Row(
                children: [
                  if (_step > 1)
                    Pressable(
                      enabled: !_submitting,
                      onTap: _handleBack,
                      semanticLabel: 'Back',
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'Back',
                          style: MeetifyyFonts.interStyle(
                            size: 13.8,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 66),
                  const Spacer(),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var s = 1; s <= 4; s++) ...[
                        if (s > 1) const SizedBox(width: 6),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: _step == s
                                ? colors.textMain
                                : colors.border,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const Spacer(),
                  if (_step < 4)
                    Pressable(
                      enabled: _canContinue,
                      onTap: _goNext,
                      semanticLabel: 'Continue',
                      child: Opacity(
                        opacity: _canContinue ? 1.0 : 0.45,
                        child: Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          decoration: BoxDecoration(
                            color: colors.textMain,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Continue',
                            style: MeetifyyFonts.interStyle(
                              size: 13.8,
                              weight: FontWeight.w600,
                              color: colors.bgMain,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    Pressable(
                      enabled: !_submitting,
                      onTap: () => unawaited(_submit()),
                      semanticLabel: 'Create community',
                      child: Opacity(
                        opacity: _submitting ? 0.7 : 1.0,
                        child: Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          decoration: BoxDecoration(
                            color: colors.textMain,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_submitting) ...[
                                MeetifyySpinner(
                                  size: 13,
                                  color: colors.bgMain,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                _submitting ? 'Creating…' : 'Create',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.8,
                                  weight: FontWeight.w600,
                                  color: colors.bgMain,
                                ),
                              ),
                            ],
                          ),
                        ),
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

  Widget _buildStepCategory(MeetifyyColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'What will your community be about?',
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Choose a topic to help people discover your community.',
          style: MeetifyyFonts.interStyle(
            size: 13.6,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final cat in communityCategories)
              Builder(
                builder: (context) {
                  final selected = _selectedCategory?.label == cat.label;
                  return Pressable(
                    onTap: () => setState(() => _selectedCategory = cat),
                    semanticLabel: cat.label,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? colors.primary.withValues(alpha: 0.12)
                            : colors.bgSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected ? colors.primary : colors.borderLight,
                          width: selected ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(cat.emoji, style: const TextStyle(fontSize: 15)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              cat.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 13.4,
                                weight:
                                    selected ? FontWeight.w600 : FontWeight.w500,
                                color: selected ? colors.primary : colors.textMain,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildStepDetails(MeetifyyColors colors) {
    final problem = _nameProblem;
    final nameLen = _nameCtrl.text.length;
    final descLen = normalizeMultilineText(_descCtrl.text).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Create your community',
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Choose a name and description that clearly explains your community.',
          style: MeetifyyFonts.interStyle(
            size: 13.6,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Name',
          style: MeetifyyFonts.interStyle(
            size: 13.5,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        AnimatedBuilder(
          animation: _nameFocus,
          builder: (context, child) => GestureDetector(
            onTap: _nameFocus.requestFocus,
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: problem != null
                      ? colors.danger
                      : (_nameFocus.hasFocus ? colors.primary : colors.border),
                  width: _nameFocus.hasFocus || problem != null ? 1.5 : 1,
                ),
              ),
              child: child,
            ),
          ),
          child: EditableText(
            controller: _nameCtrl,
            focusNode: _nameFocus,
            maxLines: 1,
            textInputAction: TextInputAction.next,
            style: MeetifyyFonts.interStyle(size: 15, color: colors.textMain),
            cursorColor: colors.primary,
            selectionColor: colors.primary.withValues(alpha: 0.25),
            backgroundCursorColor: colors.bgSoft,
            onSubmitted: (_) => _descFocus.requestFocus(),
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
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: problem != null
                  ? Text(
                      problem,
                      style: MeetifyyFonts.interStyle(
                        size: 12,
                        color: colors.danger,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Text(
              '$nameLen/$communityNameMax',
              style: MeetifyyFonts.interStyle(
                size: 12,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Description',
          style: MeetifyyFonts.interStyle(
            size: 13.5,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        AnimatedBuilder(
          animation: _descFocus,
          builder: (context, child) => GestureDetector(
            onTap: _descFocus.requestFocus,
            child: Container(
              constraints: const BoxConstraints(minHeight: 88),
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _descFocus.hasFocus ? colors.primary : colors.border,
                  width: _descFocus.hasFocus ? 1.5 : 1,
                ),
              ),
              child: child,
            ),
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
            cursorColor: colors.primary,
            selectionColor: colors.primary.withValues(alpha: 0.25),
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
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '$descLen/$communityDescriptionMax',
            style: MeetifyyFonts.interStyle(size: 12, color: colors.textMuted),
          ),
        ),
      ],
    );
  }

  Widget _buildStepIcon(MeetifyyColors colors, String gradientCss) {
    final gradient = parseCssLinearGradient(gradientCss);
    final letter = _nameCtrl.text.trim().isEmpty
        ? '?'
        : _nameCtrl.text.trim().characters.first.toUpperCase();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Set an icon for your community',
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Upload an image or keep the default gradient icon.',
          style: MeetifyyFonts.interStyle(size: 13.6, color: colors.textMuted),
        ),
        const SizedBox(height: 24),
        Center(
          child: Column(
            children: [
              Pressable(
                onTap: () => unawaited(_pickAndCropIcon()),
                semanticLabel: 'Upload community icon',
                child: ClipRRect(
                  borderRadius:
                      BorderRadius.circular(Radii.communityAvatar(150)),
                  child: Container(
                    width: 150,
                    height: 150,
                    decoration: BoxDecoration(
                      gradient: _pickedIcon == null ? gradient : null,
                      color: _pickedIcon == null && gradient == null
                          ? colors.primary
                          : null,
                    ),
                    child: _pickedIcon != null
                        ? Image.memory(
                            _pickedIcon!.bytes,
                            width: 150,
                            height: 150,
                            fit: BoxFit.cover,
                          )
                        : Center(
                            child: Text(
                              letter,
                              style: MeetifyyFonts.interStyle(
                                size: 58,
                                weight: FontWeight.w700,
                                color: const Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Pressable(
                    onTap: () => unawaited(_pickAndCropIcon()),
                    semanticLabel: 'Upload Image',
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MeetifyyIcon(
                            MeetifyyIcons.image,
                            size: 16,
                            color: colors.textMain,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _pickedIcon == null ? 'Upload Image' : 'Change photo',
                            style: MeetifyyFonts.interStyle(
                              size: 13.4,
                              weight: FontWeight.w600,
                              color: colors.textMain,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_pickedIcon != null) ...[
                    const SizedBox(width: 8),
                    Pressable(
                      onTap: () => setState(() {
                        _pickedIcon = null;
                        _cachedPickedIcon = null;
                        _cachedPickedUrl = null;
                      }),
                      semanticLabel: 'Remove photo',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Text(
                          'Remove photo',
                          style: MeetifyyFonts.interStyle(
                            size: 13.4,
                            weight: FontWeight.w600,
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStepPrivacy(MeetifyyColors colors, bool hasVerifiedCollege) {
    final activePrivacy =
        (!hasVerifiedCollege && _privacy == 'campus') ? 'public' : _privacy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Who can join?',
          style: MeetifyyFonts.interStyle(
            size: 19,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Choose privacy settings for your community.',
          style: MeetifyyFonts.interStyle(size: 13.6, color: colors.textMuted),
        ),
        const SizedBox(height: 16),
        _PrivacyOptionCard(
          emoji: '🌐',
          title: 'Public',
          description: 'Anyone can view and join this community.',
          selected: activePrivacy == 'public',
          onTap: () => setState(() => _privacy = 'public'),
        ),
        const SizedBox(height: 10),
        _PrivacyOptionCard(
          emoji: '🔒',
          title: 'Private',
          description: 'Only approved members can view posts and join.',
          selected: activePrivacy == 'private',
          onTap: () => setState(() => _privacy = 'private'),
        ),
        if (hasVerifiedCollege) ...[
          const SizedBox(height: 10),
          _PrivacyOptionCard(
            emoji: '🎓',
            title: 'Campus',
            description:
                'Visible only to students in your college. Appears on the Campus page.',
            selected: activePrivacy == 'campus',
            onTap: () => setState(() => _privacy = 'campus'),
          ),
        ],
      ],
    );
  }
}

class _PrivacyOptionCard extends StatelessWidget {
  const _PrivacyOptionCard({
    required this.emoji,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final String emoji;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: title,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.08)
              : colors.bgWhite,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? colors.primary : colors.borderLight,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 22)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: MeetifyyFonts.interStyle(
                      size: 15,
                      weight: FontWeight.w600,
                      color: colors.textMain,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: MeetifyyFonts.interStyle(
                      size: 12.8,
                      height: 1.35,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? colors.primary : colors.border,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
