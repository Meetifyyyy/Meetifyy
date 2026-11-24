import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import 'affiliation_controller.dart';

@immutable
class CampusCommunitiesState {
  const CampusCommunitiesState({
    this.search = '',
    this.communities = const <CommunitySummary>[],
    this.loading = false,
    this.hasFetched = false,
    this.error,
  });

  final String search;
  final List<CommunitySummary> communities;
  final bool loading;
  final bool hasFetched;
  final Object? error;
}

final campusCommunitiesProvider = NotifierProvider<
    CampusCommunitiesController, CampusCommunitiesState>(
  CampusCommunitiesController.new,
);

/// Searchable list of communities scoped to the user's campus.
class CampusCommunitiesController extends Notifier<CampusCommunitiesState> {
  Timer? _debounce;
  int _generation = 0;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  CampusCommunitiesState build() {
    ref.watch(
      sessionControllerProvider.select((s) => (s.user?.id, s.user?.collegeId)),
    );
    ref.watch(
      campusAffiliationProvider.select(
        (s) => s.status?.affiliation?.isActive,
      ),
    );
    ref.onDispose(() {
      _debounce?.cancel();
      _debounce = null;
    });
    _debounce?.cancel();
    _generation++;
    return const CampusCommunitiesState();
  }

  Future<void> ensureLoaded() async {
    if (!ref.mounted || state.hasFetched || state.loading) return;
    await _load();
  }

  Future<void> refresh() => _load();

  void setSearch(String query) {
    if (query == state.search) return;
    state = CampusCommunitiesState(
      search: query,
      communities: state.communities,
      loading: true,
      hasFetched: state.hasFetched,
    );
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (ref.mounted) unawaited(_load());
    });
  }

  Future<void> _load() async {
    final gen = ++_generation;
    state = CampusCommunitiesState(
      search: state.search,
      communities: state.communities,
      loading: true,
      hasFetched: state.hasFetched,
    );
    try {
      final list = await _api.communities.campus(
        limit: 50,
        search: state.search,
      );
      if (!ref.mounted || gen != _generation) return;
      state = CampusCommunitiesState(
        search: state.search,
        communities: List.unmodifiable(list),
        loading: false,
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = CampusCommunitiesState(
        search: state.search,
        communities: state.communities,
        loading: false,
        hasFetched: state.hasFetched,
        error: error,
      );
    }
  }
}
