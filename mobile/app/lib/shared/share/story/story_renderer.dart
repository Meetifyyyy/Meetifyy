import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../covers/profile_covers.dart';
import 'story_model.dart';

/// Draws a [StoryModel] into the Instagram sticker: a transparent PNG whose
/// only opaque pixels are the card (frontend/src/shared/lib/share/story/
/// renderer.js, ported rule for rule, in its 1000-unit layout space).
///
/// Each layout measures first, then paints on a canvas of exactly its height,
/// so nothing is cropped and no space is kept for content a card does not
/// have. The image this returns is both the preview and what Instagram gets.

const double _w = 1000;
const double _pad = 64;
const double _cardRadius = 72;

/// Output pixels per layout unit: a 1200 px sticker (Instagram shows it at
/// most about phone width).
const double storyOutputScale = 1.2;

const _ink = Color(0xFF0F172A);
const _muted = Color(0xFF64748B);
const _brand = Color(0xFF2563EB);
const _surface = Color(0xFFFFFFFF);
const _soft = Color(0xFFF1F5F9);
const _bandFill = Color(0xFFEEF3FF);

const double _nameSize = 48;
const double _handleSize = 38;
const double _bodySize = 50;
const double _metaSize = 34;
const double _gap = 32;
const double _statRow = 44;
const double _edge = 36;
const double _headerGap = 14;
const double _footerGap = 44;

/// The finished sticker.
class StoryCard {
  const StoryCard({required this.png, required this.width, required this.height});

  final Uint8List png;
  final int width;
  final int height;
}

class StoryRenderError implements Exception {
  const StoryRenderError(this.message);
  final String message;
  String get code => 'RENDER_FAILED';
  @override
  String toString() => 'StoryRenderError($message)';
}

/// Model → the finished PNG. [images] holds what loaded (a missing one is
/// simply not drawn, as on the website).
Future<StoryCard> renderStoryCard(StoryModel model, Map<StoryImage, ui.Image> images) async {
  final layout = switch (model) {
    PostStory() => _postLayout(model, images),
    IdentityStory() => _identityLayout(model, images),
    ActivityStory() => _activityLayout(model, images),
  };
  final height = layout.height.ceilToDouble();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(storyOutputScale);
  if (model is! ActivityStory) _fillRRect(canvas, Rect.fromLTWH(0, 0, _w, height), _cardRadius, _surface);
  layout.paint(canvas);
  final picture = recorder.endRecording();
  final pw = (_w * storyOutputScale).round();
  final ph = (height * storyOutputScale).round();
  final image = await picture.toImage(pw, ph);
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes == 0) throw const StoryRenderError('The card could not be encoded');
    return StoryCard(png: data.buffer.asUint8List(), width: pw, height: ph);
  } finally {
    image.dispose();
  }
}

class _Layout {
  _Layout(this.height, this.paint);
  final double height;
  final void Function(Canvas canvas) paint;
}

// ── Text ──────────────────────────────────────────────────────────────────

TextStyle _font(FontWeight weight, double size, [Color color = _ink]) =>
    MeetifyyFonts.interStyle(size: size, weight: weight, color: color, height: 1);

TextPainter _painter(String text, TextStyle style) =>
    TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();

double _measure(String text, TextStyle style) {
  final p = _painter(text, style);
  final w = p.width;
  p.dispose();
  return w;
}

