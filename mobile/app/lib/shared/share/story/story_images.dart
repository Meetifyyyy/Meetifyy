import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/media/media_image.dart';
import '../../media/video/video_source_resolver.dart';
import 'story_model.dart';

/// The card's pictures, fetched through the same source chains (and disk
/// cache) the screens use, and decoded no larger than the card draws them. A
/// picture that fails is left out; the renderer then draws without it (an
/// avatar falls back to the default glyph, a video to a plain tile).
///
/// [loader] is only asked for when a picture needs the network: the bundled
/// Meetifyy mark alone never opens the media cache.
Future<Map<StoryImage, ui.Image>> loadStoryImages(List<StoryImage> wanted, MediaLoader Function() loader) async {
  final unique = wanted.toSet().toList();
  final media = unique.any((i) => i.kind != StoryImageKind.asset) ? loader() : null;
  final loaded = await Future.wait([for (final image in unique) _load(image, media)]);
  return {
    for (var i = 0; i < unique.length; i++) unique[i]: ?loaded[i],
  };
}

/// The longest edge each kind is decoded to. The card is 1200 px wide, so a
/// photo never needs more; an avatar is drawn at most ~200 px, so decoding it
/// at card width only cost memory and time.
int _maxEdge(StoryImageKind kind) => switch (kind) {
      StoryImageKind.avatar || StoryImageKind.community || StoryImageKind.asset => 256,
      _ => 1200,
    };

Future<ui.Image?> _load(StoryImage image, MediaLoader? loader) async {
  try {
    final Uint8List bytes;
    if (image.kind == StoryImageKind.asset) {
      bytes = (await rootBundle.load(image.ref)).buffer.asUint8List();
    } else {
      if (loader == null) return null;
      final sources = switch (image.kind) {
        StoryImageKind.avatar => loader.avatarSources(image.ref, thumbnail: false),
        StoryImageKind.community => loader.communitySources(image.ref),
        StoryImageKind.communityCover => loader.communityCoverSources(image.ref),
        StoryImageKind.video => deriveVideoPosterSources(
            loader,
            PostMediaItem(rawSrc: image.ref, type: 'video', poster: image.poster),
          ),
        StoryImageKind.post || StoryImageKind.cover || StoryImageKind.preset => loader.signedSources(image.ref),
        StoryImageKind.asset => const <MediaSource>[],
      };
      if (sources.isEmpty) return null;
      bytes = await loader.load(sources);
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final maxEdge = _maxEdge(image.kind);
    final wide = descriptor.width >= descriptor.height;
    final edge = math.max(descriptor.width, descriptor.height);
    final codec = await descriptor.instantiateCodec(
      targetWidth: edge > maxEdge && wide ? maxEdge : null,
      targetHeight: edge > maxEdge && !wide ? maxEdge : null,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  } on Object {
    return null;
  }
}
