import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import 'crew_controller.dart';
import '../../../core/network/offline_guard.dart';

enum ActivityAccessErrorKind { none, notFound, collegeRestricted, private, forbidden }

@immutable
class ActivityDetailState {
  const ActivityDetailState({
    this.activity,
    this.fromServer = false,
    this.loading = true,
    this.error,
    this.accessError = ActivityAccessErrorKind.none,
    this.accessMessage,
    this.rsvpBusy = false,
    this.cancelling = false,
    this.hasStarted = false,
    this.hasEnded = false,
    this.goingExtra = const <ActivityMember>[],
    this.goingNextCursor,
    this.goingHasMore = false,
    this.loadingMoreGoing = false,
    this.notGoingExtra = const <ActivityMember>[],
    this.notGoingNextCursor,
    this.notGoingHasMore = false,
    this.loadingMoreNotGoing = false,
    this.expandedGoing = false,
    this.expandedNotGoing = false,
  });

  final CrewActivity? activity;
  final bool fromServer;
  final bool loading;
  final Object? error;
  final ActivityAccessErrorKind accessError;
  final String? accessMessage;
  final bool rsvpBusy;
  final bool cancelling;
  final bool hasStarted;
  final bool hasEnded;

  final List<ActivityMember> goingExtra;
  final String? goingNextCursor;
  final bool goingHasMore;
  final bool loadingMoreGoing;

  final List<ActivityMember> notGoingExtra;
  final String? notGoingNextCursor;
  final bool notGoingHasMore;
  final bool loadingMoreNotGoing;

  final bool expandedGoing;
  final bool expandedNotGoing;

  bool get isAccessDenied => accessError != ActivityAccessErrorKind.none;

  List<ActivityMember> get allGoing {
    final base = activity?.members ?? const <ActivityMember>[];
    if (goingExtra.isEmpty) return base;
    final seen = <String>{for (final m in base) m.userId};
    return [
      ...base,
      for (final m in goingExtra)
        if (seen.add(m.userId)) m,
    ];
  }

  List<ActivityMember> get allNotGoing {
    final base = activity?.notGoing ?? const <ActivityMember>[];
    if (notGoingExtra.isEmpty) return base;
    final seen = <String>{for (final m in base) m.userId};
    return [
      ...base,
      for (final m in notGoingExtra)
        if (seen.add(m.userId)) m,
    ];
  }

  ActivityDetailState copyWith({
    Object? activity = _sentinel,
    bool? fromServer,
    bool? loading,
    Object? error = _sentinel,
    ActivityAccessErrorKind? accessError,
    Object? accessMessage = _sentinel,
    bool? rsvpBusy,
    bool? cancelling,
    bool? hasStarted,
    bool? hasEnded,
    List<ActivityMember>? goingExtra,
    Object? goingNextCursor = _sentinel,
    bool? goingHasMore,
    bool? loadingMoreGoing,
    List<ActivityMember>? notGoingExtra,
    Object? notGoingNextCursor = _sentinel,
    bool? notGoingHasMore,
    bool? loadingMoreNotGoing,
    bool? expandedGoing,
    bool? expandedNotGoing,
  }) =>
      ActivityDetailState(
        activity: identical(activity, _sentinel)
            ? this.activity
            : activity as CrewActivity?,
        fromServer: fromServer ?? this.fromServer,
        loading: loading ?? this.loading,
        error: identical(error, _sentinel) ? this.error : error,
        accessError: accessError ?? this.accessError,
        accessMessage: identical(accessMessage, _sentinel)
            ? this.accessMessage
            : accessMessage as String?,
        rsvpBusy: rsvpBusy ?? this.rsvpBusy,
        cancelling: cancelling ?? this.cancelling,
        hasStarted: hasStarted ?? this.hasStarted,
        hasEnded: hasEnded ?? this.hasEnded,
        goingExtra: goingExtra ?? this.goingExtra,
        goingNextCursor: identical(goingNextCursor, _sentinel)
            ? this.goingNextCursor
            : goingNextCursor as String?,
        goingHasMore: goingHasMore ?? this.goingHasMore,
        loadingMoreGoing: loadingMoreGoing ?? this.loadingMoreGoing,
        notGoingExtra: notGoingExtra ?? this.notGoingExtra,
        notGoingNextCursor: identical(notGoingNextCursor, _sentinel)
            ? this.notGoingNextCursor
            : notGoingNextCursor as String?,
        notGoingHasMore: notGoingHasMore ?? this.notGoingHasMore,
        loadingMoreNotGoing: loadingMoreNotGoing ?? this.loadingMoreNotGoing,
        expandedGoing: expandedGoing ?? this.expandedGoing,
        expandedNotGoing: expandedNotGoing ?? this.expandedNotGoing,
      );
}

