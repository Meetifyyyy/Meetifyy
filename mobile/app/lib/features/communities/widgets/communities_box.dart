import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/my_communities.dart';
import 'community_avatar.dart';

/// The collapsible list of joined communities (layout/CommunitiesBox.jsx), as
/// the drawer shows it: a soft panel (radius 16, 8 px padding) with a
/// "COMMUNITIES" header whose chevron turns over 0.25 s; opening grows the
/// list (0.25 s ease-out) while it fades in (0.2 s). Rows are the community's
/// 28 px icon and name; then "Explore communities" (or "All communities"
/// once any are joined). Touching the header fetches the list if it is stale.
class CommunitiesBox extends ConsumerStatefulWidget {
  const CommunitiesBox({super.key, required this.onCommunity, required this.onAll});

  /// A community row (`/communities/:id`).
  final ValueChanged<CommunitySummary> onCommunity;

  /// The footer link: true when the user has joined any (`/communities`),
  /// false for the explore tab (`/communities?tab=explore`).
  final ValueChanged<bool> onAll;

  @override
  ConsumerState<CommunitiesBox> createState() => _CommunitiesBoxState();
}

class _CommunitiesBoxState extends ConsumerState<CommunitiesBox> {
  bool _open = false;

  void _prime() => unawaited(ref.read(myCommunitiesProvider.notifier).prime());

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(myCommunitiesProvider);
    final communities = state.communities;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final quarter = reduce ? Duration.zero : const Duration(milliseconds: 250);

    final header = Pressable(
      onTap: () {
        _prime();
        setState(() => _open = !_open);
      },
      onPressDown: _prime,
      pressedScale: 1,
      pressedOpacity: 1,
      semanticLabel: 'Communities',
      child: Semantics(
        expanded: _open,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'COMMUNITIES',
                  style: MeetifyyFonts.interStyle(size: 14.4, weight: FontWeight.w600, color: colors.iconBase),
                ),
              ),
              AnimatedRotation(
                turns: _open ? -0.5 : 0,
                duration: quarter,
                curve: Curves.ease,
                child: MeetifyyIcon(MeetifyyIcons.chevronDown, size: 16, color: colors.iconBase),
              ),
            ],
          ),
        ),
      ),
    );

    final rows = <Widget>[
      for (final c in communities)
        _Row(
          onTap: () => widget.onCommunity(c),
          child: Row(
            children: [
              CommunityAvatar(community: c, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(size: 13.6, weight: FontWeight.w600, color: colors.iconBase),
                ),
              ),
            ],
          ),
        ),
      if (!state.loading && communities.isEmpty)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            'You haven’t joined any yet',
            style: MeetifyyFonts.interStyle(size: 12.8, color: colors.textMuted),
          ),
        ),
      Container(
        margin: const EdgeInsets.only(top: 4),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: colors.borderLight))),
        child: _Row(
          onTap: () => widget.onAll(communities.isNotEmpty),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
          child: Row(
            children: [
              MeetifyyIcon(MeetifyyIcons.users, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Text(
                communities.isNotEmpty ? 'All communities' : 'Explore communities',
                style: MeetifyyFonts.interStyle(size: 13.6, weight: FontWeight.w600, color: colors.primary),
              ),
            ],
          ),
        ),
      ),
    ];

    return CustomPaint(
      painter: GlassPainter(
        spec: GlassSpec.of(GlassTone.neutral, colors),
        shape: GlassShape.pill,
        radius: Radii.lg,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        resizable: true,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.lg),
        child: Padding(
          // 8 px content padding + 1 px glass hairline inset.
          padding: const EdgeInsets.all(9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              // grid-template-rows 0fr → 1fr (0.25 s ease-out) with the opacity
              // (0.2 s ease-out); closed, the list is out of the tab order.
              ClipRect(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: _open ? 1 : 0),
                  duration: quarter,
                  curve: Curves.easeOut,
                  builder: (context, grow, child) => Align(
                    alignment: Alignment.topCenter,
                    heightFactor: grow,
                    child: child,
                  ),
                  child: AnimatedOpacity(
                    opacity: _open ? 1 : 0,
                    duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    child: ExcludeFocus(
                      excluding: !_open,
                      child: IgnorePointer(
                        ignoring: !_open,
                        child: ExcludeSemantics(
                          excluding: !_open,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < rows.length; i++) ...[
                                if (i > 0 && i < rows.length - 1) const SizedBox(height: 4),
                                rows[i],
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tappable row: radius 12, the light border colour while pressed.
class _Row extends StatelessWidget {
  const _Row({required this.onTap, required this.child, this.padding = const EdgeInsets.all(8)});

  final VoidCallback onTap;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: pressed ? colors.borderLight : const Color(0x00000000),
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: child,
      ),
    );
  }
}
