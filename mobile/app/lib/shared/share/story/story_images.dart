import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../../core/media/media_image.dart';
import 'story_model.dart';

/// The card's pictures, fetched through the same source chains (and disk
/// cache) the screens use, and decoded no wider than the card needs. A
/// picture that fails is left out; the renderer then draws without it, as
/// the website does.
Future<Map<StoryImage, ui.Image>> loadStoryImages(List<StoryImage> wanted, MediaLoader loader) async {
  final unique = wanted.toSet().toList();
  final loaded = await Future.wait([for (final image in unique) _load(image, loader)]);
  return {
    for (var i = 0; i < unique.length; i++) unique[i]: ?loaded[i],
  };
}

/// The card is 1200 px wide; no picture on it is drawn wider.
const int _maxEdge = 1200;

Future<ui.Image?> _load(StoryImage image, MediaLoader loader) async {
  final sources = switch (image.kind) {
    StoryImageKind.avatar => loader.avatarSources(image.ref, thumbnail: false),
    StoryImageKind.community => loader.communitySources(image.ref),
    StoryImageKind.communityCover => loader.communityCoverSources(image.ref),
    StoryImageKind.post || StoryImageKind.cover || StoryImageKind.preset => loader.signedSources(image.ref),
  };
  if (sources.isEmpty) return null;
  try {
    final bytes = await loader.load(sources);
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final wide = descriptor.width >= descriptor.height;
    final edge = math.max(descriptor.width, descriptor.height);
    final codec = await descriptor.instantiateCodec(
      targetWidth: edge > _maxEdge && wide ? _maxEdge : null,
      targetHeight: edge > _maxEdge && !wide ? _maxEdge : null,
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
