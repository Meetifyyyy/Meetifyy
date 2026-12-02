/// How a stored media reference becomes something to load (core/api/media.js,
/// shared/constants/defaultAvatar.js, shared/utils/avatar.js,
/// MediaCacheManager.js): an object key like `avatars/abc.webp`, an API path
/// `/api/media/<key>`, or an absolute URL.
///
/// The web's rewrite of private-network hosts (media saved while running a
/// local backend) is browser-only and not carried over.
abstract final class MediaRefs {
  /// Folders served straight from the public bucket's CDN, no API hop.
  static const directPublicFolders = ['avatars', 'community-icons', 'communities', 'groups'];

  /// Folders whose objects are only ever signed for a conversation's members.
  static const conversationFolders = {'chat', 'messages', 'voice'};

  static final _keyShape = RegExp(r'^[a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+$');
  static final _apiMedia = RegExp(r'/api/media/(.+)$');
  static final _thumb = RegExp(r'_thumb\.[a-z0-9]+$', caseSensitive: false);

  /// True for `api.dicebear.com` URLs (with or without a scheme).
  static bool isDicebear(String url) {
    final value = url.trim();
    if (RegExp(r'^api\.dicebear\.com/', caseSensitive: false).hasMatch(value)) return true;
    if (!RegExp(r'^(https?:)?//', caseSensitive: false).hasMatch(value)) return false;
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    return uri?.host.toLowerCase() == 'api.dicebear.com';
  }

  /// Gives a Dicebear avatar the app's pale blue background unless it has one.
  static String normalizeDicebear(String url) {
    if (!isDicebear(url) || url.contains('backgroundColor=')) return url;
    return '$url${url.contains('?') ? '&' : '?'}backgroundColor=b6e3f4';
  }

  /// The largest PNG Dicebear renders (it ignores a larger `size`).
  static const int dicebearPngSide = 256;