/// Truncates [text] to [maxWidth] with an ellipsis.
String ellipsizeStory(String text, double maxWidth, TextStyle style) {
  if (_measure(text, style) <= maxWidth) return text;
  var lo = 0;
  var hi = text.length;
  while (lo < hi) {
    final mid = ((lo + hi) / 2).ceil();
    if (_measure('${text.substring(0, mid).trimRight()}…', style) <= maxWidth) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return '${text.substring(0, lo).trimRight()}…';
}

/// Lines no wider than [maxWidth]: explicit newlines kept, words longer than
/// a line split, the last permitted line ending in an ellipsis when text
/// remains.
List<String> wrapStoryLines(String text, double maxWidth, int maxLines, TextStyle style) {
  final lines = <String>[];
  final paragraphs = text.split('\n');
  var truncated = false;
  outer:
  for (var p = 0; p < paragraphs.length; p++) {
    final words = paragraphs[p].split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) {
      if (lines.isNotEmpty && lines.last != '') lines.add('');
      if (lines.length >= maxLines) {
        truncated = p < paragraphs.length - 1;
        break;
      }
      continue;
    }
    var line = '';
    for (var word in words) {
      final candidate = line.isEmpty ? word : '$line $word';
      if (_measure(candidate, style) <= maxWidth) {
        line = candidate;
        continue;
      }
      if (line.isNotEmpty) {
        lines.add(line);
        if (lines.length >= maxLines) {
          truncated = true;
          break outer;
        }
        line = '';
      }
      while (_measure(word, style) > maxWidth) {
        var cut = word.length - 1;
        while (cut > 1 && _measure(word.substring(0, cut), style) > maxWidth) {
          cut--;
        }
        lines.add(word.substring(0, cut));
        if (lines.length >= maxLines) {
          truncated = true;
          break outer;
        }
        word = word.substring(cut);
      }
      line = word;
    }
    if (line.isNotEmpty) {
      lines.add(line);
      if (lines.length >= maxLines) {
        truncated = p < paragraphs.length - 1;
        break;
      }
    }
  }
  while (lines.isNotEmpty && lines.last == '') {
    lines.removeLast();
  }
  if (truncated && lines.isNotEmpty) lines.last = ellipsizeStory('${lines.last}…', maxWidth, style);
  return lines;
}

enum _Align { left, right, center }

enum _Base { alphabetic, middle, top }

/// Draws [text] at ([x], [y]) the way a canvas 2D context would with the given
/// textAlign and textBaseline.
void _text(Canvas canvas, String text, TextStyle style, double x, double y,
    {_Align align = _Align.left, _Base base = _Base.alphabetic}) {
  final p = _painter(text, style);
  final dx = switch (align) {
    _Align.left => x,
    _Align.right => x - p.width,
    _Align.center => x - p.width / 2,
  };
  final dy = switch (base) {
    _Base.alphabetic => y - p.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    _Base.middle => y - p.height / 2,
    _Base.top => y,
  };
  p.paint(canvas, Offset(dx, dy));
  p.dispose();
}

// ── Shapes and images ─────────────────────────────────────────────────────

void _fillRRect(Canvas canvas, Rect rect, double r, Color color) =>
    canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)), Paint()..color = color);

final Paint _imagePaint = Paint()
  ..filterQuality = FilterQuality.high
  ..isAntiAlias = true;

/// `object-fit: cover` into [rect], clipped to its rounded corners.
void _imageCover(Canvas canvas, ui.Image image, Rect rect, [double r = 0, BorderRadius? radius]) {
  final iw = image.width.toDouble();
  final ih = image.height.toDouble();
  if (iw == 0 || ih == 0) return;
  final scale = math.max(rect.width / iw, rect.height / ih);
  final sw = rect.width / scale;
  final sh = rect.height / scale;
  canvas
    ..save()
    ..clipRRect((radius ?? BorderRadius.circular(r)).toRRect(rect))
    ..drawImageRect(image, Rect.fromLTWH((iw - sw) / 2, (ih - sh) / 2, sw, sh), rect, _imagePaint)
    ..restore();
}

void _circleImage(Canvas canvas, ui.Image image, Offset c, double d) {
  canvas
    ..save()
    ..clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: d / 2)));
  _imageCover(canvas, image, Rect.fromCircle(center: c, radius: d / 2));
  canvas.restore();
}

Color _colorOr(String? css, Color fallback) {
  final v = css?.trim() ?? '';
  final hex = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})$').firstMatch(v)?.group(1);
  if (hex == null) return fallback;
  final full = hex.length == 3 ? hex.split('').map((c) => '$c$c').join() : hex;
  return Color(int.parse('FF$full', radix: 16));
}

/// `meetifyy.app`: the host of the link, printed not linked.
String _siteLabel(String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  if (host.isEmpty) return 'meetifyy.app';
  return host.startsWith('www.') ? host.substring(4) : host;
}

