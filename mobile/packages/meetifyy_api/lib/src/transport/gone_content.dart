/// Content deleted in this session never comes back.
///
/// A response can be older than a deletion: it was already on its way, or a
/// server cache answered it. Putting one on screen shows something the person
/// just deleted, for as long as the next refresh takes. Every response
/// passes through [prune], so no list has to remember to check.
///
/// Ids are added when a delete is sent, not when it succeeds, because the old
/// response can land in between; a delete that fails takes its id back out.
/// The website's copy is core/api/goneContent.js.
class GoneContent {
  final _ids = <String>{};

  static final _deletePath = RegExp(
    r'^/api/(?:posts(?:/comments)?|confessions|communities|campus-events)/([^/?]+)$',
  );

  /// The id a DELETE of [path] removes, or null when it removes no content.
  static String? idIn(String path) {
    final id = _deletePath.firstMatch(path)?.group(1);
    return id == null ? null : Uri.decodeComponent(id);
  }

  /// Called with each id this device deleted, so the app can remember it: what
  /// a chat keeps on disk may still hold a copy after a restart.
  void Function(String id)? onDeletedHere;

  bool contains(String id) => _ids.contains(id);

  /// Whether [id] was not already known to be gone.
  bool add(String id) => id.isNotEmpty && _ids.add(id);

  void remove(String id) => _ids.remove(id);

  /// Takes everything deleted out of a decoded response, in place.
  void prune(Object? value) {
    if (_ids.isEmpty) return;
    if (value is Map) {
      value.values.forEach(prune);
    } else if (value is List) {
      if (value.any(_isGone)) {
        final parents = {for (final item in value) if (item is Map) item['parentId']};
        value.removeWhere((item) => _isGone(item) && !parents.contains((item as Map)['id']));
        for (var i = 0; i < value.length; i++) {
          if (_isGone(value[i])) value[i] = _tombstone(value[i] as Map);
        }
      }
      value.forEach(prune);
    }
  }

  /// A deleted community takes its posts with it.
  bool _isGone(Object? item) =>
      item is Map &&
      item['isDeleted'] != true &&
      (_ids.contains(item['id']) || _ids.contains(item['communityId']));

  /// What the server sends for a deleted comment that still has replies.
  static Map<String, Object?> _tombstone(Map<Object?, Object?> c) => {
        'id': c['id'],
        'postId': c['postId'],
        'parentId': c['parentId'],
        'createdAt': c['createdAt'],
        'isDeleted': true,
        'deletedByUser': true,
        'text': null,
        'author': null,
        'authorId': null,
        'likeCount': 0,
      };
}
