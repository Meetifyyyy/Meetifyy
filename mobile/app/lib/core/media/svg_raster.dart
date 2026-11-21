import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';

/// SVG pictures (Dicebear avatars are SVG; so are generated placeholders) for
/// an image pipeline that decodes only raster formats: the SVG is drawn once,
/// as soon as it is fetched, into a PNG of [svgRasterSide] on its longer side,
/// and the PNG is what is cached on disk and decoded from then on. The web
/// draws these with the browser's own SVG renderer.
const int svgRasterSide = 512;

class _AsyncSemaphore {
  _AsyncSemaphore(this.maxConcurrent);

  final int maxConcurrent;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() action) async {
    if (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      await waiter.future;
    }
    _active++;
    try {
      return await action();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }
}

final _svgSemaphore = _AsyncSemaphore(2);

/// True when [bytes] are an SVG document (after a byte-order mark,
/// whitespace, an XML declaration or comments).
bool looksLikeSvg(Uint8List bytes) {
  final head = utf8.decode(bytes.length > 512 ? bytes.sublist(0, 512) : bytes, allowMalformed: true);
  final text = head.replaceFirst('﻿', '').trimLeft().toLowerCase();
  if (text.startsWith('<svg')) return true;
  return (text.startsWith('<?xml') || text.startsWith('<!--') || text.startsWith('<!doctype svg')) &&
      text.contains('<svg');
}

/// Draws an SVG document directly into a GPU-backed [ui.Image], [side] pixels
/// on its longer side (aspect kept), bounded by a 2-slot rasterization queue so
/// opening an avatar grid does not stall animations.
Future<ui.Image> rasterizeSvgToImage(Uint8List bytes, {int side = svgRasterSide}) {
  return _svgSemaphore.run(() async {
    final info = await vg.loadPicture(SvgBytesLoader(bytes), null);
    ui.Picture? picture;
    try {
      final size = info.size;
      final longer = math.max(size.width, size.height);
      if (!(longer > 0)) throw const FormatException('SVG without a size');
      final scale = side / longer;
      final width = math.max(1, (size.width * scale).round());
      final height = math.max(1, (size.height * scale).round());
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..scale(scale)
        ..drawPicture(info.picture);
      picture = recorder.endRecording();
      return await picture.toImage(width, height);
    } finally {
      picture?.dispose();
      info.picture.dispose();
    }
  });
}

/// Draws an SVG document into PNG bytes, [side] pixels on its longer side
/// (aspect kept). Throws if the document cannot be drawn.
Future<Uint8List> rasterizeSvg(Uint8List bytes, {int side = svgRasterSide}) async {
  final image = await rasterizeSvgToImage(bytes, side: side);
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw const FormatException('SVG could not be encoded');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}
