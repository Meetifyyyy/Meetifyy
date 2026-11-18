import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/lifecycle/app_idle.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';

/// The communities the user has joined (useMyCommunities): fetched once the
/// app is idle, or sooner when the drawer's box is touched ([prime]); fresh
/// for two minutes, after which [prime] fetches again. Left communities are
/// filtered out (the join/leave intent registry arrives with P8).
@immutable
class MyCommunitiesState {
  const MyCommunitiesState({this.communities = const [], this.loading = false, this.loadedAt});

  final List<CommunitySummary> communities;

  /// The first fetch is under way (the box shows no "none yet" meanwhile).
  final bool loading;
  final DateTime? loadedAt;
}

final myCommunitiesProvider = NotifierProvider<MyCommunities, MyCommunitiesState>(MyCommunities.new);

class MyCommunities extends Notifier<MyCommunitiesState> {
  static const staleAfter = Duration(minutes: 2);

  Future<void>? _inFlight;

  @override
  MyCommunitiesState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _inFlight = null;
    if (userId == null) return const MyCommunitiesState();
    unawaited(ref.read(appIdleProvider.future).then((_) => prime()));
    return const MyCommunitiesState();
  }

  /// Fetches unless a fresh answer is at hand or one is on its way.
  Future<void> prime() {
    if (!ref.mounted) return Future.value();
    final loadedAt = state.loadedAt;
    if (loadedAt != null && DateTime.now().difference(loadedAt) < staleAfter) return Future.value();
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    if (state.loadedAt == null) state = MyCommunitiesState(communities: state.communities, loading: true);
    try {
      final list = await ref.read(apiProvider).communities.mine();
      if (!ref.mounted) return;
      state = MyCommunitiesState(communities: [for (final c in list) if (c.isJoined) c], loadedAt: DateTime.now());
    } on ApiFailure {
      if (!ref.mounted) return;
      state = MyCommunitiesState(communities: state.communities, loadedAt: state.loadedAt);
    }
  }
}
