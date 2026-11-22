import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router/routes.dart';
import '../../app/router/transitions/meetifyy_page.dart';
import '../../core/utils/body_text.dart';
import '../../core/utils/post_links.dart';

/// Renders user-authored body text (`shared/components/RichText.jsx`) with:
/// - `@username` mentions opening `/profile/:username` (`PageEffect.centre`)
/// - `#hashtag` tags opening `/search?q=%23tag&type=posts` (`PageEffect.slide`)
/// - external and in-app post links (`shortenDisplayUrl`, `parseMeetifyyPostLink`)
/// - optional inline `"See more"` / `"See less"` truncation (`body_text.dart`).
class RichTextView extends StatefulWidget {
  const RichTextView({
    super.key,
    required this.text,
    this.style,
    this.linkStyle,
    this.truncate = true,
    this.maxChars = feedBodyMaxChars,
    this.maxLines = feedBodyMaxLines,
    this.onTapBackground,
  });

  final String text;
  final TextStyle? style;
  final TextStyle? linkStyle;
  final bool truncate;
  final int maxChars;
  final int maxLines;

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
    if (clean.isEmpty) return;
    unawaited(context.openPage<void>(Routes.userProfile(clean), effect: PageEffect.centre));
  }

  void _openHashtag(String rawTag) {
    final clean = rawTag.startsWith('#') ? rawTag.substring(1) : rawTag;
    if (clean.isEmpty) return;
    final encoded = Uri.encodeQueryComponent('#$clean');
    unawaited(context.openPage<void>('${Routes.search}?q=$encoded&type=posts'));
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
    final toggleStyle = baseStyle.copyWith(
      color: colors.textMuted,
      fontWeight: FontWeight.w600,
    );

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
    r'(https?:\/\/[^\s<]+|www\.[^\s<]+)|(?<![A-Za-z0-9_])(@[A-Za-z0-9_]{1,30})|(?<![A-Za-z0-9_])(#[A-Za-z0-9_]{1,50})',
    caseSensitive: false,
  );

  List<InlineSpan> _buildSpans(
    String input, {
    required TextStyle baseStyle,
    required TextStyle tokenStyle,
  }) {
    final spans = <InlineSpan>[];
    var cursor = 0;

    void addPlain(String chunk) {
      if (chunk.isEmpty) return;
      final bgTap = widget.onTapBackground;
      spans.add(
        TextSpan(
          text: chunk,
          style: baseStyle,
          recognizer: bgTap == null ? null : _makeRecognizer(bgTap),
        ),
      );
    }

    for (final match in _tokenRegex.allMatches(input)) {
      if (match.start > cursor) {
        addPlain(input.substring(cursor, match.start));
      }
      final full = match.group(0)!;
      final urlMatch = match.group(1);
      final mentionMatch = match.group(2);
      final hashtagMatch = match.group(3);

      if (urlMatch != null) {
        // Strip trailing sentence punctuation from URL token.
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
      } else if (mentionMatch != null) {
        spans.add(
          TextSpan(
            text: mentionMatch,
            style: tokenStyle,
            recognizer: _makeRecognizer(() => _openMention(mentionMatch)),
          ),
        );
      } else if (hashtagMatch != null) {
        spans.add(
          TextSpan(
            text: hashtagMatch,
            style: tokenStyle,
            recognizer: _makeRecognizer(() => _openHashtag(hashtagMatch)),
          ),
        );
      } else {
        addPlain(full);
      }
      cursor = match.end;
    }

    if (cursor < input.length) {
      addPlain(input.substring(cursor));
    }
    return spans;
  }
}
