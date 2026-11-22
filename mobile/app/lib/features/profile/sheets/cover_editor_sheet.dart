import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../shared/covers/profile_covers.dart';
import '../../../shared/media/media_cropper.dart';
import '../../../shared/widgets/user_avatar.dart';

/// Result returned when the user saves a cover design or uploads a cropped photo.
sealed class CoverEditorResult {
  const CoverEditorResult();
}

final class CoverCssResult extends CoverEditorResult {
  const CoverCssResult(this.css);
  final String css;
}

final class CoverPhotoResult extends CoverEditorResult {
  const CoverPhotoResult(this.image);
  final PickedImage image;
}

/// Opens the Edit Cover bottom sheet (`CoverEditorSheet.jsx` + `.module.css`):
/// - Live 3:1 miniature preview with the user's avatar overlapping its lower-left.
/// - 2-column Patterns (8) and Gradients (6) tile grids.
/// - Pinned 50/50 footer with Upload (opens picker → 3:1 `MediaCropper`) and Save.
Future<CoverEditorResult?> showCoverEditorSheet({
  required BuildContext context,
  String? currentCover,
  String? avatar,
  required String name,
  double? uploadProgress,
}) {
  return showDragSheet<CoverEditorResult>(
    context: context,
    scrollable: false,
    handle: false,
    semanticLabel: 'Edit cover',
    style: const DragSheetStyle(
      padding: EdgeInsets.zero,
      bottomPadding: 0,
      dialogWidth: 540,
      dialogPadding: EdgeInsets.zero,
    ),
    builder: (sheetContext) => _CoverEditorBody(
      initialCover: currentCover,
      avatar: avatar,
      name: name,
      uploadProgress: uploadProgress,
    ),
  );
}

class _CoverEditorBody extends ConsumerStatefulWidget {
  const _CoverEditorBody({
    this.initialCover,
    this.avatar,
    required this.name,
    this.uploadProgress,
  });

  final String? initialCover;
  final String? avatar;
  final String name;
  final double? uploadProgress;

  @override
  ConsumerState<_CoverEditorBody> createState() => _CoverEditorBodyState();
}

class _CoverEditorBodyState extends ConsumerState<_CoverEditorBody> {
  late String? _draft = widget.initialCover;
  bool _picking = false;

  bool get _dirty =>
      _draft != null &&
      _draft!.isNotEmpty &&
      _draft != widget.initialCover;

  Future<void> _pickAndCropPhoto() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
      if (picked == null || !mounted) return;
      final cropped = await showMediaCropper(
        context: context,
        imageBytes: picked.bytes,
        aspect: 3.0,
        cropShape: CropShape.rect,
        maxOutputEdge: 1920,
        onError: (msg) => ref.read(toastsProvider).error(msg),
      );
      if (cropped == null || !mounted) return;
      DragSheet.of(context).close(CoverPhotoResult(cropped));
    } on ImageUploadException catch (e) {
      if (mounted) ref.read(toastsProvider).error(e.message);
    } on Object {
      if (mounted) {
        ref.read(toastsProvider).error('Could not open image picker.');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _save() {
    if (!_dirty) return;
    DragSheet.of(context).close(CoverCssResult(_draft!));
  }

  Widget _buildGrid(List<CoverDesign> designs) {
    return GridView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 16 / 7,
      ),
      itemCount: designs.length,
      itemBuilder: (context, index) {
        final design = designs[index];
        final selected = isSameCover(_draft, design);
        return _CoverTile(
          key: ValueKey(design.id),
          design: design,
          selected: selected,
          onTap: () => setState(() => _draft = design.css),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = MediaQuery.sizeOf(context);
    final screenH = size.height;
    final isWide = size.width >= LayoutTokens.compactMaxWidth;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final maxH = (screenH - viewPadding.top - 16).clamp(320.0, screenH * 0.88);
    final uploading = widget.uploadProgress != null || _picking;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Draggable handle pill + centered title header
          DragSheetHandle(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isWide)
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 8),
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.sheetHandle,
                          borderRadius: const BorderRadius.all(Radius.circular(2)),
                        ),
                        child: const SizedBox(width: 40, height: 4),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, isWide ? 16 : 2, 16, 12),
                  child: Text(
                    'Edit cover',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(
                      size: 16.5,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Scrollable preview + Patterns & Gradients grids
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Miniature profile preview
                  Padding(
                    padding: const EdgeInsets.only(bottom: 30),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: AspectRatio(
                            aspectRatio: 3 / 1,
                            child: CoverImage(cover: _draft),
                          ),
                        ),
                        Positioned(
                          left: 16,
                          bottom: -26,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: UserAvatar(
                                avatar: widget.avatar,
                                size: 52,
                                name: widget.name,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(
                      'Patterns',
                      style: MeetifyyFonts.interStyle(
                        size: 13.5,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  _buildGrid(coverPatterns),

                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    child: Text(
                      'Gradients',
                      style: MeetifyyFonts.interStyle(
                        size: 13.5,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  _buildGrid(coverGradients),
                ],
              ),
            ),
          ),

          // Pinned 50/50 glass pill footer: Upload & Save
          // (`DragSheet` already supplies the bottom navigation-bar safe inset.)
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgWhite,
              border: Border(top: BorderSide(color: colors.borderLight)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Pressable(
                      enabled: !uploading,
                      onTap: () => unawaited(_pickAndCropPhoto()),
                      semanticLabel: 'Upload cover photo',
                      child: Opacity(
                        opacity: uploading ? 0.65 : 1.0,
                        child: GlassSurface(
                          shape: GlassShape.pill,
                          tone: GlassTone.neutral,
                          child: SizedBox(
                            height: 46,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                MeetifyyIcon(
                                  MeetifyyIcons.upload,
                                  size: 17,
                                  color: colors.textMain,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  widget.uploadProgress != null
                                      ? 'Uploading… ${(widget.uploadProgress! * 100).round()}%'
                                      : 'Upload',
                                  style: MeetifyyFonts.interStyle(
                                    size: 15,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Pressable(
                      enabled: _dirty,
                      onTap: _save,
                      semanticLabel: 'Save cover',
                      child: Opacity(
                        opacity: _dirty ? 1.0 : 0.45,
                        child: GlassSurface(
                          shape: GlassShape.pill,
                          tone: GlassTone.primary,
                          child: SizedBox(
                            height: 46,
                            child: Center(
                              child: Text(
                                'Save',
                                style: MeetifyyFonts.interStyle(
                                  size: 15,
                                  weight: FontWeight.w700,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverTile extends StatelessWidget {
  const _CoverTile({
    super.key,
    required this.design,
    required this.selected,
    required this.onTap,
  });

  final CoverDesign design;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: design.label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: EdgeInsets.all(selected ? 2.5 : 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(selected ? 14 : 12),
          border: selected
              ? Border.all(color: colors.primary, width: 2.2)
              : Border.all(
                  color: colors.isDark
                      ? const Color.fromRGBO(255, 255, 255, 0.08)
                      : const Color.fromRGBO(0, 0, 0, 0.06),
                ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(selected ? 10 : 11),
          child: CoverImage(cover: design.css),
        ),
      ),
    );
  }
}
