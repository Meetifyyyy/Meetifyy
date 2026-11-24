import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../domain/community_meta.dart';
import 'community_avatar.dart';

const Duration _coverTimeout = Duration(seconds: 8);
final Set<String> _drawnCoverKeys = <String>{};

/// One community card in a list (`CommunityRow.jsx` + `CommunityRow.module.css`).
///
/// Fixed `85.2 px` height (`64 px` icon + `1 px` border per side + `9.6 px`
/// top/bottom padding) with `22 px` (`Radii.communityCard`) corners.
class CommunityRow extends ConsumerStatefulWidget {
  const CommunityRow({
    super.key,
    required this.community,
    this.showMembership = true,
    this.onTap,
  });

  final CommunitySummary community;
  final bool showMembership;
  final VoidCallback? onTap;

  @override
  ConsumerState<CommunityRow> createState() => _CommunityRowState();
}

class _CommunityRowState extends ConsumerState<CommunityRow> {
  Timer? _timeoutTimer;
  bool _coverFailed = false;
  bool _coverReady = false;
  String? _lastCoverKey;

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    super.dispose();
  }

  void _syncCoverKey(String key) {
    if (_lastCoverKey == key) return;
    _lastCoverKey = key;
    _timeoutTimer?.cancel();
    _coverFailed = false;
    _coverReady = key.isNotEmpty && _drawnCoverKeys.contains(key);
    if (key.isNotEmpty && !_coverReady) {
      _timeoutTimer = Timer(_coverTimeout, () {
        if (!mounted || _coverReady) return;
        setState(() => _coverFailed = true);
      });
    }
  }

  void _markReady(String coverKey) {
    _timeoutTimer?.cancel();
    if (coverKey.isNotEmpty) _drawnCoverKeys.add(coverKey);
    if (!mounted || _coverReady) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_coverReady) {
        setState(() => _coverReady = true);
      }
    });
  }

  void _markFailed() {
    _timeoutTimer?.cancel();
    if (!mounted || _coverFailed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_coverFailed) {
        setState(() => _coverFailed = true);
      }
    });
  }

  String? _roleLabel(CommunitySummary c) {
    if (!widget.showMembership) return null;
    return switch (c.userRole?.toUpperCase()) {
      'OWNER' => 'Owner',
      'MODERATOR' => 'Moderator',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final community = widget.community;
    final loader = ref.watch(mediaLoaderProvider);
    final coverSources = loader.communityCoverSources(community.coverImage);
    final coverKey = coverSources.join('|');
    _syncCoverKey(coverKey);

    final hasCover = coverSources.isNotEmpty && !_coverFailed;
    final isPending = hasCover && !_coverReady;
    final tile = tileColors(community.color);
    final role = _roleLabel(community);
    final rawDesc = community.description;
    final desc = (rawDesc != null &&
            rawDesc.trim().isNotEmpty &&
            rawDesc.trim() != community.name.trim())
        ? toSummaryText(rawDesc)
        : '';

    final inkColor = hasCover ? const Color(0xFFFFFFFF) : colors.textMain;
    final subColor = hasCover
        ? const Color.fromRGBO(255, 255, 255, 0.88)
        : colors.textMuted;

    final avatarBorderColor = hasCover
        ? const Color.fromRGBO(255, 255, 255, 0.50)
        : colors.border;

    final avatarUrl = community.avatar;
    final avatarSources = loader.communitySources(avatarUrl);
    final cardRadius = BorderRadius.circular(Radii.communityCard);
    final avatarRadius = BorderRadius.circular(Radii.communityAvatar(64) + 1);

    final Widget coverStack = hasCover
        ? RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 1.5,
                sigmaY: 1.5,
                tileMode: TileMode.clamp,
              ),
              child: Image(
                image: ResizeImage.resizeIfNeeded(
                  200,
                  null,
                  MediaImage(
                    ref: community.coverImage!,
                    variant: 'communityCover',
                    sources: coverSources,
                    loader: loader,
                  ),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                frameBuilder: (context, child, frame, wasSync) {
                  if (frame != null || wasSync) {
                    _markReady(coverKey);
                    return child;
                  }
                  return ColoredBox(color: tile.ground);
                },
                errorBuilder: (context, error, stack) {
                  _markFailed();
                  return const SizedBox.shrink();
                },
              ),
            ),
          )
        : const SizedBox.shrink();

    final Widget avatarWidget = hasCover
        ? _CoverAwareAvatar(
            community: community,
            size: 64,
            sources: avatarSources,
            loader: loader,
            accentColor: tile.accent,
            fallbackColor: colors.bgSoft,
          )
        : CommunityAvatar(community: community, size: 64);

    return Pressable(
      enabled: !isPending,
      onTap: widget.onTap ??
          () => unawaited(
                context.openPage<void>(
                  Routes.community(community.id),
                  effect: PageEffect.centre,
                ),
              ),
      semanticLabel: community.name,
      child: ClipRRect(
        borderRadius: cardRadius,
        child: Container(
          height: 85.2,
          decoration: BoxDecoration(
            gradient: !isPending && hasCover ? tile.gradient : null,
            color: isPending
                ? colors.bgSoft
                : (hasCover ? tile.ground : colors.bgWhite),
            borderRadius: cardRadius,
            border: hasCover || isPending
                ? null
                : Border.all(color: colors.border, width: 0.5),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasCover) ...[
                Positioned.fill(child: IgnorePointer(child: coverStack)),
                if (!isPending)
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.42)),
                    ),
                  ),
              ],
              if (!isPending)
                Padding(
                  padding: const EdgeInsets.all(9.6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: avatarRadius,
                          border: Border.all(
                            color: avatarBorderColor,
                            width: 1,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            Radii.communityAvatar(64),
                          ),
                          child: avatarWidget,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ClipRect(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                community.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 15.2,
                                  weight: FontWeight.w600,
                                  height: 1.15,
                                  letterSpacingEm: -0.01,
                                  color: inkColor,
                                ),
                              ),
                              Text(
                                role == null
                                    ? formatMemberCount(community.memberCount)
                                    : '${formatMemberCount(community.memberCount)} · $role',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 10.9,
                                  weight: FontWeight.w500,
                                  height: 1.3,
                                  color: subColor,
                                ),
                              ),
                              if (desc.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    desc,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeetifyyFonts.interStyle(
                                      size: 11.2,
                                      height: 1.25,
                                      color: subColor,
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
            ],
          ),
        ),
      ),
    );
  }
}

