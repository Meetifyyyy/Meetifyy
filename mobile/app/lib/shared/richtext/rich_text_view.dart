import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router/routes.dart';
import '../../app/router/transitions/meetifyy_page.dart';
import '../../core/utils/body_text.dart';
import '../../core/utils/hashtags.dart';
import '../../core/utils/mentions.dart';
import '../../core/utils/post_links.dart';

/// Renders user-authored body text (`shared/components/mentions/RichText.jsx`) with:
/// - `@username` mentions opening `/profile/:username` (`PageEffect.centre`)
///   — honoring structured [mentions] when provided, and supporting dots (`.`)
/// - optional `#hashtag` tags opening `/search?q=%23tag&type=posts` when [linkHashtags] is true
/// - external and in-app post links (`shortenDisplayUrl`, `parseMeetifyyPostLink`)
/// - optional inline `"See more"` / `"See less"` truncation (`body_text.dart`).
class RichTextView extends StatefulWidget {
  const RichTextView({
    super.key,
    required this.text,
    this.mentions,
    this.style,
    this.linkStyle,
    this.mentionPillBackground,
    this.mentionPillStyle,
    this.linkHashtags = false,
    this.truncate = true,
    this.maxChars = feedBodyMaxChars,
    this.maxLines = feedBodyMaxLines,
    this.textWidthBasis = TextWidthBasis.parent,
    this.onTapBackground,
  });

  final String text;

  /// Optional server-verified mentions. When non-empty, only mentions present
  /// in [mentions] render as tappable profile links (matching `RichText.jsx`).
  final List<PostMention>? mentions;
  final TextStyle? style;
  final TextStyle? linkStyle;
  final Color? mentionPillBackground;
  final TextStyle? mentionPillStyle;
  final bool linkHashtags;
  final bool truncate;
  final int maxChars;
  final int maxLines;
  final TextWidthBasis textWidthBasis;

  /// Optional callback when the user taps non-link body text (e.g. opening the
  /// post detail screen from a feed card).
  final VoidCallback? onTapBackground;

  @override
  State<RichTextView> createState() => _RichTextViewState();
}

enum _TokenKind { plain, mention, hashtag, url }

@immutable
class _RichToken {
  const _RichToken(this.kind, this.display, [this.target = '']);

  final _TokenKind kind;
  final String display;
  final String target;
}

class _RichTextViewState extends State<RichTextView> {
  bool _expanded = false;
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  // Memoized parse state so parent rebuilds (likes, scroll, theme) skip
  // re-normalizing, re-running regexes, and reallocating TapGestureRecognizers.
  String? _cachedText;
  List<PostMention>? _cachedMentions;
  bool? _cachedLinkHashtags;
  bool? _cachedTruncate;
  int? _cachedMaxChars;
  int? _cachedMaxLines;
  bool? _cachedExpanded;
  bool _cachedMentionPill = false;

  bool _isEmpty = true;
  bool _needsTruncation = false;
  List<_RichToken> _tokens = const [];
  List<TapGestureRecognizer?> _tokenRecognizers = const [];
  TapGestureRecognizer? _toggleRecognizer;

  @override
  void didUpdateWidget(covariant RichTextView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _expanded = false;
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    _tokenRecognizers = const [];
    _toggleRecognizer = null;
  }

  TapGestureRecognizer _makeRecognizer(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(recognizer);
    return recognizer;
  }

  void _openMention(String username) {
    final clean = username.startsWith('@') ? username.substring(1) : username;
    if (clean.isEmpty || clean.toLowerCase() == 'everyone') return;
    unawaited(context.openPage<void>(Routes.userProfile(clean), effect: PageEffect.centre));
  }

  void _openHashtag(String tag) {
    if (tag.isEmpty) return;
    unawaited(context.openPage<void>(hashtagSearchPath(tag)));
  }

  Future<void> _openUrl(String rawUrl) async {
    final normalized = rawUrl.startsWith('http://') || rawUrl.startsWith('https://')
        ? rawUrl
        : 'https://$rawUrl';
    final postId = parseMeetifyyPostLink(normalized);
    if (postId != null) {
      if (!mounted) return;
      await context.openPage<void>(Routes.post(postId), effect: PageEffect.centre);
      return;
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      // Ignore unlaunchable URIs in tests or restricted environments.
    }
  }

