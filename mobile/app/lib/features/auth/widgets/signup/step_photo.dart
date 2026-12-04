import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../core/feedback/toasts.dart';
import '../../../../core/media/image_upload.dart';
import '../../../../core/media/media_image.dart';
import '../../../../core/network/api_provider.dart';
import '../../../../shared/media/media_cropper.dart';
import '../../../../shared/users/dicebear.dart';
import '../../../../shared/widgets/user_avatar.dart';
import '../../application/signup_controller.dart';
import '../../sheets/avatar_picker_sheet.dart';
import '../auth_button.dart';
import '../auth_palette.dart';
import '../auth_parts.dart';
import 'signup_mascot_companion.dart';

/// Step 6 — optional profile photo (`Step6Photo.jsx`).
class StepPhoto extends ConsumerStatefulWidget {
  const StepPhoto({
    super.key,
    required this.avatarSourceKey,
    required this.presets,
    required this.onFinish,
    this.actionKey,
    this.onMascotCue,
  });

  final GlobalKey avatarSourceKey;

  /// The characters on offer, chosen before this step opens ([preload]).
  final List<DicebearAvatar> presets;
  final ValueChanged<String> onFinish;
  final Key? actionKey;
  final ValueChanged<SignupMascotCue>? onMascotCue;

  static double _presetSize(double width) => width <= 360 ? 42 : (width <= 440 ? 46 : 50);

  /// Loads [presets] while the step before is on screen.
  static void preload(BuildContext context, MediaLoader loader, List<DicebearAvatar> presets) {
    final size = _presetSize(MediaQuery.sizeOf(context).width) - 4;
    for (final preset in presets) {
      final image = UserAvatar.imageOf(
        context,
        loader,
        MediaRefs.normalizeDicebear(preset.url),
        size: size,
        thumbnail: false,
      );
      // One that fails is tried again when the step shows it.
      if (image != null) unawaited(precacheImage(image, context, onError: (_, _) {}));
    }
  }

  @override
  ConsumerState<StepPhoto> createState() => _StepPhotoState();
}

class _StepPhotoState extends ConsumerState<StepPhoto> {
  List<DicebearAvatar> get _quickAvatars => widget.presets;
  bool _uploading = false;

  SignupMascotCue _computeMascotCue(String avatar) {
    if (_uploading) {
      return const SignupMascotCue(
        id: 'step6_uploading',
        message: 'Uploading your photo...',
        expression: MascotExpression.inviting,
        gaze: Offset(0.24, 0.34),
        bodyTiltDeg: -2.6,
        bodyYaw: 0.12,
      );
    }
    if (avatar.isNotEmpty) {
      return const SignupMascotCue(
        id: 'step6_selected',
        message: "Looking good! Tap Finish when you're ready.",
        expression: MascotExpression.warm,
        gaze: Offset(0.28, 0.28),
        bodyTiltDeg: 3.8,
        bodyYaw: 0.16,
        reaction: SignupMascotReaction.winkAndHop,
      );
    }
    return const SignupMascotCue(
      id: 'step6_intro',
      message: 'Verified! Add a photo or pick a character.',
      expression: MascotExpression.playful,
      gaze: Offset(0.24, 0.36),
      bodyTiltDeg: 3.2,
      bodyYaw: 0.14,
      reaction: SignupMascotReaction.celebrate,
    );
  }

  void _selectAvatar(String url) {
    ref.read(signupControllerProvider.notifier).updateDraft((d) => d.copyWith(avatar: url));
  }

