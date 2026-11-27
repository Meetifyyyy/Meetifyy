import 'dart:async';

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

class _RichTextViewState extends State<RichTextView> {
  bool _expanded = false;
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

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

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final normalized = normalizeBodyText(widget.text);
    if (normalized.isEmpty) return const SizedBox.shrink();

    final colors = context.colors;
    final baseStyle = widget.style ??
        MeetifyyFonts.interStyle(
          size: 15.52,
          weight: FontWeight.w400,
          height: 1.6,
          color: colors.textMain,
        );
    final accentColor = colors.isDark ? const Color(0xFF60A5FA) : colors.primary;
    final tokenStyle = widget.linkStyle ??
        baseStyle.copyWith(
          color: accentColor,
          fontWeight: FontWeight.w500,
        );
    // "See more" / "See less": link blue, the body's own weight.
    final toggleStyle = baseStyle.copyWith(color: colors.primary);

    final truncation = widget.truncate
        ? truncateBodyText(
            normalized,
            BodyTextLimits(
              maxChars: widget.maxChars,
              maxLines: widget.maxLines,
            ),
          )
        : (text: normalized, needsTruncation: false);

    var clippedText = truncation.text;
    if (clippedText.endsWith('...')) {
      clippedText = clippedText.substring(0, clippedText.length - 3);
    }

    final shownText = (!widget.truncate || _expanded || !truncation.needsTruncation)
        ? normalized
        : clippedText;

    final spans = _buildSpans(
      shownText,
      baseStyle: baseStyle,
      tokenStyle: tokenStyle,
      mentions: widget.mentions,
    );

    if (widget.truncate && truncation.needsTruncation) {
      if (!_expanded) {
        spans.add(TextSpan(text: '… ', style: baseStyle));
        spans.add(
          TextSpan(
            text: 'See more',
            style: toggleStyle,
            recognizer: _makeRecognizer(() => setState(() => _expanded = true)),
          ),
        );
      } else {
        spans.add(TextSpan(text: ' ', style: baseStyle));
        spans.add(
          TextSpan(
            text: 'See less',
            style: toggleStyle,
            recognizer: _makeRecognizer(() => setState(() => _expanded = false)),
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

  void _appendPlainChunk(
    List<InlineSpan> spans,
    String chunk, {
    required TextStyle baseStyle,
    required TextStyle tokenStyle,
  }) {
    if (chunk.isEmpty) return;
    final bgTap = widget.onTapBackground;
    void addPlainSpan(String text) {
      if (text.isEmpty) return;
      spans.add(
        TextSpan(
          text: text,
          style: baseStyle,
          recognizer: bgTap == null ? null : _makeRecognizer(bgTap),
        ),
      );
    }

    if (!widget.linkHashtags || !chunk.contains('#')) {
      addPlainSpan(chunk);
      return;
    }

    for (final part in splitHashtags(chunk)) {
      final tag = part.tag;
      if (tag == null) {
        addPlainSpan(part.text);
      } else {
        spans.add(
          TextSpan(
            text: part.text,
            style: tokenStyle,
            recognizer: _makeRecognizer(() => _openHashtag(tag)),
          ),
        );
      }
    }
  }

  List<InlineSpan> _buildSpans(
    String input, {
    required TextStyle baseStyle,
    required TextStyle tokenStyle,
    List<PostMention>? mentions,
  }) {
    final spans = <InlineSpan>[];

    void addPlain(String chunk) => _appendPlainChunk(
          spans,
          chunk,
          baseStyle: baseStyle,
          tokenStyle: tokenStyle,
        );

    void addUrlsAndHashtags(String chunk) {
      if (chunk.isEmpty) return;
      var c = 0;
      for (final match in _urlOnlyRegex.allMatches(chunk)) {
        if (match.start > c) addPlain(chunk.substring(c, match.start));
        final urlMatch = match.group(1);
        if (urlMatch != null) {
          _appendUrl(spans, urlMatch, tokenStyle: tokenStyle, addPlain: addPlain);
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
          spans.add(
            _buildMentionSpan(
              label: label,
              username: m.username,
              tokenStyle: tokenStyle,
            ),
          );
          pos = m.end;
        }
        if (pos < input.length) {
          addUrlsAndHashtags(input.substring(pos));
        }
        return spans;
      }

      // If text normalisation shifted offsets, match verified usernames by name.
      final verifiedNames = {
        for (final m in mentions)
          if (m.username.isNotEmpty) m.username.toLowerCase(),
      };
      return _buildRegexSpans(
        input,
        baseStyle: baseStyle,
        tokenStyle: tokenStyle,
        addPlain: addPlain,
        verifiedNames: verifiedNames,
      );
    }

    // 2. Fallback regex matching when no structured mentions were provided.
    return _buildRegexSpans(
      input,
      baseStyle: baseStyle,
      tokenStyle: tokenStyle,
      addPlain: addPlain,
    );
  }

  List<InlineSpan> _buildRegexSpans(
    String input, {
    required TextStyle baseStyle,
    required TextStyle tokenStyle,
    required void Function(String chunk) addPlain,
    Set<String>? verifiedNames,
  }) {
    final spans = <InlineSpan>[];
    var cursor = 0;

    void addPlainLocal(String chunk) => _appendPlainChunk(
          spans,
          chunk,
          baseStyle: baseStyle,
          tokenStyle: tokenStyle,
        );

    for (final match in _tokenRegex.allMatches(input)) {
      if (match.start > cursor) {
        addPlainLocal(input.substring(cursor, match.start));
      }
      final full = match.group(0)!;
      final urlMatch = match.group(1);
      final mentionMatch = match.group(2);

      if (urlMatch != null) {
        _appendUrl(spans, urlMatch, tokenStyle: tokenStyle, addPlain: addPlainLocal);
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
          final target = resolvedHandle;
          spans.add(
            _buildMentionSpan(
              label: '@$target',
              username: target,
              tokenStyle: tokenStyle,
            ),
          );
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
    return spans;
  }

  InlineSpan _buildMentionSpan({
    required String label,
    required String username,
    required TextStyle tokenStyle,
  }) {
    final pillBg = widget.mentionPillBackground;
    if (pillBg == null) {
      return TextSpan(
        text: label,
        style: tokenStyle,
        recognizer: _makeRecognizer(() => _openMention(username)),
      );
    }
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(
        onTap: () => _openMention(username),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: widget.mentionPillStyle ?? tokenStyle,
          ),
        ),
      ),
    );
  }

  void _appendUrl(
    List<InlineSpan> spans,
    String urlMatch, {
    required TextStyle tokenStyle,
    required void Function(String chunk) addPlain,
  }) {
    var cleanUrl = urlMatch;
    var trailing = '';
    while (cleanUrl.isNotEmpty && '.,;:!?)'.contains(cleanUrl[cleanUrl.length - 1])) {
      trailing = cleanUrl[cleanUrl.length - 1] + trailing;
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }
    final display = shortenDisplayUrl(cleanUrl);
    spans.add(
      TextSpan(
        text: display,
        style: tokenStyle,
        recognizer: _makeRecognizer(() => unawaited(_openUrl(cleanUrl))),
      ),
    );
    if (trailing.isNotEmpty) {
      addPlain(trailing);
    }
  }
}
