import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/connectivity.dart';
import '../../core/network/offline_guard.dart';

/// A screen's pull-to-refresh (shared/components/PullToRefresh.jsx): the
/// design system's [PullToRefresh] with the app's online status. Offline, a
/// pull that would refresh shows the centred "You're offline" notice (D-069)
/// and leaves the content as it is; with [quietOffline] (a screen showing
/// saved content, the web's `data-offline-quiet`: Home's feed) it only
/// settles.
///
/// One per screen, around its primary scroll view. See
/// mobile/docs/reference/pull-to-refresh.md.
class AppPullToRefresh extends ConsumerWidget {
  const AppPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.enabled = true,
    this.surface = PullSurface.canvas,
    this.controller,
    this.quietOffline = false,
    this.topOffset = 0,
    this.ringGap = 0,
    this.ringDisc = false,
    this.moveContent = true,
  });

  /// See [PullToRefresh.moveContent].
  final bool moveContent;

  /// See [PullToRefresh.ringDisc].
  final bool ringDisc;

  final Future<void> Function() onRefresh;
  final Widget child;
  final bool enabled;
  final PullSurface surface;
  final PullToRefreshController? controller;
  final bool quietOffline;
  final double topOffset;

  /// Extra room between the ring and the content; see [PullToRefresh.ringGap].
  final double ringGap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PullToRefresh(
      onRefresh: onRefresh,
      enabled: enabled,
      surface: surface,
      controller: controller,
      topOffset: topOffset,
      ringGap: ringGap,
      ringDisc: ringDisc,
      moveContent: moveContent,
      isOnline: () => ref.read(onlineProvider),
      onOffline: quietOffline ? null : () => ref.read(offlineGuardProvider).refuseOffline(),
      child: child,
    );
  }
}
