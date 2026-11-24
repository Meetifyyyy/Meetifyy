import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../application/affiliation_controller.dart';
import 'campus_skeleton.dart';
import 'join_flow.dart';

/// Shared access gate wrapping `/campus/directory`, `/campus/communities`,
/// `/campus/events*`, and `/campus/confessions*` (`CampusAffiliationGate.jsx`).
class CampusAffiliationGate extends ConsumerStatefulWidget {
  const CampusAffiliationGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CampusAffiliationGate> createState() =>
      _CampusAffiliationGateState();
}

class _CampusAffiliationGateState extends ConsumerState<CampusAffiliationGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(campusAffiliationProvider.notifier).ensureLoaded());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final aff = ref.watch(campusAffiliationProvider);
    final online = ref.watch(onlineProvider);

    final active = aff.isActiveFor(user);
    if (active) return widget.child;

    if (aff.loading && !aff.hasFetched) {
      if (!online) {
        return const OfflineScreen(
          message: 'Campus will load when you are back online.',
        );
      }
      return const CampusHubSkeleton();
    }

    if (!online && !aff.hasFetched) {
      return const OfflineScreen(
        message: 'Campus will load when you are back online.',
      );
    }

    return CampusJoinFlow(
      pending: aff.pending,
    );
  }
}
