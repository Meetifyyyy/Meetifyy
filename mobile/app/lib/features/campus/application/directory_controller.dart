import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import 'affiliation_controller.dart';

const int _directoryPageSize = 30;

@immutable
class DirectoryState {
  const DirectoryState({
    this.search = '',
    this.course = 'All',
    this.year = 'All',
    this.users = const <DirectoryUser>[],
    this.nextCursor,
    this.loading = false,
    this.loadingMore = false,
    this.hasFetched = false,
    this.error,
  });

  final String search;
  final String course;
  final String year;
  final List<DirectoryUser> users;
  final String? nextCursor;
  final bool loading;
  final bool loadingMore;
  final bool hasFetched;
  final Object? error;

  bool get hasNextPage => nextCursor != null && nextCursor!.isNotEmpty;
}

final directoryProvider = NotifierProvider<DirectoryController, DirectoryState>(
  DirectoryController.new,
);

/// Cursor-paginated Student Directory (`GET /api/users/directory`).
class DirectoryController extends Notifier<DirectoryState> {
  Timer? _debounce;
  int _generation = 0;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  DirectoryState build() {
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
    return const DirectoryState();
  }

  Future<void> ensureLoaded() async {
    if (!ref.mounted || state.hasFetched || state.loading) return;
    await _fetchFirstPage();
  }

  Future<void> refresh() => _fetchFirstPage();

  void setSearch(String query) {
    if (query == state.search) return;
    state = DirectoryState(
      search: query,
      course: state.course,
      year: state.year,
      users: state.users,
      nextCursor: state.nextCursor,
      loading: true,
      hasFetched: state.hasFetched,
    );
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (ref.mounted) unawaited(_fetchFirstPage());
    });
  }

  void setCourse(String nextCourse) {
    if (nextCourse == state.course) return;
    _debounce?.cancel();
    state = DirectoryState(
      search: state.search,
      course: nextCourse,
      year: state.year,
      loading: true,
    );
    unawaited(_fetchFirstPage());
  }

  void setYear(String nextYear) {
    if (nextYear == state.year) return;
    _debounce?.cancel();
    state = DirectoryState(
      search: state.search,
      course: state.course,
      year: nextYear,
      loading: true,
    );
    unawaited(_fetchFirstPage());
  }

  Future<void> _fetchFirstPage() async {
    final gen = ++_generation;
    state = DirectoryState(
      search: state.search,
      course: state.course,
      year: state.year,
      users: state.users,
      nextCursor: state.nextCursor,
      loading: true,
      hasFetched: state.hasFetched,
    );
    try {
      final page = await _api.campus.getDirectory(
        search: state.search,
        course: state.course,
        year: state.year == 'All' ? null : int.tryParse(state.year),
        limit: _directoryPageSize,
      );
      if (!ref.mounted || gen != _generation) return;
      state = DirectoryState(
        search: state.search,
        course: state.course,
        year: state.year,
        users: page.users,
        nextCursor: page.nextCursor,
        loading: false,
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = DirectoryState(
        search: state.search,
        course: state.course,
        year: state.year,
        users: state.users,
        nextCursor: state.nextCursor,
        loading: false,
        hasFetched: state.hasFetched,
        error: error,
      );
    }
  }

  Future<void> loadMore() async {
    if (!ref.mounted || state.loading || state.loadingMore || !state.hasNextPage) {
      return;
    }
    final gen = _generation;
    state = DirectoryState(
      search: state.search,
      course: state.course,
      year: state.year,
      users: state.users,
      nextCursor: state.nextCursor,
      loading: false,
      loadingMore: true,
      hasFetched: state.hasFetched,
    );
    try {
      final page = await _api.campus.getDirectory(
        search: state.search,
        course: state.course,
        year: state.year == 'All' ? null : int.tryParse(state.year),
        limit: _directoryPageSize,
        cursor: state.nextCursor,
      );
      if (!ref.mounted || gen != _generation) return;
      final seen = {for (final u in state.users) u.id};
      final appended = [
        ...state.users,
        for (final u in page.users)
          if (seen.add(u.id)) u,
      ];
      state = DirectoryState(
        search: state.search,
        course: state.course,
        year: state.year,
        users: List.unmodifiable(appended),
        nextCursor: page.nextCursor,
        loading: false,
        loadingMore: false,
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = DirectoryState(
        search: state.search,
        course: state.course,
        year: state.year,
        users: state.users,
        nextCursor: state.nextCursor,
        loading: false,
        loadingMore: false,
        hasFetched: state.hasFetched,
        error: error,
      );
    }
  }

  /// Self-card matches `DirectoryPage.jsx` `showCurrentUserCard`.
  DirectoryUser? selfCardMatchingFilters(CurrentUser? self) {
    if (self == null) return null;
    final q = state.search.trim().toLowerCase();
    if (q.isNotEmpty) {
      final matches = (self.displayName?.toLowerCase().contains(q) ?? false) ||
          self.username.toLowerCase().contains(q) ||
          (self.bio?.toLowerCase().contains(q) ?? false);
      if (!matches) return null;
    }
    if (state.course != 'All' && self.course != state.course) return null;
    if (state.year != 'All' && '${self.passingYear ?? ''}' != state.year) {
      return null;
    }
    return DirectoryUser(
      id: self.id,
      username: self.username,
      displayName: self.displayName,
      avatar: self.avatar,
      course: self.course,
      branch: self.branch,
      passingYear: self.passingYear,
      isCampusRep: self.isCampusRep,
      collegeName: self.collegeName,
      isSelf: true,
    );
  }
}
