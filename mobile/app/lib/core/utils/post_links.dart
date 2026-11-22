/// URL detection, trailing-punctuation stripping, safe href resolution, and
/// middle-truncated display labels (`shared/utils/postLinks.js`).
library;

final RegExp urlPattern = RegExp(r'''(?:https?:\/\/|www\.)[^\s<>"']+''', caseSensitive: false);

const Set<String> _trackingParams = {
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_term',
  'utm_content',
  'utm_id',
  'utm_source_platform',
  'utm_creative_format',
  'utm_marketing_tactic',
  'gclid',
  'gclsrc',
  'dclid',
  'gbraid',
  'wbraid',
  'fbclid',
  'msclkid',
  'twclid',
  'ttclid',
  'igshid',
  'igsh',
  'yclid',
  'rdt_cid',
  'li_fat_id',
  'epik',
  'mc_cid',
  'mc_eid',
  'ck_subscriber_id',
  '_hsenc',
  '_hsmi',
  'vero_id',
  'oly_enc_id',
  'ref_src',
  'ref_url',
  'spm',
  'scm',
  '_openstat',
};

const Set<String> _trailingPunctuation = {
  '.',
  ',',
  '!',
  '?',
  ';',
  ':',
  '"',
  "'",
  '»',
  '”',
  '’',
};

const Map<String, String> _closers = {
  ')': '(',
  ']': '[',
  '}': '{',
};

/// Splits a matched URL run into `(url, trailing)` so sentence punctuation and
/// unbalanced closing brackets are not included in the link.
({String url, String trailing}) splitTrailingPunctuation(String raw) {
  var url = raw;
  var trailing = '';

  while (url.isNotEmpty) {
    final last = url[url.length - 1];
    if (_trailingPunctuation.contains(last)) {
      trailing = '$last$trailing';
      url = url.substring(0, url.length - 1);
      continue;
    }
    final opener = _closers[last];
    if (opener != null) {
      final opens = opener.allMatches(url).length;
      final closes = last.allMatches(url).length;
      if (closes > opens) {
        trailing = '$last$trailing';
        url = url.substring(0, url.length - 1);
        continue;
      }
    }
    break;
  }

  return (url: url, trailing: trailing);
}

final RegExp _schemePrefix = RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false);
final RegExp _httpPrefix = RegExp(r'^https?:\/\/', caseSensitive: false);

/// Returns the safe `http(s)` URL to navigate to, or `null` when unsafe.
String? resolveHref(String rawUrl) {
  final raw = rawUrl.trim();
  if (raw.isEmpty) return null;
  final hasScheme = _schemePrefix.hasMatch(raw);
  if (hasScheme && !_httpPrefix.hasMatch(raw)) return null;

  final candidate = hasScheme ? raw : 'https://$raw';
  final parsed = Uri.tryParse(candidate);
  if (parsed == null) return null;
  if (parsed.scheme != 'https' && parsed.scheme != 'http') return null;
  if (parsed.host.isEmpty) return null;
  return parsed.toString();
}

/// Cosmetic display string for a URL (drops scheme, `www.`, trailing slash,
/// and tracking query params).
String formatUrlForDisplay(String rawUrl) {
  final raw = rawUrl.trim();
  if (raw.isEmpty) return '';
  final candidate = _httpPrefix.hasMatch(raw) ? raw : 'https://$raw';
  final parsed = Uri.tryParse(candidate);
  if (parsed == null || parsed.host.isEmpty) {
    return raw
        .replaceFirst(_httpPrefix, '')
        .replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
  }

  final host = parsed.host.replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
  var path = parsed.path == '/' ? '' : parsed.path;
  if (path.endsWith('/')) path = path.substring(0, path.length - 1);

  final keptParams = <String>[];
  if (parsed.hasQuery) {
    for (final part in parsed.query.split('&')) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      final key = (eq >= 0 ? part.substring(0, eq) : part).toLowerCase();
      if (!_trackingParams.contains(key)) keptParams.add(part);
    }
  }
  final query = keptParams.join('&');
  final frag = parsed.hasFragment ? '#${parsed.fragment}' : '';
  return '$host$path${query.isNotEmpty ? '?$query' : ''}$frag';
}

/// Shortens a display label from the middle (`truncateUrlLabel`).
String truncateUrlLabel(String label, int limit) {
  if (limit <= 0 || label.length <= limit) return label;
  if (limit < 12) return '${label.substring(0, limit - 1)}…';
  final head = ((limit - 1) * 0.62).ceil();
  final tail = limit - 1 - head;
  return '${label.substring(0, head)}…${label.substring(label.length - tail)}';
}

/// Formats and shortens a URL for inline display in post/comment body text.
String shortenDisplayUrl(String rawUrl, {int maxLength = 38}) =>
    truncateUrlLabel(formatUrlForDisplay(rawUrl), maxLength);

/// Extracts the post ID if [rawUrl] is an internal Meetifyy `/post/:id` link.
String? parseMeetifyyPostLink(String rawUrl) {
  final resolved = resolveHref(rawUrl);
  if (resolved == null) return null;
  final uri = Uri.tryParse(resolved);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host != 'meetifyy.app' &&
      host != 'www.meetifyy.app' &&
      host != 'dev.meetifyy.app' &&
      host != 'localhost') {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length == 2 && segments[0] == 'post' && segments[1].isNotEmpty) {
    return Uri.decodeComponent(segments[1]);
  }
  return null;
}