  Future<void> _handleUpload() async {
    if (_uploading) return;
    final toasts = ref.read(toastsProvider);
    try {
      final pick = ref.read(imagePickerProvider);
      final picked = await pick(ImageSource.gallery);
      if (picked == null || !mounted) return;

      final cropped = await showMediaCropper(
        context: context,
        imageBytes: picked.bytes,
        aspect: 1.0,
        cropShape: CropShape.round,
        maxOutputEdge: 512,
        onError: toasts.error,
      );
      if (cropped == null || !mounted) return;

      setState(() => _uploading = true);
      final uploaded = await uploadProcessedImage(
        mediaApi: ref.read(apiProvider).media,
        bytes: cropped.bytes,
        filename: cropped.filename,
        folder: 'avatars',
        maxEdge: 512,
        thumbEdge: 160,
      );
      if (!mounted) return;
      _selectAvatar(uploaded.media.publicUrl);
    } on ImageUploadException catch (error) {
      toasts.error(error.message);
    } catch (_) {
      toasts.error('Upload failed');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _openPicker(String currentAvatar) async {
    final chosen = await showAvatarPickerSheet(
      context: context,
      selectedUrl: currentAvatar,
      onUpload: () => unawaited(_handleUpload()),
    );
    if (chosen != null && chosen.isNotEmpty && mounted) {
      _selectAvatar(chosen);
    }
  }

  List<DicebearAvatar> _visiblePresets(double width, String currentAvatar) {
    final maxCount = width <= 360 ? 3 : (width <= 440 ? 4 : 5);
    if (maxCount >= _quickAvatars.length) return _quickAvatars;

    final visible = _quickAvatars.take(maxCount).toList();
    final selectedHiddenIdx = _quickAvatars.indexWhere(
      (item) =>
          (item.url == currentAvatar || MediaRefs.normalizeDicebear(item.url) == currentAvatar) &&
          _quickAvatars.indexOf(item) >= maxCount,
    );
    if (selectedHiddenIdx >= 0) {
      visible[maxCount - 1] = _quickAvatars[selectedHiddenIdx];
    }
    return visible;
  }

  @override
  Widget build(BuildContext context) {
    final (avatar, finishing) = ref.watch(
      signupControllerProvider.select((s) => (s.draft.avatar, s.finishing)),
    );
    final colors = context.colors;
    final palette = AuthPalette.of(colors);
    final processed = avatar.isEmpty ? '' : MediaRefs.normalizeDicebear(avatar);
    final width = MediaQuery.sizeOf(context).width;
    final isNarrow360 = width <= 360;
    final isCompact440 = width <= 440;
    final presetSize = StepPhoto._presetSize(width);
    final presetGap = isNarrow360 ? 6.4 : (isCompact440 ? 8.0 : 10.4);
    final visiblePresets = _visiblePresets(width, processed);
    widget.onMascotCue?.call(_computeMascotCue(avatar));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthHeading(
          title: 'Add a profile photo',
          subtitle: 'Optional. A face or a character helps people recognise you.',
        ),
        Column(
          children: [
            SizedBox(
              width: 132,
              height: 132,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    key: widget.avatarSourceKey,
                    width: 132,
                    height: 132,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.bgAlt,
                      border: Border.all(color: colors.bgWhite, width: 3.5),
                      boxShadow: [
                        BoxShadow(color: colors.border, spreadRadius: 1.5),
                        cssShadow(0, 10, 25, const Color(0xFF0F172A).withValues(alpha: 0.14), spread: -6),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    child: _uploading
                        ? MeetifyySpinner(size: 32, color: palette.muted)
                        : UserAvatar(
                            avatar: processed.isEmpty ? null : processed,
                            size: 125,
                            thumbnail: false,
                          ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Semantics(
                      button: true,
                      label: 'Upload a profile picture',
                      child: Pressable(
                        onTap: (_uploading || finishing) ? null : () => unawaited(_handleUpload()),
                        enabled: !_uploading && !finishing,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AuthPalette.brand,
                            border: Border.all(color: colors.bgWhite, width: 3),
                            boxShadow: [
                              cssShadow(0, 4, 14, AuthPalette.brand.withValues(alpha: 0.4)),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: const MeetifyyIcon(
                            MeetifyyIcons.upload,
                            size: 17,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'OR CHOOSE A PRESET CHARACTER',
              style: MeetifyyFonts.interStyle(
                size: 12.48,
                weight: TypeScale.medium,
                letterSpacingEm: 0.02,
                color: colors.textLight,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12.8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < visiblePresets.length; i++) ...[
                  if (i > 0) SizedBox(width: presetGap),
                  _QuickPresetButton(
                    avatar: visiblePresets[i],
                    size: presetSize,
                    selected: avatar == visiblePresets[i].url ||
                        processed == MediaRefs.normalizeDicebear(visiblePresets[i].url),
                    colors: colors,
                    onTap: () => _selectAvatar(visiblePresets[i].url),
                  ),
                ],
                SizedBox(width: presetGap),
                Semantics(
                  button: true,
                  label: 'Choose more avatars',
                  child: Pressable(
                    onTap: (_uploading || finishing) ? null : () => unawaited(_openPicker(avatar)),
                    enabled: !_uploading && !finishing,
                    child: CustomPaint(
                      painter: _DashedCirclePainter(color: colors.border),
                      child: Container(
                        width: presetSize,
                        height: presetSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.bgWhite.withValues(alpha: 0.001),
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(MeetifyyIcons.plus, size: 20, color: palette.muted),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: AuthButton(
                key: widget.actionKey,
                label: 'Finish',
                loading: _uploading,
                loadingLabel: 'Uploading...',
                icon: MeetifyyIcons.arrowRight,
                onPressed: (avatar.isEmpty || _uploading || finishing)
                    ? null
                    : () => widget.onFinish(avatar),
              ),
            ),
            const SizedBox(height: 10),
            Pressable(
              onTap: (_uploading || finishing) ? null : () => widget.onFinish(''),
              enabled: !_uploading && !finishing,
              pressedScale: 1,
              pressedOpacity: 0.7,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text(
                  'Skip for now',
                  style: MeetifyyFonts.interStyle(
                    size: 14.4,
                    weight: TypeScale.medium,
                    color: palette.muted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _QuickPresetButton extends StatelessWidget {
  const _QuickPresetButton({
    required this.avatar,
    required this.size,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final DicebearAvatar avatar;
  final double size;
  final bool selected;
  final MeetifyyColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Choose ${avatar.styleLabel} avatar',
      child: Pressable(
        onTap: onTap,
        child: AnimatedScale(
          scale: selected ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 180),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _parseHexColor(avatar.backgroundColor, colors.bgAlt),
              border: Border.all(
                color: selected ? AuthPalette.brand : colors.border,
                width: 2,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: AuthPalette.brand.withValues(alpha: 0.18),
                        spreadRadius: 3,
                      ),
                    ]
                  : const [],
            ),
            clipBehavior: Clip.antiAlias,
            child: UserAvatar(
              avatar: MediaRefs.normalizeDicebear(avatar.url),
              size: size - 4,
              thumbnail: false,
            ),
          ),
        ),
      ),
    );
  }
}

Color _parseHexColor(String hex, Color fallback) {
  final cleaned = hex.trim().replaceFirst('#', '');
  if (cleaned.length != 6) return fallback;
  final rgb = int.tryParse(cleaned, radix: 16);
  return rgb == null ? fallback : Color(0xFF000000 | rgb);
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (size.shortestSide / 2) - 1;
    final center = Offset(size.width / 2, size.height / 2);
    const dashCount = 14;
    const step = (2 * 3.1415926535) / dashCount;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(rect, i * step, step * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedCirclePainter oldDelegate) => oldDelegate.color != color;
}
