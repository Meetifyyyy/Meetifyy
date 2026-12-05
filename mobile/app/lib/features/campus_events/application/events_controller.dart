import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../campus/campus.dart';

const int _eventsPageSize = 20;

@immutable
class CampusEventScopeState {
  const CampusEventScopeState({
    this.events = const <CampusEvent>[],
    this.nextCursor,
    this.loading = false,
    this.loadingMore = false,
    this.hasFetched = false,
    this.error,
  });

  final List<CampusEvent> events;
  final String? nextCursor;
  final bool loading;
  final bool loadingMore;
  final bool hasFetched;
  final Object? error;

  bool get hasNextPage => nextCursor != null && nextCursor!.isNotEmpty;
}

final campusEventsProvider = NotifierProvider.family<
    CampusEventScopeController, CampusEventScopeState, CampusEventScope>(
  CampusEventScopeController.new,
);

/// Scope-bucketed controller (`ongoing` | `upcoming` | `past`) for Campus Events.
class CampusEventScopeController extends Notifier<CampusEventScopeState> {
  CampusEventScopeController(this.scope);

  final CampusEventScope scope;
  Future<void>? _inFlight;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  CampusEventScopeState build() {
    ref.watch(
      sessionControllerProvider.select((s) => (s.user?.id, s.user?.collegeId)),
    );
    ref.watch(
      campusAffiliationProvider.select(
        (s) => s.status?.affiliation?.isActive,
      ),
    );
    ref.listen<bool>(onlineProvider, (prev, next) {
      if (prev == false && next == true && state.events.isEmpty) {
        unawaited(refresh());
      }
    });
    _inFlight = null;
    return const CampusEventScopeState();
  }

  Future<void> ensureLoaded() {
    if (!ref.mounted) return Future.value();
    if (state.hasFetched) return Future.value();
    return _inFlight ??= _fetchFirstPage().whenComplete(() => _inFlight = null);
  }

  Future<void> refresh() {
    if (!ref.mounted) return Future.value();
    return _inFlight ??= _fetchFirstPage().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetchFirstPage() async {
    // A failure on screen stays up while it is retried: no skeleton between.
    if (state.events.isEmpty && state.error == null) {
      state = CampusEventScopeState(
        events: state.events,
        nextCursor: state.nextCursor,
        loading: true,
        hasFetched: state.hasFetched,
      );
    }
    try {
      final page = await _api.campusEvents.list(
        scope: scope,
        limit: _eventsPageSize,
      );
      if (!ref.mounted) return;
      state = CampusEventScopeState(
        events: page.events,
        nextCursor: page.nextCursor,
        loading: false,
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = CampusEventScopeState(
        events: state.events,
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
    state = CampusEventScopeState(
      events: state.events,
      nextCursor: state.nextCursor,
      loading: false,
      loadingMore: true,
      hasFetched: state.hasFetched,
    );
    try {
      final page = await _api.campusEvents.list(
        scope: scope,
        limit: _eventsPageSize,
        cursor: state.nextCursor,
      );
      if (!ref.mounted) return;
      final seen = {for (final e in state.events) e.id};
      final merged = [
        ...state.events,
        for (final e in page.events)
          if (seen.add(e.id)) e,
      ];
      state = CampusEventScopeState(
        events: List.unmodifiable(merged),
        nextCursor: page.nextCursor,
        loading: false,
        loadingMore: false,
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = CampusEventScopeState(
        events: state.events,
        nextCursor: state.nextCursor,
        loading: false,
        loadingMore: false,
        hasFetched: state.hasFetched,
        error: error,
      );
    }
  }

  void upsertLocal(CampusEvent event, {required bool belongs}) {
    final idx = state.events.indexWhere((e) => e.id == event.id);
    if (!belongs) {
      if (idx < 0) return;
      final next = List<CampusEvent>.of(state.events)..removeAt(idx);
      state = CampusEventScopeState(
        events: List.unmodifiable(next),
        nextCursor: state.nextCursor,
        loading: state.loading,
        loadingMore: state.loadingMore,
        hasFetched: state.hasFetched,
      );
      return;
    }
    final next = List<CampusEvent>.of(state.events);
    if (idx >= 0) {
      next[idx] = event;
    } else {
      next.insert(0, event);
    }
    state = CampusEventScopeState(
      events: List.unmodifiable(next),
      nextCursor: state.nextCursor,
      loading: state.loading,
      loadingMore: state.loadingMore,
      hasFetched: state.hasFetched,
    );
  }

  void removeLocal(String eventId) {
    final next = state.events.where((e) => e.id != eventId).toList(growable: false);
    if (next.length == state.events.length) return;
    state = CampusEventScopeState(
      events: List.unmodifiable(next),
      nextCursor: state.nextCursor,
      loading: state.loading,
      loadingMore: state.loadingMore,
      hasFetched: state.hasFetched,
    );
  }
}

/// Propagates a newly created/updated event to the matching scope bucket and
/// removes it from any others.
void syncEventAcrossScopes(WidgetRef ref, CampusEvent event) {
  final target = event.computedState(DateTime.now());
  for (final scope in CampusEventScope.values) {
    ref
        .read(campusEventsProvider(scope).notifier)
        .upsertLocal(event, belongs: scope == target && event.status != CampusEventStatus.draft);
  }
}

void removeEventAcrossScopes(WidgetRef ref, String eventId) {
  for (final scope in CampusEventScope.values) {
    ref.read(campusEventsProvider(scope).notifier).removeLocal(eventId);
  }
}