  void _ensureParsed() {
    final hasMentionPill = widget.mentionPillBackground != null;
    if (_cachedText == widget.text &&
        listEquals(_cachedMentions, widget.mentions) &&
        _cachedLinkHashtags == widget.linkHashtags &&
        _cachedTruncate == widget.truncate &&
        _cachedMaxChars == widget.maxChars &&
        _cachedMaxLines == widget.maxLines &&
        _cachedExpanded == _expanded &&
        _cachedMentionPill == hasMentionPill) {
      return;
    }

    _cachedText = widget.text;
    _cachedMentions = widget.mentions == null ? null : List.of(widget.mentions!);
    _cachedLinkHashtags = widget.linkHashtags;
    _cachedTruncate = widget.truncate;
    _cachedMaxChars = widget.maxChars;
    _cachedMaxLines = widget.maxLines;
    _cachedExpanded = _expanded;
    _cachedMentionPill = hasMentionPill;

    _disposeRecognizers();

    final normalized = normalizeBodyText(widget.text);
    if (normalized.isEmpty) {
      _isEmpty = true;
      _needsTruncation = false;
      _tokens = const [];
      return;
    }
    _isEmpty = false;

    final truncation = widget.truncate
        ? truncateBodyText(
            normalized,
            BodyTextLimits(
              maxChars: widget.maxChars,
              maxLines: widget.maxLines,
            ),
          )
        : (text: normalized, needsTruncation: false);
    _needsTruncation = truncation.needsTruncation;

    var clippedText = truncation.text;
    if (clippedText.endsWith('...')) {
      clippedText = clippedText.substring(0, clippedText.length - 3);
    }

    final shownText = (!widget.truncate || _expanded || !truncation.needsTruncation)
        ? normalized
        : clippedText;

    _tokens = _parseTokens(shownText, mentions: widget.mentions);
    _tokenRecognizers = [
      for (final token in _tokens)
        switch (token.kind) {
          _TokenKind.plain => null,
          _TokenKind.mention => hasMentionPill
              ? null
              : _makeRecognizer(() => _openMention(token.target)),
          _TokenKind.hashtag => _makeRecognizer(() => _openHashtag(token.target)),
          _TokenKind.url => _makeRecognizer(() => unawaited(_openUrl(token.target))),
        },
    ];
    if (widget.truncate && _needsTruncation) {
      final targetExpanded = !_expanded;
      _toggleRecognizer = _makeRecognizer(() => setState(() => _expanded = targetExpanded));
    }
  }