/// The footer row: the post's counts on the left (posts only) and the site on
/// the right, one baseline, centred on [cy].
void _footer(Canvas canvas, String url, double cy, {String? stats, double left = _pad, double right = _w - _pad}) {
  final baseline = cy + (_metaSize * 0.36).roundToDouble();
  final style = _font(FontWeight.w500, _metaSize, _muted);
  if (stats != null) _text(canvas, stats, style, left, baseline);
  _text(canvas, _siteLabel(url), style, right, baseline, align: _Align.right);
}

/// A person's avatar, or the app's default glyph (blue disc, white head and
/// shoulders) when they have none or it did not load, as `UserAvatar` shows.
void _avatar(Canvas canvas, ui.Image? image, Offset c, double d) {
  if (image != null) return _circleImage(canvas, image, c, d);
  paintDefaultAvatarGlyph(canvas, Rect.fromCircle(center: c, radius: d / 2));
}

void _initial(Canvas canvas, String name, Offset c, double d) {
  final trimmed = name.trim();
  final letter = trimmed.isEmpty ? '?' : String.fromCharCode(trimmed.runes.first).toUpperCase();
  _text(canvas, letter, _font(FontWeight.w700, (d * 0.42).roundToDouble(), _surface), c.dx, c.dy + d * 0.02,
      align: _Align.center, base: _Base.middle);
}

/// Where the artwork sits in `logo_mark.png` (512 px square, transparent
/// padding around it), measured from its alpha channel.
const _logoArt = Rect.fromLTRB(159, 168, 354, 344);

// ── Post ──────────────────────────────────────────────────────────────────

_Layout _postLayout(PostStory model, Map<StoryImage, ui.Image> images) {
  final steps = <void Function(Canvas)>[];
  var y = _edge;
  const avatarD = 116.0;
  const x0 = _edge;
  const w = _w - _edge * 2;
  final headerY = y;
  const textX = _edge + avatarD + 24;
  // The Meetifyy mark sits in the top-right corner, right-aligned with the
  // content and centred on the avatar.
  const logoH = 64.0;
  const logoW = logoH * (354 - 159) / (344 - 168);
  const textW = _w - _edge - logoW - 28 - textX;
  steps.add((canvas) {
    _avatar(canvas, images[model.authorAvatar], Offset(_edge + avatarD / 2, headerY + avatarD / 2), avatarD);
    final logo = images[storyLogo];
    if (logo != null) {
      // Only the artwork is drawn: the asset pads it with empty space.
      final k = logo.width / 512;
      final src = Rect.fromLTRB(_logoArt.left * k, _logoArt.top * k, _logoArt.right * k, _logoArt.bottom * k);
      final dst = Rect.fromLTWH(_w - _edge - logoW, headerY + (avatarD - logoH) / 2, logoW, logoH);
      canvas.drawImageRect(logo, src, dst, _imagePaint);
    }
    final hasHandle = model.authorUsername.isNotEmpty;
    final nameStyle = _font(FontWeight.w700, _nameSize);
    _text(canvas, ellipsizeStory(model.authorName, textW, nameStyle), nameStyle, textX, headerY + (hasHandle ? 52 : 76));
    if (hasHandle) {
      final handle = _font(FontWeight.w400, _handleSize, _muted);
      _text(canvas, ellipsizeStory('@${model.authorUsername}', textW, handle), handle, textX, headerY + 100);
    }
  });
  y += avatarD + _headerGap;
  if (model.text.isEmpty) y += 10;

  // Pictures that loaded decide the collage; a broken photo is dropped, a
  // video stays as a plain tile with its play badge.
  final loaded = model.collage.images.where((i) => i.isVideo || images.containsKey(i)).toList();
  final collage = StoryCollage.of(loaded, moreBefore: model.collage.more);
  final hasMedia = collage.layout != null;

  if (model.text.isNotEmpty) {
    final lineHeight = (_bodySize * 1.45).roundToDouble();
    final body = _font(FontWeight.w400, _bodySize);
    final lines = wrapStoryLines(model.text, w, hasMedia || model.poll != null ? 5 : 14, body);
    final textY = y;
    steps.add((canvas) {
      for (var i = 0; i < lines.length; i++) {
        _text(canvas, lines[i], body, x0, textY + _bodySize + i * lineHeight);
      }
    });
    y += _bodySize + (lines.length - 1) * lineHeight + _gap;
  }
  if (hasMedia) y = _collageBlock(collage, images, y, steps, x0, w) + _gap;
  if (model.poll != null) y = _pollBlock(model.poll!, y, steps, x0, w) + _gap;

  final rowTop = y - _gap + _footerGap;
  final cy = rowTop + _statRow / 2;
  steps.add((canvas) => _footer(canvas, model.url, cy, stats: model.stats, left: x0, right: _w - _edge));
  y = rowTop + _statRow + _edge;
  return _Layout(y, (canvas) {
    for (final s in steps) {
      s(canvas);
    }
  });
}