final activityDetailProvider = NotifierProvider.autoDispose
    .family<ActivityDetailController, ActivityDetailState, String>(
  ActivityDetailController.new,
);

/// Manages `/crew/:id` detail state, server-clock-skewed lifecycle timers
/// (`useActivityLifecycle`), optimistic RSVP (`useActivityRsvp`), attendee
/// pagination, and realtime access/member updates.
class ActivityDetailController extends Notifier<ActivityDetailState> {
  ActivityDetailController(this.rawActivityId);

  final String rawActivityId;
  late final String _id = cleanActivityId(rawActivityId);

  Duration _serverClockOffset = Duration.zero;
  Timer? _boundaryTimer;
  StreamSubscription<SocketEvent>? _sub;
  AppLifecycleListener? _lifecycle;
  int _gen = 0;

  @override
  ActivityDetailState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final cached = lookupCachedCrewActivity(ref, _id);
    _bindRealtime();
    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(onResume: _onAppResume);
    ref.onDispose(() {
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      unawaited(_sub?.cancel());
      _sub = null;
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    unawaited(Future<void>.microtask(refresh));
    final flags = _computeLifecycle(cached);
    return ActivityDetailState(
      activity: cached,
      fromServer: false,
      loading: true,
      hasStarted: flags.started,
      hasEnded: flags.ended,
      goingHasMore: cached?.hasMoreMembers ?? false,
      notGoingHasMore: cached?.hasMoreNotGoing ?? false,
    );
  }

  void _bindRealtime() {
    final rt = ref.read(realtimeProvider);
    if (rt == null) return;
    unawaited(_sub?.cancel());
    _sub = rt.events.listen(_onSocketEvent);
  }

  void _onSocketEvent(SocketEvent event) {
    if (!ref.mounted) return;
    if (event.name == 'activity:access_denied' ||
        event.name == 'activity:access_revoked') {
      final map = JsonReader.mapOrNull(event.data);
      final aid = cleanActivityId((map?['activityId'] ?? '').toString());
      if (aid == _id) {
        final code = (map?['code'] ?? '').toString().toUpperCase();
        state = ActivityDetailState(
          activity: null,
          fromServer: true,
          loading: false,
          accessError: _mapAccessCode(code, fallback: ActivityAccessErrorKind.forbidden),
          accessMessage: map?['message']?.toString(),
        );
      }
      return;
    }
    if (event.name != 'domainEvent') return;
    final raw = JsonReader.mapOrNull(event.data);
    if (raw == null) return;
    final type = raw['type']?.toString() ?? '';
    final data = JsonReader.mapOrNull(raw['data']) ?? const <String, Object?>{};
    final aid = cleanActivityId((data['activityId'] ?? data['id'] ?? '').toString());
    if (aid != _id) return;
    switch (type) {
      case 'activity.memberJoined':
      case 'activity.memberLeft':
      case 'activity.updated':
      case 'activity.started':
      case 'activity.visibilityChanged':
        if (!state.rsvpBusy) {
          unawaited(refresh(silent: true));
        }
        break;
    }
  }

  void _onAppResume() {
    if (!ref.mounted) return;
    final act = state.activity;
    if (act == null) return;
    final prevStarted = state.hasStarted;
    final prevEnded = state.hasEnded;
    final flags = _computeLifecycle(act);
    if (flags.started != prevStarted || flags.ended != prevEnded) {
      state = state.copyWith(hasStarted: flags.started, hasEnded: flags.ended);
      unawaited(refresh(silent: true));
    }
    _armBoundaryTimer(act);
  }

  DateTime _serverNow() => DateTime.now().add(_serverClockOffset);

  ({bool started, bool ended}) _computeLifecycle(CrewActivity? a) {
    if (a == null) return (started: false, ended: false);
    if (a.isEnded) return (started: true, ended: true);
    if (a.isCancelled) return (started: false, ended: false);
    final now = _serverNow().toUtc();
    final start = a.startDate?.toUtc();
    final end = a.effectiveEndDate?.toUtc();
    final ended = end != null && !end.isAfter(now);
    final started = ended || (start != null && !start.isAfter(now));
    return (started: started, ended: ended);
  }

  void _armBoundaryTimer(CrewActivity? a) {
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    if (a == null || a.isEnded || a.isCancelled) return;
    final now = _serverNow().toUtc();
    final start = a.startDate?.toUtc();
    final end = a.effectiveEndDate?.toUtc();

    DateTime? nextBoundary;
    if (start != null && start.isAfter(now)) {
      nextBoundary = start;
    } else if (end != null && end.isAfter(now)) {
      nextBoundary = end;
    }
    if (nextBoundary == null) return;
    var wait = nextBoundary.difference(now) + const Duration(milliseconds: 250);
    const maxChunk = Duration(hours: 6);
    if (wait > maxChunk) wait = maxChunk;
    if (wait.isNegative) wait = const Duration(milliseconds: 250);
    _boundaryTimer = Timer(wait, () {
      if (!ref.mounted) return;
      final cur = state.activity;
      final flags = _computeLifecycle(cur);
      final crossed = flags.started != state.hasStarted || flags.ended != state.hasEnded;
      state = state.copyWith(hasStarted: flags.started, hasEnded: flags.ended);
      if (crossed) {
        unawaited(refresh(silent: true));
      } else {
        _armBoundaryTimer(cur);
      }
    });
  }

  Future<void> refresh({bool silent = false}) async {
    // Offline with the activity on screen there is nothing to ask. With none,
    // the request is made anyway: the saved copy of the last good answer
    // stands in for it, and with none of that the failure says offline.
    if (!ref.read(onlineProvider) && state.activity != null) {
      state = state.copyWith(loading: false);
      return;
    }
    final gen = ++_gen;
    // A failure on screen stays up while it is retried: no skeleton between.
    if (!silent && !state.fromServer && (state.error == null || state.activity != null)) {
      state = state.copyWith(loading: true, error: null);
    }
    try {
      final fetched = await ref.read(apiProvider).activities.getById(_id);
      if (!ref.mounted || gen != _gen) return;
      if (fetched.serverNow != null) {
        _serverClockOffset = fetched.serverNow!.difference(DateTime.now());
      }
      final flags = _computeLifecycle(fetched);
      state = state.copyWith(
        activity: fetched,
        fromServer: true,
        loading: false,
        error: null,
        accessError: ActivityAccessErrorKind.none,
        accessMessage: null,
        hasStarted: flags.started,
        hasEnded: flags.ended,
        goingHasMore: fetched.hasMoreMembers,
        notGoingHasMore: fetched.hasMoreNotGoing,
      );
      _armBoundaryTimer(fetched);
      syncActivityAcrossCrewCaches(ref, fetched);
    } on HttpFailure catch (err) {
      if (!ref.mounted || gen != _gen) return;
      if (err.status == 404 || err.status == 403) {
        _boundaryTimer?.cancel();
        // Discard any optimistic/cached shell on access denial (security rule).
        final kind = err.status == 404
            ? ActivityAccessErrorKind.notFound
            : _mapAccessCode(
                (err.code ?? '').toUpperCase(),
                fallback: ActivityAccessErrorKind.forbidden,
              );
        state = ActivityDetailState(
          activity: null,
          fromServer: true,
          loading: false,
          accessError: kind,
          accessMessage: err.message.isNotEmpty ? err.message : null,
        );
        return;
      }
      state = state.copyWith(
        loading: false,
        error: state.activity == null ? err : null,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(
        loading: false,
        error: state.activity == null ? err : null,
      );
    }
  }

  /// Optimistic `"I'm in"` RSVP (`POST /api/activities/:id/join`).
  Future<bool> rsvpIn() async {
    final cur = state.activity;
    final me = ref.read(sessionControllerProvider).user;
    if (cur == null || me == null || state.rsvpBusy) return false;
    if (cur.isJoined) return true;
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return false;
    }

    unawaited(HapticFeedback.lightImpact());
    final snapshot = cur;
    final myMember = ActivityMember(
      userId: me.id,
      status: CrewMemberStatus.member,
      joinedAt: DateTime.now(),
      user: ActivityUserSummary(
        id: me.id,
        username: me.username,
        displayName: me.shownName,
        avatar: me.avatar,
        isCampusRep: me.isCampusRep,
      ),
    );
    final nextMembers = [
      ...cur.members.where((m) => m.userId != me.id),
      myMember,
    ];
    final nextNotGoing =
        cur.notGoing.where((m) => m.userId != me.id).toList(growable: false);
    final next = cur.copyWith(
      isJoined: true,
      isNotGoing: false,
      myStatus: CrewMemberStatus.member,
      members: nextMembers,
      memberCount: cur.memberCount + 1,
      notGoing: nextNotGoing,
      notGoingCount:
          cur.isNotGoing ? (cur.notGoingCount - 1).clamp(0, 999999) : cur.notGoingCount,
    );
    state = state.copyWith(activity: next, rsvpBusy: true);
    syncActivityAcrossCrewCaches(ref, next);

    try {
      await ref.read(apiProvider).activities.join(_id);
      if (!ref.mounted) return true;
      state = state.copyWith(rsvpBusy: false);
      unawaited(refresh(silent: true));
      refreshAllLoadedCrewFeeds(ref);
      return true;
    } on HttpFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(activity: snapshot, rsvpBusy: false);
      syncActivityAcrossCrewCaches(ref, snapshot);
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : "Couldn't join this activity.",
          );
      return false;
    } on Object {
      if (!ref.mounted) return false;
      state = state.copyWith(activity: snapshot, rsvpBusy: false);
      syncActivityAcrossCrewCaches(ref, snapshot);
      ref.read(toastsProvider).error("Couldn't join this activity.");
      return false;
    }
  }

  /// Optimistic `"I'm out"` RSVP (`POST /api/activities/:id/decline`).
  /// Returns `({bool ok, bool lostAccess})`.
  Future<({bool ok, bool lostAccess})> rsvpOut() async {
    final cur = state.activity;
    final me = ref.read(sessionControllerProvider).user;
    if (cur == null || me == null || state.rsvpBusy) {
      return (ok: false, lostAccess: false);
    }
    if (cur.isNotGoing && !cur.isJoined) {
      return (ok: true, lostAccess: false);
    }
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return (ok: false, lostAccess: false);
    }

    unawaited(HapticFeedback.lightImpact());
    final snapshot = cur;
    final wasJoined = cur.isJoined;
    final myDecline = ActivityMember(
      userId: me.id,
      status: CrewMemberStatus.declined,
      joinedAt: DateTime.now(),
      user: ActivityUserSummary(
        id: me.id,
        username: me.username,
        displayName: me.shownName,
        avatar: me.avatar,
        isCampusRep: me.isCampusRep,
      ),
    );
    final nextMembers =
        cur.members.where((m) => m.userId != me.id).toList(growable: false);
    final nextNotGoing = [
      myDecline,
      ...cur.notGoing.where((m) => m.userId != me.id),
    ];
    final next = cur.copyWith(
      isJoined: false,
      isNotGoing: true,
      myStatus: CrewMemberStatus.declined,
      members: nextMembers,
      memberCount:
          wasJoined ? (cur.memberCount - 1).clamp(1, 999999) : cur.memberCount,
      notGoing: nextNotGoing,
      notGoingCount: cur.isNotGoing ? cur.notGoingCount : cur.notGoingCount + 1,
    );
    state = state.copyWith(activity: next, rsvpBusy: true);
    syncActivityAcrossCrewCaches(ref, next);

    try {
      final res = await ref.read(apiProvider).activities.decline(_id);
      if (!ref.mounted) return (ok: true, lostAccess: res.lostAccess);
      state = state.copyWith(rsvpBusy: false);
      if (res.lostAccess) {
        ref.read(toastsProvider).notice(
              "You're out. Ask the host if you'd like to be invited again.",
            );
      } else {
        unawaited(refresh(silent: true));
      }
      refreshAllLoadedCrewFeeds(ref);
      return (ok: true, lostAccess: res.lostAccess);
    } on HttpFailure catch (err) {
      if (!ref.mounted) return (ok: false, lostAccess: false);
      state = state.copyWith(activity: snapshot, rsvpBusy: false);
      syncActivityAcrossCrewCaches(ref, snapshot);
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : "Couldn't update RSVP.",
          );
      return (ok: false, lostAccess: false);
    } on Object {
      if (!ref.mounted) return (ok: false, lostAccess: false);
      state = state.copyWith(activity: snapshot, rsvpBusy: false);
      syncActivityAcrossCrewCaches(ref, snapshot);
      ref.read(toastsProvider).error("Couldn't update RSVP.");
      return (ok: false, lostAccess: false);
    }
  }

  /// Host-only cancel (`POST /api/activities/:id/cancel`).
  Future<bool> cancelActivity() async {
    final cur = state.activity;
    if (cur == null || state.cancelling) return false;
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return false;
    }
    state = state.copyWith(cancelling: true);
    try {
      await ref.read(apiProvider).activities.cancel(_id);
      if (!ref.mounted) return true;
      final cancelled = cur.copyWith(status: CrewActivityStatus.cancelled);
      state = state.copyWith(activity: cancelled, cancelling: false);
      syncActivityAcrossCrewCaches(ref, cancelled);
      refreshAllLoadedCrewFeeds(ref);
      ref.read(toastsProvider).success('Activity cancelled');
      return true;
    } on HttpFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(cancelling: false);
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : "Couldn't cancel activity.",
          );
      return false;
    } on Object {
      if (!ref.mounted) return false;
      state = state.copyWith(cancelling: false);
      ref.read(toastsProvider).error("Couldn't cancel activity.");
      return false;
    }
  }

  Future<void> loadMoreGoing() async {
    if (state.loadingMoreGoing) return;
    if (!ref.read(onlineProvider)) return;
    state = state.copyWith(loadingMoreGoing: true, expandedGoing: true);
    try {
      final page = await ref.read(apiProvider).activities.getAttendees(
            _id,
            limit: 30,
            cursor: state.goingNextCursor,
            notGoing: false,
          );
      if (!ref.mounted) return;
      final seen = <String>{
        for (final m in state.allGoing) m.userId,
      };
      state = state.copyWith(
        goingExtra: [
          ...state.goingExtra,
          for (final m in page.attendees)
            if (seen.add(m.userId)) m,
        ],
        goingNextCursor: page.nextCursor,
        goingHasMore: page.hasMore,
        loadingMoreGoing: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMoreGoing: false);
    }
  }

  Future<void> loadMoreNotGoing() async {
    if (state.loadingMoreNotGoing) return;
    if (!ref.read(onlineProvider)) return;
    state = state.copyWith(loadingMoreNotGoing: true, expandedNotGoing: true);
    try {
      final page = await ref.read(apiProvider).activities.getAttendees(
            _id,
            limit: 30,
            cursor: state.notGoingNextCursor,
            notGoing: true,
          );
      if (!ref.mounted) return;
      final seen = <String>{
        for (final m in state.allNotGoing) m.userId,
      };
      state = state.copyWith(
        notGoingExtra: [
          ...state.notGoingExtra,
          for (final m in page.attendees)
            if (seen.add(m.userId)) m,
        ],
        notGoingNextCursor: page.nextCursor,
        notGoingHasMore: page.hasMore,
        loadingMoreNotGoing: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMoreNotGoing: false);
    }
  }

  static ActivityAccessErrorKind _mapAccessCode(
    String code, {
    required ActivityAccessErrorKind fallback,
  }) {
    if (code == 'COLLEGE_RESTRICTED') {
      return ActivityAccessErrorKind.collegeRestricted;
    }
    if (code == 'PRIVATE') return ActivityAccessErrorKind.private;
    if (code == 'NOT_FOUND') return ActivityAccessErrorKind.notFound;
    return fallback;
  }
}

const Object _sentinel = Object();
