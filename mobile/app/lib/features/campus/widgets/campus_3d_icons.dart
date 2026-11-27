import 'package:flutter/widgets.dart';

/// The four Campus places' 3D icons (owner's artwork, 2026-11-27): a calendar
/// with a ticket (Events), a masked letter in an envelope (Confessions), a
/// group in a ring (Communities) and a ghost (Activities).
///
/// Stored as 288 px WebP with alpha in `assets/images/campus/`: trimmed to the
/// artwork, square, enough for the largest use (84 dp at 2.75x) and about
/// 15 KB each. Decoded at the size drawn ([Image.cacheWidth]).
enum Campus3DKind {
  ticket('assets/images/campus/campus_events_3d.webp'),
  bubble('assets/images/campus/campus_confessions_3d.webp'),
  people('assets/images/campus/campus_communities_3d.webp'),
  bolt('assets/images/campus/campus_activities_3d.webp'),

  /// Instant Match on Crew: two people and a bolt (owner's artwork, 2026-11-27).
  match('assets/images/campus/crew_instant_match_3d.webp');

  const Campus3DKind(this.asset);

  final String asset;
}

class Campus3DIcon extends StatelessWidget {
  const Campus3DIcon(this.kind, {super.key, this.size = 56});

  final Campus3DKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return Image.asset(
      kind.asset,
      width: size,
      height: size,
      cacheWidth: px,
      cacheHeight: px,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    );
  }
}