double _pollBlock(StoryPoll poll, double startY, List<void Function(Canvas)> steps, double x0, double w) {
  var y = startY;
  if (poll.question.isNotEmpty) {
    final q = _font(FontWeight.w600, _bodySize);
    final lines = wrapStoryLines(poll.question, w, 3, q);
    final qy = y;
    final lh = (_bodySize * 1.4).roundToDouble();
    steps.add((canvas) {
      for (var i = 0; i < lines.length; i++) {
        _text(canvas, lines[i], q, x0, qy + _bodySize + i * lh);
      }
    });
    y += _bodySize + (lines.length - 1) * lh + 24;
  }
  const rowH = 92.0;
  const gap = 16.0;
  final pctW = poll.options.any((o) => o.pct != null) ? 120.0 : 0.0;
  for (final option in poll.options) {
    final ry = y;
    steps.add((canvas) {
      final row = Rect.fromLTWH(x0, ry, w, rowH);
      _fillRRect(canvas, row, 30, _soft);
      final pct = option.pct;
      if (pct != null && pct > 0) {
        canvas
          ..save()
          ..clipRRect(RRect.fromRectAndRadius(row, const Radius.circular(30)))
          ..drawRect(Rect.fromLTWH(x0, ry, w * pct / 100, rowH),
              Paint()..color = option.leading ? const Color(0xFFBFDBFE) : const Color(0xFFDBEAFE))
          ..restore();
      }
      final style = _font(option.leading ? FontWeight.w700 : FontWeight.w600, 34);
      _text(canvas, ellipsizeStory(option.text, w - 56 - pctW, style), style, x0 + 28, ry + rowH / 2 + 2, base: _Base.middle);
      if (pct != null) _text(canvas, '$pct%', style, x0 + w - 28, ry + rowH / 2 + 2, align: _Align.right, base: _Base.middle);
    });
    y += rowH + gap;
  }
  final summary = [
    if (poll.hiddenOptions > 0) '+${poll.hiddenOptions} more ${poll.hiddenOptions == 1 ? 'option' : 'options'}',
    poll.votesLabel,
  ].join('  ·  ');
  final sy = y;
  steps.add((canvas) => _text(canvas, summary, _font(FontWeight.w500, _metaSize - 2, _muted), x0, sy + 30));
  return y + 40;
}

