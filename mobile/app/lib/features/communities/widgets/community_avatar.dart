import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';

/// A community's icon at a fixed size (CommunityAvatar.jsx): its picture
/// (CDN thumbnail first), or its initial in white on its colour (the brand
/// blue when it has none), rounded at 28 % of the size.
class CommunityAvatar extends ConsumerWidget {
  const CommunityAvatar({super.key, required this.community, required this.size});

  final CommunitySummary community;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final picture = community.avatar;
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.communitySources(picture);
    final initial = community.name.trim().isEmpty ? '?' : community.name.trim().characters.first.toUpperCase();
    final fallbackGradient = parseCssLinearGradient(community.color);
    final fallback = DecoratedBox(
      decoration: fallbackGradient != null
          ? BoxDecoration(gradient: fallbackGradient)
          : BoxDecoration(color: parseCssColor(community.color) ?? colors.primary),
      child: Center(
        child: Text(
          initial,
          style: MeetifyyFonts.interStyle(size: (size * 0.42).roundToDouble(), weight: FontWeight.w700, height: 1, color: const Color(0xFFFFFFFF)),
          textScaler: TextScaler.noScaling,
        ),
      ),
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.communityAvatar(size)),
        child: SizedBox.square(
          dimension: size,
          child: sources.isEmpty
              ? fallback
              : ColoredBox(
                  color: colors.bgSoft,
                  child: Image(
                    image: MediaImage(ref: picture!, variant: 'community', sources: sources, loader: loader),
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (context, error, stack) => fallback,
                  ),
                ),
        ),
      ),
    );
  }
}

/// `#rgb`, `#rrggbb` or `#rrggbbaa`; anything else is null.
Color? parseCssColor(String? value) {
  if (value == null) return null;
  final hex = value.trim().replaceFirst('#', '');
  if (!RegExp(r'^([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(hex)) return null;
  final full = hex.length == 3 ? hex.split('').map((c) => '$c$c').join() : hex;
  final rgb = int.parse(full.substring(0, 6), radix: 16);
  final alpha = full.length == 8 ? int.parse(full.substring(6), radix: 16) : 0xFF;
  return Color((alpha << 24) | rgb);
}

/// Parses a CSS `linear-gradient(...)` with hex colour stops (such as
/// `linear-gradient(135deg, #cc2b5e, #753a88)`).
LinearGradient? parseCssLinearGradient(String? value) {
  if (value == null || !value.trim().toLowerCase().startsWith('linear-gradient(')) return null;
  final matches = RegExp(r'#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})\b').allMatches(value);
  final stops = [
    for (final m in matches) ?parseCssColor(m.group(0)),
  ];
  if (stops.length < 2) return null;
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: stops,
  );
}
