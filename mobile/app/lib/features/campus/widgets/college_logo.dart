import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';

/// Squircle college crest image with clean monogram fallback (`CollegeLogo.jsx`).
class CollegeLogo extends ConsumerWidget {
  const CollegeLogo({
    super.key,
    required this.name,
    this.logoUrl,
    this.size = 40,
    this.radius,
  });

  final String name;
  final String? logoUrl;
  final double size;
  final double? radius;

  String _initials(String raw) {
    final words = raw
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return 'C';
    if (words.length == 1) {
      return words.first.characters.take(2).toString().toUpperCase();
    }
    return '${words[0].characters.first}${words[1].characters.first}'
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final resolvedRadius = radius ?? (size * 0.28);
    final loader = ref.watch(mediaLoaderProvider);
    final ref0 = logoUrl?.trim();
    final sources = (ref0 == null || ref0.isEmpty)
        ? const <MediaSource>[]
        : loader.avatarSources(ref0, thumbnail: false);

    final fallback = Container(
      width: size,
      height: size,
      color: colors.isDark
          ? const Color.fromRGBO(255, 255, 255, 0.08)
          : colors.bgSoft,
      alignment: Alignment.center,
      child: Text(
        _initials(name),
        style: MeetifyyFonts.interStyle(
          size: size * 0.3,
          weight: FontWeight.w700,
          color: colors.textLight,
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(resolvedRadius),
      child: SizedBox.square(
        dimension: size,
        child: sources.isEmpty
            ? fallback
            : Image(
                image: MediaImage(
                  ref: ref0!,
                  variant: 'college-logo',
                  sources: sources,
                  loader: loader,
                ),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
