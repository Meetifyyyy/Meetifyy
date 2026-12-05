import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../shared/covers/activity_covers.dart';
import '../../../shared/media/media_cropper.dart';
import '../../../core/network/offline_guard.dart';

sealed class CoverSelectionResult {
  const CoverSelectionResult();
}

final class PresetCoverSelection extends CoverSelectionResult {
  const PresetCoverSelection(this.url);
  final String url;
}

final class UploadedCoverSelection extends CoverSelectionResult {
  const UploadedCoverSelection({
    required this.bytes,
    required this.filename,
    required this.contentType,
  });

  final Uint8List bytes;
  final String filename;
  final String contentType;
}

/// Pre-parsed public R2 thumbnail/poster URIs so scrolling allocates zero URIs
/// or source lists.
final List<Uri> _presetImagePreviewUris = List<Uri>.unmodifiable(
  presetActivityImages.map((m) => Uri.parse(m.previewUrl)),
);
final List<Uri> _presetGifPreviewUris = List<Uri>.unmodifiable(
  presetActivityGifs.map((m) => Uri.parse(m.previewUrl)),
);

const Widget _gifBadge = Positioned(
  left: 6,
  bottom: 6,
  child: DecoratedBox(
    decoration: BoxDecoration(
      color: Color.fromRGBO(0, 0, 0, 0.65),
      borderRadius: BorderRadius.all(Radius.circular(6)),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        'GIF',
        style: TextStyle(
          fontFamily: MeetifyyFonts.inter,
          package: MeetifyyFonts.package,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: Color(0xFFFFFFFF),
        ),
      ),
    ),
  ),
);

/// Cover picker sheet (`ImageSearchModal.jsx`): 36 R2 preset images, 46 preset
/// GIFs (rendered with static WebP poster previews via bounded-concurrency
/// [TransientMediaImage]), and custom upload via 1:1 [showMediaCropper].
Future<CoverSelectionResult?> showActivityCoverPickerSheet({
  required BuildContext context,
}) {
  return showDragSheet<CoverSelectionResult>(
    context: context,
    semanticLabel: 'Choose cover image',
    scrollable: false,
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 0),
      bottomPadding: 16,
    ),
    builder: (ctx) => const _CoverPickerBody(),
  );
}

class _CoverPickerBody extends ConsumerStatefulWidget {
  const _CoverPickerBody();

  @override
  ConsumerState<_CoverPickerBody> createState() => _CoverPickerBodyState();
}

class _CoverPickerBodyState extends ConsumerState<_CoverPickerBody> {
  bool _showGifs = false;
  bool _picking = false;
  MediaCancelGroup _cancelGroup = MediaCancelGroup();

  @override
  void dispose() {
    _cancelGroup.cancel('sheet closed');
    super.dispose();
  }

  void _setShowGifs(bool next) {
    if (_showGifs == next) return;
    _cancelGroup.cancel('tab switched');
    _cancelGroup = MediaCancelGroup();
    setState(() => _showGifs = next);
  }

  Future<void> _pickUpload() async {
    if (_picking) return;
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    setState(() => _picking = true);
    try {
      final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
      if (picked == null || !mounted) return;
      if (picked.bytes.length > maxCoveredImageBytes) {
        ref.read(toastsProvider).error('Image is too large (max 10 MB).');
        return;
      }
      final isGif = picked.contentType.toLowerCase().contains('gif') ||
          picked.filename.toLowerCase().endsWith('.gif');
      if (isGif) {
        DragSheet.of(context).close(
          UploadedCoverSelection(
            bytes: picked.bytes,
            filename: picked.filename,
            contentType: 'image/gif',
          ),
        );
        return;
      }
      final cropped = await showMediaCropper(
        context: context,
        imageBytes: picked.bytes,
        aspect: 1.0,
        cropShape: CropShape.rect,
        maxOutputEdge: 1280,
      );
      if (cropped == null || !mounted) return;
      DragSheet.of(context).close(
        UploadedCoverSelection(
          bytes: cropped.bytes,
          filename: cropped.filename,
          contentType: cropped.contentType,
        ),
      );
    } on Object {
      if (mounted) {
        ref.read(toastsProvider).error("Couldn't open photo picker.");
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final screen = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final tileLogical = ((screen.width - 32 - 20) / 3).clamp(72.0, 140.0);
    final thumbPx = (tileLogical * dpr).round().clamp(160, 260);
    final items = _showGifs ? presetActivityGifs : presetActivityImages;
    final previewUris =
        _showGifs ? _presetGifPreviewUris : _presetImagePreviewUris;
    final cancelGroup = _cancelGroup;

    return SizedBox(
      height: screen.height * 0.62,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TabPill(
                        label: 'Images',
                        selected: !_showGifs,
                        onTap: () => _setShowGifs(false),
                      ),
                      const SizedBox(width: 8),
                      _TabPill(
                        label: 'GIFs',
                        selected: _showGifs,
                        onTap: () => _setShowGifs(true),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Pressable(
                onTap: _picking ? null : _pickUpload,
                semanticLabel: 'Upload Image',
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MeetifyyIcon(
                        MeetifyyIcons.upload,
                        size: 14,
                        color: Color(0xFFFFFFFF),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _picking ? 'Opening…' : 'Upload',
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
          const SizedBox(height: 12),
          Expanded(
            child: GridView.builder(
              key: ValueKey<bool>(_showGifs),
              padding: const EdgeInsets.only(bottom: 12),
              addAutomaticKeepAlives: false,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return _CoverGridTile(
                  key: ValueKey<String>(item.id),
                  item: item,
                  previewUri: previewUris[index],
                  thumbPx: thumbPx,
                  placeholderColor: colors.bgSoft,
                  loader: loader,
                  cancelGroup: cancelGroup,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverGridTile extends StatelessWidget {
  const _CoverGridTile({
    super.key,
    required this.item,
    required this.previewUri,
    required this.thumbPx,
    required this.placeholderColor,
    required this.loader,
    required this.cancelGroup,
  });

  final ActivityPresetMedia item;
  final Uri previewUri;
  final int thumbPx;
  final Color placeholderColor;
  final MediaLoader loader;
  final MediaCancelGroup cancelGroup;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: () => DragSheet.of(context).close(PresetCoverSelection(item.url)),
      pressedScale: 0.96,
      semanticLabel: item.title,
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: placeholderColor),
            Image(
              image: TransientMediaImage(
                url: previewUri,
                pixelSize: thumbPx,
                loader: loader,
                cancelGroup: cancelGroup,
              ),
              fit: BoxFit.cover,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
            if (item.isGif) _gifBadge,
          ],
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? colors.textMain : colors.bgSoft,
          borderRadius: BorderRadius.circular(999),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: 13,
            weight: FontWeight.w600,
            color: selected ? colors.bgWhite : colors.textMuted,
          ),
        ),
      ),
    );
  }
}
