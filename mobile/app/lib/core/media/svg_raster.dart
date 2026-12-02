import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';

import 'gpu_readback.dart';

/// SVG pictures for an image pipeline that decodes only raster formats: the
/// SVG is drawn into a PNG of [svgRasterSide] on its longer side each time it
/// is loaded, checked against a second drawing (gpu_readback.dart). The SVG
/// is what is cached, never the drawing. Dicebear avatars do not come here:
/// they load Dicebear's own PNG (MediaRefs.dicebearPng). The web draws SVG
/// with the browser's own renderer.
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
/// opening an avatar grid does not stall animations. Unchecked: the app uses
/// [rasterizeSvgVerified] or [rasterizeSvg], never this picture as it is.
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

/// An SVG document as a [ui.Image] for the screen, [side] pixels on its
/// longer side: drawn twice and checked (gpu_readback.dart), then made from
/// the checked pixels, so a faulty GPU cannot show another picture here.
Future<ui.Image> rasterizeSvgVerified(Uint8List bytes, {int side = svgRasterSide}) async {
  final pixels = await renderVerified(() => rasterizeSvgToImage(bytes, side: side));
  return imageFromPixels(pixels);
}

/// Draws an SVG document into PNG bytes, [side] pixels on its longer side
/// (aspect kept), checked as above. Throws if the document cannot be drawn.
Future<Uint8List> rasterizeSvg(Uint8List bytes, {int side = svgRasterSide}) async {
  final out = await renderVerifiedPng(() => rasterizeSvgToImage(bytes, side: side));
  return out.png;
}
