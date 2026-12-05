import 'dart:async';
import 'dart:collection';

import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/media/media_image.dart';

/// Puts the pictures of posts the person has not seen yet on disk, so the feed
/// restored on a later launch (or with no connection) has its pictures too:
/// each post's first picture as its thumbnail, and its author's avatar. Not
/// decoded, not drawn, and never the full-size original (see
/// [MediaLoader.warm]).
///
/// Two at a time, in the order the feed lists them, and the whole queue is
/// dropped when a newer one replaces it (a refresh) or [cancel] is called
/// (sign-out): the loader is the same one the screens use, so a picture a card
/// asks for while it is queued is simply loaded by the card.
class FeedWarmUp {
  FeedWarmUp(this._loader, {this.concurrency = 2, this.postLimit = 20});

  final MediaLoader _loader;
  final int concurrency;
  final int postLimit;

  final _queue = Queue<Future<void> Function()>();
  int _running = 0;
  int _generation = 0;

  /// Queues the pictures of [posts] (after what is already queued).
  void enqueue(Iterable<Post> posts) {
    var counted = 0;
    for (final post in posts) {
      if (counted++ >= postLimit) break;
      final avatar = post.author.avatar;
      if (avatar != null) {
        _add(() => _loader.warm(_loader.avatarSources(avatar, thumbnail: true)));
      }
      for (final item in post.media) {
        if (item.isVideo || item.url.isEmpty) continue;
        final sources = _loader.postThumbSources(item.url);
        // Only a post with a thumbnail variant: without one the first source
        // is the full picture.
        if (sources.length < 2) continue;
        _add(() => _loader.warm(sources, firstOnly: true));
        break;
      }
    }
  }

  void _add(Future<void> Function() job) {
    _queue.add(job);
    _pump(_generation);
  }

  /// Forgets everything still queued.
  void cancel() {
    _generation++;
    _queue.clear();
  }

  void _pump(int generation) {
    while (_running < concurrency && _queue.isNotEmpty && generation == _generation) {
      final job = _queue.removeFirst();
      _running++;
      unawaited(
        job().whenComplete(() {
          _running--;
          _pump(_generation);
        }),
      );
    }
  }
}
