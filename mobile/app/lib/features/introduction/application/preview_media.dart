import 'package:flutter/services.dart';

import '../../../core/media/media_image.dart';

const String introductionAssets = 'assets/images/introduction/';

/// Loads the previews' pictures from the app itself, so the real widgets that
/// draw them need no network.
class PreviewMediaLoader extends MediaLoader {
  PreviewMediaLoader(MediaLoader app)
      : super(
          signer: app.signer,
          fetcher: app.fetcher,
          apiBase: app.apiBase,
          publicBase: app.publicBase,
          cache: app.cache,
        );

  List<MediaSource> _bundled(String? ref) =>
      ref == null ? const [] : [MediaSource(cacheKey: ref, url: () async => null)];

  @override
  List<MediaSource> avatarSources(String? ref, {required bool thumbnail}) => _bundled(ref);

  @override
  List<MediaSource> communitySources(String? ref) => _bundled(ref);

  @override
  List<MediaSource> signedSources(String? ref) => _bundled(ref);

  @override
  List<MediaSource> postThumbSources(String? ref) => _bundled(ref);

  @override
  Future<Uint8List> load(List<MediaSource> sources) async {
    final data = await rootBundle.load(sources.first.cacheKey);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}