double _collageBlock(StoryCollage collage, Map<StoryImage, ui.Image> images, double startY,
    List<void Function(Canvas)> steps, double x0, double w) {
  // One rounded frame split by thin gaps, as the post's media grid: only the
  // frame's outer corners are rounded.
  const gap = 8.0;
  const r = Radius.circular(40);
  final tiles = <(StoryImage, Rect, BorderRadius)>[];
  double height;
  switch (collage.layout!) {
    case CollageLayout.single:
      final only = collage.images[0];
      final img = images[only];
      final aspect = img != null ? img.width / img.height : (only.aspect ?? 16 / 9);
      // Between 16:9 landscape and 4:5 portrait; beyond, the centre is kept.
      final ratio = (1 / aspect).clamp(0.5625, 1.25);
      height = (w * ratio).roundToDouble();
      tiles.add((only, Rect.fromLTWH(x0, startY, w, height), const BorderRadius.all(r)));
    case CollageLayout.pair:
      final tw = (w - gap) / 2;
      height = 540;
      tiles
        ..add((collage.images[0], Rect.fromLTWH(x0, startY, tw, height), const BorderRadius.horizontal(left: r)))
        ..add((collage.images[1], Rect.fromLTWH(x0 + tw + gap, startY, tw, height), const BorderRadius.horizontal(right: r)));
    case CollageLayout.feature:
      final lw = ((w - gap) * 0.6).roundToDouble();
      final rw = w - gap - lw;
      height = 640;
      final rh = (height - gap) / 2;
      tiles
        ..add((collage.images[0], Rect.fromLTWH(x0, startY, lw, height), const BorderRadius.horizontal(left: r)))
        ..add((collage.images[1], Rect.fromLTWH(x0 + lw + gap, startY, rw, rh), const BorderRadius.only(topRight: r)))
        ..add((collage.images[2], Rect.fromLTWH(x0 + lw + gap, startY + rh + gap, rw, rh), const BorderRadius.only(bottomRight: r)));
    case CollageLayout.grid:
      final tw = (w - gap) / 2;
      const th = 400.0;
      height = th * 2 + gap;
      const corners = [
        BorderRadius.only(topLeft: r),
        BorderRadius.only(topRight: r),
        BorderRadius.only(bottomLeft: r),
        BorderRadius.only(bottomRight: r),
      ];
      for (var i = 0; i < collage.images.length; i++) {
        tiles.add((
          collage.images[i],
          Rect.fromLTWH(x0 + (i % 2) * (tw + gap), startY + (i ~/ 2) * (th + gap), tw, th),
          corners[i],
        ));
      }
  }
  steps.add((canvas) {
    for (var i = 0; i < tiles.length; i++) {
      final (ref, rect, radius) = tiles[i];
      final img = images[ref];
      if (img != null) {
        _imageCover(canvas, img, rect, 0, radius);
      } else {
        // A video whose poster did not load.
        canvas.drawRRect(radius.toRRect(rect), Paint()..color = const Color(0xFF1E293B));
      }
      final more = i == tiles.length - 1 && collage.more > 0;
      if (more) {
        canvas.drawRRect(radius.toRRect(rect), Paint()..color = const Color.fromRGBO(15, 23, 42, 0.55));
        _text(canvas, '+${collage.more}', _font(FontWeight.w700, 76, _surface), rect.center.dx, rect.center.dy,
            align: _Align.center, base: _Base.middle);
      } else if (ref.isVideo) {
        _playBadge(canvas, rect.center, math.min(132, rect.shortestSide * 0.36));
      }
    }
  });
  return startY + height;
}

/// The video's play badge: a dark translucent disc with a white triangle.
void _playBadge(Canvas canvas, Offset c, double d) {
  canvas.drawCircle(c, d / 2, Paint()..color = const Color.fromRGBO(15, 23, 42, 0.55));
  final t = d * 0.34;
  final path = Path()
    ..moveTo(c.dx - t * 0.38, c.dy - t / 2)
    ..lineTo(c.dx + t * 0.56, c.dy)
    ..lineTo(c.dx - t * 0.38, c.dy + t / 2)
    ..close();
  canvas.drawPath(path, Paint()..color = _surface);
}

// ── Profile and community ─────────────────────────────────────────────────