class _CoverAwareAvatar extends StatelessWidget {
  const _CoverAwareAvatar({
    required this.community,
    required this.size,
    required this.sources,
    required this.loader,
    required this.accentColor,
    required this.fallbackColor,
  });

  final CommunitySummary community;
  final double size;
  final List<MediaSource> sources;
  final MediaLoader loader;
  final Color accentColor;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    final invertedFallback = _CoverLetterAvatar(
      name: community.name,
      size: size,
      accentColor: accentColor,
    );
    if (sources.isEmpty) return invertedFallback;
    return SizedBox.square(
      dimension: size,
      child: ColoredBox(
        color: fallbackColor,
        child: Image(
          image: MediaImage(
            ref: community.avatar!,
            variant: 'community',
            sources: sources,
            loader: loader,
          ),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => invertedFallback,
        ),
      ),
    );
  }
}

class _CoverLetterAvatar extends StatelessWidget {
  const _CoverLetterAvatar({
    required this.name,
    required this.size,
    required this.accentColor,
  });

  final String name;
  final double size;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final initial =
        name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(Radii.communityAvatar(size)),
      ),
      child: Center(
        child: Text(
          initial,
          textScaler: TextScaler.noScaling,
          style: MeetifyyFonts.interStyle(
            size: (size * 0.42).roundToDouble(),
            weight: FontWeight.w700,
            height: 1,
            color: accentColor,
          ),
        ),
      ),
    );
  }
}
