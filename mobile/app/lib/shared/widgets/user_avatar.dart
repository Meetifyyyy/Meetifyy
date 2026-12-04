import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/media/media_image.dart';
import '../../core/media/media_providers.dart';
import '../../core/network/connectivity.dart';

/// A person's avatar from their stored reference (Avatar.jsx): the platform
/// default and empty values show the default glyph; sizes up to 48 px load the
/// thumbnail first; public folders come straight from the CDN. A picture that
/// failed while offline is tried again when the connection returns.
class UserAvatar extends ConsumerWidget {
  const UserAvatar({
    super.key,
    required this.avatar,
    required this.size,
    this.name,
    this.group = false,
    this.online = false,
    this.loading = false,
    this.thumbnail,
  });

  /// The stored avatar value (`user.avatar` or `group.avatar`).
  final String? avatar;
  final double size;

  /// Spoken as the picture's label.
  final String? name;
  final bool group;
  final bool online;
  final bool loading;

  /// Forces the thumbnail choice; by default sizes ≤ 48 use it.
  final bool? thumbnail;

  /// The picture an avatar of [size] shows, for loading it before it is shown.
  /// Null for no picture.
  static ImageProvider? imageOf(
    BuildContext context,
    MediaLoader loader,
    String avatar, {
    required double size,
    bool? thumbnail,
  }) {
    final thumb = thumbnail ?? size <= 48;
    final sources = loader.avatarSources(avatar, thumbnail: thumb);
    if (sources.isEmpty) return null;
    final cachePx = _bucketedAvatarPx(size, MediaQuery.devicePixelRatioOf(context));
    return ResizeImage.resizeIfNeeded(
      cachePx,
      cachePx,
      MediaImage(ref: avatar, variant: thumb ? 'avatar-thumb' : 'avatar', sources: sources, loader: loader),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ref0 = avatar;
    final image = ref0 == null
        ? null
        : imageOf(context, ref.watch(mediaLoaderProvider), ref0, size: size, thumbnail: thumbnail);
    // A new key on reconnecting re-resolves the picture (a failed load is not
    // cached), as Avatar.jsx retries when the network comes back.
    final reconnects = ref.watch(reconnectEpochProvider);
    return MeetifyyAvatar(
      key: ValueKey(reconnects),
      size: size,
      image: image,
      group: group,
      online: online,
      loading: loading,
      semanticLabel: name,
    );
  }
}

int _bucketedAvatarPx(double logicalSize, double dpr) {
  final px = (logicalSize * dpr).round();
  if (px <= 128) return 128;
  if (px <= 256) return 256;
  return 512;
}