_Layout _identityLayout(IdentityStory model, Map<StoryImage, ui.Image> images) {
  final steps = <void Function(Canvas)>[];
  const coverH = 300.0;
  const avatarD = 168.0;
  const ring = 10.0;
  final square = model.squareAvatar;
  const avatarCx = _edge + avatarD / 2;
  final avatarCy = square ? coverH + 24 : coverH;

  steps.add((canvas) {
    const coverRect = Rect.fromLTWH(0, 0, _w, coverH);
    const coverRadius = BorderRadius.only(topLeft: Radius.circular(_cardRadius), topRight: Radius.circular(_cardRadius));
    final coverImage = model.cover.image == null ? null : images[model.cover.image];
    if (coverImage != null) {
      _imageCover(canvas, coverImage, coverRect, 0, coverRadius);
    } else {
      // A preset or CSS cover, painted by the profile screen's own code.
      canvas
        ..save()
        ..clipRRect(coverRadius.toRRect(coverRect));
      if (!paintCssCover(canvas, coverRect, model.cover.css)) {
        // No cover: the app's light empty-cover gradient.
        canvas.drawRect(
          coverRect,
          Paint()
            ..shader = ui.Gradient.linear(
                coverRect.topLeft, coverRect.bottomRight, const [Color(0xFFECF1F6), Color(0xFFC8D3DB)]),
        );
      }
      canvas.restore();
    }

    final avatarImage = model.avatar == null ? null : images[model.avatar];
    final fill = _colorOr(model.avatarColor, _brand);
    if (square) {
      final box = Rect.fromCenter(center: Offset(avatarCx, avatarCy), width: avatarD, height: avatarD);
      _fillRRect(canvas, box.inflate(ring), (avatarD + ring * 2) * 0.28, _surface);
      if (avatarImage != null) {
        _imageCover(canvas, avatarImage, box, avatarD * 0.28);
      } else {
        _fillRRect(canvas, box, avatarD * 0.28, fill);
        _initial(canvas, model.name, Offset(avatarCx, avatarCy), avatarD);
      }
      return;
    }
    canvas.drawCircle(Offset(avatarCx, avatarCy), avatarD / 2 + ring, Paint()..color = _surface);
    _avatar(canvas, avatarImage, Offset(avatarCx, avatarCy), avatarD);
  });

  const textX = _edge + avatarD + ring + 24;
  const textW = _w - _edge - textX;
  var nameSize = 44.0;
  if (_measure(model.name, _font(FontWeight.w700, nameSize)) > textW) nameSize = 38;
  final nameStyle = _font(FontWeight.w700, nameSize);
  final nameLines = wrapStoryLines(model.name, textW, 2, nameStyle);
  final nameLH = (nameSize * 1.2).roundToDouble();
  const textTop = coverH + 26;
  final metaSize = square ? 28.0 : _handleSize;
  final metaLines = [model.subtitle, if (square) model.description].where((s) => s.isNotEmpty).toList();
  final metaBase = textTop + nameSize + (nameLines.length - 1) * nameLH + metaSize + 12;
  steps.add((canvas) {
    for (var i = 0; i < nameLines.length; i++) {
      _text(canvas, nameLines[i], nameStyle, textX, textTop + nameSize + i * nameLH);
    }
    final meta = _font(FontWeight.w400, metaSize, _muted);
    for (var i = 0; i < metaLines.length; i++) {
      _text(canvas, ellipsizeStory(metaLines[i], textW, meta), meta, textX, metaBase + i * (metaSize + 10));
    }
  });
  final textBottom = metaLines.isNotEmpty
      ? metaBase + (metaLines.length - 1) * (metaSize + 10) + 10
      : textTop + nameSize + (nameLines.length - 1) * nameLH + 10;
  var y = math.max(avatarCy + avatarD / 2 + ring, textBottom) + 28;
  final cy = y + _statRow / 2 - 6;
  steps.add((canvas) => _footer(canvas, model.url, cy, left: _edge, right: _w - _edge));
  y = cy + _statRow / 2 + _edge;
  return _Layout(y, (canvas) {
    for (final s in steps) {
      s(canvas);
    }
  });
}

// ── Activity ──────────────────────────────────────────────────────────────