  @override
  Widget build(BuildContext context) {
    _ensureParsed();
    if (_isEmpty) return const SizedBox.shrink();

    final colors = context.colors;
    final baseStyle = widget.style ??
        MeetifyyFonts.interStyle(
          size: 15.52,
          weight: FontWeight.w400,
          height: 1.6,
          color: colors.textMain,
        );
    final accentColor = colors.primaryInk;
    final tokenStyle = widget.linkStyle ??
        baseStyle.copyWith(
          color: accentColor,
          fontWeight: FontWeight.w500,
        );
    // "See more" / "See less": link blue, the body's own weight.
    final toggleStyle = baseStyle.copyWith(color: accentColor);
    final pillBg = widget.mentionPillBackground;

    final spans = <InlineSpan>[];
    for (var i = 0; i < _tokens.length; i++) {
      final token = _tokens[i];
      switch (token.kind) {
        case _TokenKind.plain:
          spans.add(TextSpan(text: token.display, style: baseStyle));
        case _TokenKind.mention:
          if (pillBg == null) {
            spans.add(
              TextSpan(
                text: token.display,
                style: tokenStyle,
                recognizer: _tokenRecognizers[i],
              ),
            );
          } else {
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: GestureDetector(
                  onTap: () => _openMention(token.target),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: pillBg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      token.display,
                      style: widget.mentionPillStyle ?? tokenStyle,
                    ),
                  ),
                ),
              ),
            );
          }
        case _TokenKind.hashtag || _TokenKind.url:
          spans.add(
            TextSpan(
              text: token.display,
              style: tokenStyle,
              recognizer: _tokenRecognizers[i],
            ),
          );
      }
    }

    if (widget.truncate && _needsTruncation) {
      if (!_expanded) {
        spans.add(TextSpan(text: '… ', style: baseStyle));
        spans.add(
          TextSpan(
            text: 'See more',
            style: toggleStyle,
            recognizer: _toggleRecognizer,
          ),
        );
      } else {
        spans.add(TextSpan(text: ' ', style: baseStyle));
        spans.add(
          TextSpan(
            text: 'See less',
            style: toggleStyle,
            recognizer: _toggleRecognizer,
          ),
        );
      }
    }

    final rich = Text.rich(
      TextSpan(style: baseStyle, children: spans),
      textWidthBasis: widget.textWidthBasis,
      // Trim excess top/bottom half-leading while preserving multi-line
      // line-height rhythm so gaps above and below body/comment text stay exact.
      textHeightBehavior: const TextHeightBehavior(
        applyHeightToFirstAscent: false,
        applyHeightToLastDescent: false,
      ),
    );

    if (widget.onTapBackground == null) return rich;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTapBackground,
      child: rich,
    );
  }

  static final RegExp _tokenRegex = RegExp(
    r'(https?:\/\/[^\s<]+|www\.[^\s<]+)|(?<![A-Za-z0-9_])(@[A-Za-z0-9_.]{1,30})',
    caseSensitive: false,
  );

  static final RegExp _urlOnlyRegex = RegExp(
    r'(https?:\/\/[^\s<]+|www\.[^\s<]+)',
    caseSensitive: false,
  );

  void _appendPlainChunk(List<_RichToken> tokens, String chunk) {
    if (chunk.isEmpty) return;
    if (!widget.linkHashtags || !chunk.contains('#')) {
      tokens.add(_RichToken(_TokenKind.plain, chunk));
      return;
    }

    for (final part in splitHashtags(chunk)) {
      final tag = part.tag;
      if (tag == null) {
        if (part.text.isNotEmpty) {
          tokens.add(_RichToken(_TokenKind.plain, part.text));
        }
      } else {
        tokens.add(_RichToken(_TokenKind.hashtag, part.text, tag));
      }
    }
  }

  List<_RichToken> _parseTokens(String input, {List<PostMention>? mentions}) {
    final tokens = <_RichToken>[];

    void addPlain(String chunk) => _appendPlainChunk(tokens, chunk);

    void addUrlsAndHashtags(String chunk) {
      if (chunk.isEmpty) return;
      var c = 0;
      for (final match in _urlOnlyRegex.allMatches(chunk)) {
        if (match.start > c) addPlain(chunk.substring(c, match.start));
        final urlMatch = match.group(1);
        if (urlMatch != null) {
          _appendUrl(tokens, urlMatch, addPlain: addPlain);
        } else {
          addPlain(match.group(0)!);
        }
        c = match.end;
      }
      if (c < chunk.length) addPlain(chunk.substring(c));
    }

    // 1. Structured mentions supplied by server: slice by exact offsets when
    //    they align with [input] (`RichText.jsx:212-271`).
    if (mentions != null && mentions.isNotEmpty) {
      final sorted = [...mentions]..sort((a, b) => a.start.compareTo(b.start));
      final validIndexed = <PostMention>[];
      var cursor = 0;
      for (final m in sorted) {
        if (m.username.isEmpty) continue;
        if (m.start >= cursor && m.end <= input.length && m.start < m.end) {
          final slice = input.substring(m.start, m.end);
          if (slice.toLowerCase() == '@${m.username.toLowerCase()}') {
            validIndexed.add(m);
            cursor = m.end;
          }
        }
      }

      if (validIndexed.isNotEmpty) {
        var pos = 0;
        for (final m in validIndexed) {
          if (m.start > pos) {
            addUrlsAndHashtags(input.substring(pos, m.start));
          }
          final label = input.substring(m.start, m.end);
          tokens.add(_RichToken(_TokenKind.mention, label, m.username));
          pos = m.end;
        }
        if (pos < input.length) {
          addUrlsAndHashtags(input.substring(pos));
        }
        return tokens;
      }

      // If text normalisation shifted offsets, match verified usernames by name.
      final verifiedNames = {
        for (final m in mentions)
          if (m.username.isNotEmpty) m.username.toLowerCase(),
      };
      return _parseRegexTokens(input, verifiedNames: verifiedNames);
    }

    // 2. Fallback regex matching when no structured mentions were provided.
    return _parseRegexTokens(input);
  }

  List<_RichToken> _parseRegexTokens(String input, {Set<String>? verifiedNames}) {
    final tokens = <_RichToken>[];
    var cursor = 0;

    void addPlainLocal(String chunk) => _appendPlainChunk(tokens, chunk);

    for (final match in _tokenRegex.allMatches(input)) {
      if (match.start > cursor) {
        addPlainLocal(input.substring(cursor, match.start));
      }
      final full = match.group(0)!;
      final urlMatch = match.group(1);
      final mentionMatch = match.group(2);

      if (urlMatch != null) {
        _appendUrl(tokens, urlMatch, addPlain: addPlainLocal);
      } else if (mentionMatch != null) {
        final rawHandle = mentionMatch.substring(1);
        final split = splitTrailingMentionDots(rawHandle);
        String? resolvedHandle;
        var trailing = '';
        if (verifiedNames != null) {
          if (verifiedNames.contains(rawHandle.toLowerCase())) {
            resolvedHandle = rawHandle;
          } else if (split.handle.isNotEmpty &&
              verifiedNames.contains(split.handle.toLowerCase())) {
            resolvedHandle = split.handle;
            trailing = split.trailing;
          }
        } else if (split.handle.isNotEmpty) {
          resolvedHandle = split.handle;
          trailing = split.trailing;
        }

        if (resolvedHandle != null) {
          tokens.add(_RichToken(_TokenKind.mention, '@$resolvedHandle', resolvedHandle));
          if (trailing.isNotEmpty) {
            addPlainLocal(trailing);
          }
        } else {
          addPlainLocal(mentionMatch);
        }
      } else {
        addPlainLocal(full);
      }
      cursor = match.end;
    }

    if (cursor < input.length) {
      addPlainLocal(input.substring(cursor));
    }
    return tokens;
  }

  void _appendUrl(
    List<_RichToken> tokens,
    String urlMatch, {
    required void Function(String chunk) addPlain,
  }) {
    var cleanUrl = urlMatch;
    var trailing = '';
    while (cleanUrl.isNotEmpty && '.,;:!?)'.contains(cleanUrl[cleanUrl.length - 1])) {
      trailing = cleanUrl[cleanUrl.length - 1] + trailing;
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }
    final display = shortenDisplayUrl(cleanUrl);
    tokens.add(_RichToken(_TokenKind.url, display, cleanUrl));
    if (trailing.isNotEmpty) {
      addPlain(trailing);
    }
  }
}
