import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/network/saved_copies.dart';
import '../../../core/session/session_controller.dart';
import 'affiliation_controller.dart';

@immutable
class CampusHubState {
  const CampusHubState({
    this.users = const <CampusUserItem>[],
    this.communities = const <CommunitySummary>[],
    this.activities = const <CampusActivityPreview>[],
    this.loadingUsers = false,
    this.loadingCommunities = false,
    this.loadingActivities = false,
    this.hasLoaded = false,
  });

  final List<CampusUserItem> users;
  final List<CommunitySummary> communities;
  final List<CampusActivityPreview> activities;
  final bool loadingUsers;
  final bool loadingCommunities;
  final bool loadingActivities;
  final bool hasLoaded;

  bool get hasAnyContent =>
      users.isNotEmpty || communities.isNotEmpty || activities.isNotEmpty;
}

final campusHubProvider =
    NotifierProvider<CampusHubController, CampusHubState>(
  CampusHubController.new,
);

/// Loads "you may know", "discover communities", and "campus activities" for `/campus`.
class CampusHubController extends Notifier<CampusHubState> {
  Future<void>? _inFlight;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  CampusHubState build() {
    ref.watch(
      sessionControllerProvider.select((s) => (s.user?.id, s.user?.collegeId)),
    );
    ref.watch(
      campusAffiliationProvider.select(
        (s) => s.status?.affiliation?.isActive,
      ),
    );
    ref.listen<bool>(onlineProvider, (prev, next) {
      // Back online: fill an empty hub, or replace what the saved copy showed.
      if (prev == false && next == true && (!state.hasAnyContent || _shownSavedCopy())) {
        // A load still running started while offline, so its answers may be
        // the saved copy: refresh() would hand that same load back. Read
        // again once it is done.
        final running = _inFlight;
        unawaited(running == null ? refresh() : running.whenComplete(refresh));
      }
    });
    _inFlight = null;
    return const CampusHubState();
  }

  bool _shownSavedCopy() {
    final saved = ref.read(savedCopiesProvider);
    return saved.contains('/api/communities/campus') || saved.contains('/api/activities');
  }

  Future<void> ensureLoaded() {
    if (!ref.mounted) return Future.value();
    if (state.hasLoaded) return Future.value();
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  Future<void> refresh() {
    if (!ref.mounted) return Future.value();
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  Future<void> _load() async {
    final user = ref.read(sessionControllerProvider).user;
    final aff = ref.read(campusAffiliationProvider);
    if (user == null || !aff.isActiveFor(user)) return;

    state = CampusHubState(
      users: state.users,
      communities: state.communities,
      activities: state.activities,
      loadingUsers: true,
      loadingCommunities: true,
      loadingActivities: true,
      hasLoaded: state.hasLoaded,
    );

    final usersF = _api.campus
        .getCampusUsers(limit: 50, offset: 0)
        .catchError((Object _) => const <CampusUserItem>[]);
    final communitiesF = _api.communities
        .campus(limit: 20, offset: 0)
        .catchError((Object _) => const <CommunitySummary>[]);
    final activitiesF = _api.campus
        .getCampusActivitiesPreview(limit: 4)
        .catchError((Object _) => const <CampusActivityPreview>[]);

    final (users, communities, activities) =
        await (usersF, communitiesF, activitiesF).wait;
    if (!ref.mounted) return;

    state = CampusHubState(
      users: List.unmodifiable([
        for (final u in users)
          if (u.id != user.id) u,
      ]),
      communities: List.unmodifiable(communities),
      activities: List.unmodifiable(activities.take(4)),
      loadingUsers: false,
      loadingCommunities: false,
      loadingActivities: false,
      hasLoaded: true,
    );
  }
}
