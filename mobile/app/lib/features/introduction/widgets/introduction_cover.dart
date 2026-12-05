import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/preview_media.dart';

/// Decodes the first slide's pictures, for a screen that leads to it.
void precacheIntroduction(BuildContext context) => unawaited(introductionPicturesReady(context));

/// [precacheIntroduction], finishing when the first slide's pictures are decoded.
Future<void> introductionPicturesReady(BuildContext context) => Future.wait([
      for (final name in const ['students-group', 'university', 'chat-bubble'])
        precacheImage(AssetImage('$introductionAssets$name.webp'), context, onError: (_, _) {}),
    ]);

/// Fades the app's plain background in over the screen that leads to the
/// introduction, which comes out of that same background. It leaves with the
/// pages the introduction replaces.
Future<void> coverForIntroduction(BuildContext context) async {
  if (MediaQuery.disableAnimationsOf(context)) return;
  const duration = Duration(milliseconds: 280);
  final entry = OverlayEntry(
    builder: (context) => TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Curves.easeOut,
      builder: (context, shown, child) => Opacity(opacity: shown, child: child),
      child: ColoredBox(color: context.colors.bgMain, child: const SizedBox.expand()),
    ),
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
  await Future<void>.delayed(duration);
}