  /// The same Dicebear avatar as a PNG Dicebear draws itself
  /// (`/<version>/<style>/png`, [dicebearPngSide] px), or null for anything
  /// that is not a Dicebear SVG URL.
  ///
  /// The app shows Dicebear avatars from this rather than drawing the SVG on
  /// the device: reading a drawn picture back from the GPU is not reliable on
  /// every phone (on a Mali-G57 under Impeller Vulkan it returned another
  /// avatar's pixels, or noise), and the result used to be kept on disk, so a
  /// person kept someone else's face until the cache was cleared.
  static Uri? dicebearPng(String ref) {
    if (!isDicebear(ref)) return null;
    final value = normalizeDicebear(ref.trim());
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : (value.contains('://') ? value : 'https://$value'));
    if (uri == null) return null;
    final segments = uri.pathSegments;
    if (segments.isEmpty || segments.last.toLowerCase() != 'svg') return null;
    return uri.replace(
      scheme: 'https',
      pathSegments: [...segments.sublist(0, segments.length - 1), 'png'],
      queryParameters: {...uri.queryParameters, 'size': '$dicebearPngSide'},
    );
  }

  /// The platform's own "no picture" avatar (the stored backend default at any
  /// version, the bundled file, or a legacy initials avatar).
  static bool isPlatformDefaultAvatar(String value) {
    final s = value.trim().toLowerCase();
    if (s.isEmpty) return false;
    return s.contains('default_avatar') ||
        RegExp(r'(^|/)defaults/profile-avatar(-v\d+)?\.webp$').hasMatch(s) ||
        s.contains('api.dicebear.com/7.x/initials');
  }

  /// Looks like something an image can be loaded from (shared/utils/avatar.js
  /// `isImageUrl`).
  static bool isImageUrl(String value) {
    final s = value.trim().toLowerCase();
    return s.startsWith('/') ||
        s.startsWith('http://') ||
        s.startsWith('https://') ||
        s.startsWith('data:') ||
        s.startsWith('blob:') ||
        s.startsWith('src/') ||
        s.startsWith('assets/') ||
        s.contains('default_avatar') ||
        const ['.webp', '.png', '.jpg', '.jpeg', '.svg', '.gif'].any(s.endsWith);
  }

  /// The object key inside [ref] (`folder/name.ext`), or null when [ref] is
  /// not one of ours (another site's URL, a data URI).
  static String? keyOf(String ref) {
    var key = ref.trim();
    if (key.startsWith('data:') || key.startsWith('blob:')) return null;
    final api = _apiMedia.firstMatch(key);
    if (api != null) {
      key = api.group(1)!.split('?').first;
    } else if (key.startsWith('http://') || key.startsWith('https://') || key.startsWith('//')) {
      return null;
    }
    key = key.replaceFirst(RegExp(r'^/+'), '');
    return _keyShape.hasMatch(key) ? key : null;
  }

  /// The small variant of an image or video key (`folder/name_thumb.webp`), or
  /// null when [raw] has none (already a thumbnail, not ours, odd shape).
  static String? thumbnailKey(String raw) {
    var key = raw.trim();
    if (key.startsWith('data:') || key.startsWith('blob:')) return null;
    if (key.startsWith('http://') || key.startsWith('https://')) {
      final m = _apiMedia.firstMatch(key);
      if (m == null) return null;
      key = m.group(1)!;
    } else if (key.contains('/api/media/')) {
      final m = _apiMedia.firstMatch(key);
      if (m != null) key = m.group(1)!;
    }
    key = key.split('?').first.replaceFirst(RegExp(r'^/+'), '');
    if (_thumb.hasMatch(key)) return null;
    final m = RegExp(r'^([a-z0-9_-]+)/([A-Za-z0-9._-]+)\.(webp|jpe?g|png|gif|mp4|webm|ogv|mov)$', caseSensitive: false)
        .firstMatch(key);
    if (m == null) return null;
    return '${m.group(1)}/${m.group(2)}_thumb.webp';
  }

  /// The public CDN URL for a key in one of [directPublicFolders], or null.
  static Uri? directPublic(String ref, Uri? publicBase) {
    if (publicBase == null || publicBase.scheme != 'https' || publicBase.host.isEmpty) return null;
    if (publicBase.hasQuery || publicBase.hasFragment) return null;
    var key = ref.trim();
    final api = RegExp(r'^(?:https?://[^/]+)?/api/media/([^?#]+)$', caseSensitive: false).firstMatch(key);
    if (api != null) {
      key = api.group(1)!;
    } else if (RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(key) || key.startsWith('//')) {
      return null;
    }
    key = key.replaceFirst(RegExp(r'^/+'), '');
    final m = RegExp(r'^([a-z0-9_-]+)/([A-Za-z0-9_-][A-Za-z0-9._-]*)$').firstMatch(key);
    if (m == null || m.group(2)!.contains('..') || !directPublicFolders.contains(m.group(1))) return null;
    final base = publicBase.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base/$key');
  }

  /// getMediaUrl: an absolute URL as given (Dicebear normalised), a key or API
  /// path as `<api>/api/media/<key>`, or null for anything else.
  static Uri? mediaUrl(String ref, Uri apiBase) {
    var value = ref.trim();
    if (value.isEmpty) return null;
    if (isDicebear(value)) value = normalizeDicebear(value);
    if (value.startsWith('http://') || value.startsWith('https://') || value.startsWith('data:')) {
      return Uri.tryParse(value);
    }
    if (value.startsWith('blob:')) return null;
    final candidate = value.replaceFirst(RegExp(r'^/+'), '');
    final looksLikeKey = candidate.contains('/') || RegExp(r'\.[a-z0-9]{2,5}$', caseSensitive: false).hasMatch(candidate);
    if (!looksLikeKey) return null;
    final path = value.startsWith('/api/media/') ? value : '/api/media/$candidate';
    final base = apiBase.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.tryParse('$base$path');
  }

  /// A thumbnail key (no signing fallback when it is missing).
  static bool isThumbnailKey(String key) => _thumb.hasMatch(key);

  /// A key only a conversation's members may see.
  static bool isConversationKey(String key) => conversationFolders.contains(key.split('/').first);

  /// An unsigned, long-lived URL (no signature parameters): safe to keep for
  /// days.
  static bool isStableUrl(String url) {
    if (RegExp(r'[?&](X-Amz-|token=|Signature=|Expires=)', caseSensitive: false).hasMatch(url)) return false;
    if (url.contains('/object/sign/')) return false;
    return url.startsWith('http://') || url.startsWith('https://');
  }
}
