import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/media/media_image.dart';
import '../../core/media/media_providers.dart';

const List<String> _defaultActivityCovers = [
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-1.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-2.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-3.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-4.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-5.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-6.webp',
];

String defaultActivityCoverUrl(String seed) {
  var hash = 0;
  for (var i = 0; i < seed.length; i++) {
    hash = ((hash << 5) - hash + seed.codeUnitAt(i)).toSigned(32);
  }
  return _defaultActivityCovers[hash.abs() % _defaultActivityCovers.length];
}

Color? parseCssColor(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('#')) {
    final hex = s.substring(1);
    if (hex.length == 6) {
      final value = int.tryParse(hex, radix: 16);
      if (value != null) return Color(0xFF000000 | value);
    } else if (hex.length == 8) {
      final argbHex = '${hex.substring(6, 8)}${hex.substring(0, 6)}';
      final value = int.tryParse(argbHex, radix: 16);
      if (value != null) return Color(value);
    } else if (hex.length == 3) {
      final r = hex[0] * 2;
      final g = hex[1] * 2;
      final b = hex[2] * 2;
      final value = int.tryParse('$r$g$b', radix: 16);
      if (value != null) return Color(0xFF000000 | value);
    }
  }
  return null;
}

/// Renders an activity cover thumbnail with uploaded [coverImage] priority,
/// solid [coverColor] fallback, deterministic preset cover fallback, and
/// aspect-safe `ResizeImagePolicy.fit` decoding.
class ActivityCoverImage extends ConsumerWidget {
  const ActivityCoverImage({
    super.key,
    required this.seed,
    required this.size,
    required this.borderRadius,
    this.coverImage,
    this.coverColor,
    this.border,
  });

  final String seed;
  final double size;
  final double borderRadius;
  final String? coverImage;
  final String? coverColor;
  final BoxBorder? border;

  Widget _buildImage(
    BuildContext context,
    WidgetRef ref,
    String imageRef, {
    required Widget Function() onError,
  }) {
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.signedSources(imageRef);
    if (sources.isEmpty) return onError();
    final px =
        (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(128, 360);
    return Image(
      image: ResizeImage(
        MediaImage(
          ref: imageRef,
          variant: 'activity-cover',
          sources: sources,
          loader: loader,
        ),
        width: px,
        height: px,
        policy: ResizeImagePolicy.fit,
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => onError(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final solid = parseCssColor(coverColor);
    final rawCover = coverImage?.trim();
    final hasUploadedCover = rawCover != null && rawCover.isNotEmpty;
    final presetCover = defaultActivityCoverUrl(seed);

    Widget fallbackBox() => ColoredBox(color: solid ?? colors.bgSoft);

    Widget content;
    if (hasUploadedCover) {
      content = _buildImage(
        context,
        ref,
        rawCover,
        onError: () => solid != null
            ? ColoredBox(color: solid)
            : _buildImage(context, ref, presetCover, onError: fallbackBox),
      );
    } else if (solid != null) {
      content = ColoredBox(color: solid);
    } else {
      content = _buildImage(context, ref, presetCover, onError: fallbackBox);
    }

    return Container(
      width: size,
      height: size,
      foregroundDecoration: border != null
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              border: border,
            )
          : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: content,
      ),
    );
  }
}