/// The chat's activity card (ActivityPreviewCard) scaled from 270 CSS px to
/// the card width, with the footer row added beneath.
_Layout _activityLayout(ActivityStory model, Map<StoryImage, ui.Image> images) {
  const s = _w / 270;
  double px(double v) => (v * s).roundToDouble();
  final margin = px(8);
  final coverW = _w - margin * 2;
  final coverH = px(230);
  final rowTop = margin + coverH;
  final rowH = px(84);
  final radius = px(22);
  final footerH = _statRow + px(8);
  final height = rowTop + rowH + footerH;

  return _Layout(height, (canvas) {
    final card = Rect.fromLTWH(0, 0, _w, height);
    _fillRRect(canvas, card, radius, const Color(0xFFF2F2F5));
    canvas.drawRRect(
      RRect.fromRectAndRadius(card.deflate(1.5), Radius.circular(radius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color.fromRGBO(0, 0, 0, 0.08),
    );
    final coverRect = Rect.fromLTWH(margin, margin, coverW, coverH);
    final cover = images[model.image];
    if (cover != null) {
      _imageCover(canvas, cover, coverRect, px(16));
    } else {
      _fillRRect(canvas, coverRect, px(16), _bandFill);
    }

    // Calendar tile: a red month band over a light day face.
    final calW = px(44);
    final calH = px(46);
    final calX = px(12);
    final calY = rowTop + (rowH - calH) / 2;
    final cal = Rect.fromLTWH(calX, calY, calW, calH);
    final bandH = px(14);
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(cal, Radius.circular(px(12))))
      ..drawRect(
        cal,
        Paint()
          ..shader = ui.Gradient.linear(cal.topLeft, cal.bottomRight, const [
            Color(0xFFFFFFFF),
            Color(0xFFF8FAFC),
            Color(0xFFE2E8F0),
            Color(0xFFCBD5E1),
          ], const [0, 0.35, 0.7, 1]),
      )
      ..drawRect(
        Rect.fromLTWH(calX, calY, calW, bandH),
        Paint()
          ..shader = ui.Gradient.linear(
              Offset(calX, calY), Offset(calX + calW, calY + bandH), const [Color(0xFFEF4444), Color(0xFFE11D48)]),
      )
      ..restore();
    _text(canvas, model.month, _font(FontWeight.w700, px(9.3), _surface), calX + calW / 2, calY + bandH / 2 + px(1),
        align: _Align.center, base: _Base.middle);
    _text(canvas, model.day, _font(FontWeight.w800, px(17.3)), calX + calW / 2, calY + bandH + (calH - bandH) / 2 + px(1),
        align: _Align.center, base: _Base.middle);

    // Title (two lines), "Mon D • time", then the location.
    final infoX = calX + calW + px(10);
    final infoW = _w - infoX - px(12);
    final titleStyle = _font(FontWeight.w700, px(14.4), const Color(0xFF18181B));
    final titleLines = wrapStoryLines(model.title, infoW, 2, titleStyle);
    final titleLH = px(14.4 * 1.25);
    final metaSize = px(11.84);
    final blockH = titleLines.length * titleLH +
        px(2) +
        metaSize * 1.3 +
        (model.location.isNotEmpty ? px(3) + metaSize * 1.3 : 0);
    var ty = rowTop + (rowH - blockH) / 2;
    for (var i = 0; i < titleLines.length; i++) {
      _text(canvas, titleLines[i], titleStyle, infoX, ty + i * titleLH, base: _Base.top);
    }
    ty += titleLines.length * titleLH + px(2) + px(3);
    final meta = _font(FontWeight.w500, metaSize, const Color(0xFF71717A));
    _text(canvas, ellipsizeStory(model.meta, infoW, meta), meta, infoX, ty, base: _Base.top);
    if (model.location.isNotEmpty) {
      ty += metaSize * 1.3 + px(3);
      final pin = px(13);
      _pin(canvas, infoX, ty - px(1), pin);
      _text(canvas, ellipsizeStory(model.location, infoW - pin - px(4), meta), meta, infoX + pin + px(4), ty, base: _Base.top);
    }
    _footer(canvas, model.url, rowTop + rowH + _statRow / 2 - 4, left: px(12), right: _w - px(12));
  });
}

/// The MapPin glyph (lucide geometry), stroked at [size].
void _pin(Canvas canvas, double x, double y, double size) {
  final k = size / 24;
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2 * k
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = const Color.fromRGBO(113, 113, 122, 0.8);
  canvas
    ..save()
    ..translate(x, y)
    ..scale(k);
  final path = Path()
    ..moveTo(20, 10)
    ..cubicTo(20, 14.993, 14.461, 20.193, 12.601, 21.799)
    ..arcToPoint(const Offset(11.399, 21.799), radius: const Radius.circular(1), clockwise: false)
    ..cubicTo(9.539, 20.193, 4, 14.993, 4, 10)
    ..arcToPoint(const Offset(20, 10), radius: const Radius.circular(8));
  paint.strokeWidth = 2;
  canvas
    ..drawPath(path, paint)
    ..drawCircle(const Offset(12, 10), 3, paint)
    ..restore();
}
