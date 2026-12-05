/// Which GET requests keep their last good answer on the device (the
/// [ResponseVault](../storage/response_vault.dart) asks this), so the screens
/// behind them open with no connection and communities paint at the first frame.
///
/// A fixed list, on purpose. What is NOT here is not kept:
/// - credentials and account state the server decides on (`/api/auth/*`,
///   sessions, settings, devices, legal consent, verification, reauth);
/// - what has its own store (chats and conversations: `messages_store.dart`;
///   the Home feed: `query_snapshots.dart`);
/// - what must never be kept (confessions, Instant Match);
/// - searches and any page past the first (a cursor), which would pile up
///   entries nobody reopens.
abstract final class OfflineReads {
  static final _kept = <RegExp>[
    RegExp(r'^/api/communities/(?:mine|campus|recommendations)$'),
    RegExp(r'^/api/communities/(?!mine$|campus$|recommendations$|moderator-permissions$)[^/]+$'),
    RegExp(r'^/api/posts/bookmarks$'),
    RegExp(r'^/api/posts/user/[^/]+$'),
    RegExp(r'^/api/posts/(?!feed$|bookmarks$|user$)[^/]+$'),
    RegExp(r'^/api/posts/(?!feed$|bookmarks$|user$)[^/]+/comments$'),
    RegExp(r'^/api/users/(?!campus$|directory$|connections$|mention-search$|id$|me$)[^/]+$'),
    RegExp(r'^/api/users/(?!campus$|directory$|connections$|mention-search$|id$|me$)[^/]+/(?:followers|following)$'),
    RegExp(r'^/api/campus/affiliation$'),
    RegExp(r'^/api/academics/(?:colleges|catalog)$'),
    RegExp(r'^/api/activities(?:/(?:discover|me|bookmarks|invitations/me))?$'),
    RegExp(r'^/api/activities/(?!discover$|me$|bookmarks$|invitations$)[^/]+$'),
    RegExp(r'^/api/campus-events(?:/mine)?$'),
    RegExp(r'^/api/campus-events/(?!mine$)[^/]+$'),
    RegExp(r'^/api/notifications$'),
    RegExp(r'^/api/follow-requests$'),
  ];

  /// Query names that make a request a search or a later page.
  static const _notFirstPage = {'cursor', 'before', 'after', 'offset', 'page', 'q', 'query', 'search'};

  /// `offset=0` and `page=1` are the first page, which is what a screen reads.
  static bool _isFirst(MapEntry<String, Object?> entry) {
    final value = '${entry.value}';
    return (entry.key == 'offset' && value == '0') || (entry.key == 'page' && value == '1');
  }

  static bool keeps(String path, Map<String, Object?>? query) {
    if (query != null && query.entries.any((e) => _notFirstPage.contains(e.key) && !_isFirst(e))) return false;
    return _kept.any((pattern) => pattern.hasMatch(path));
  }
}
