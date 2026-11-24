import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../../profile/profile.dart';
import '../domain/group_notifications.dart';
import '../domain/invite_lifecycle.dart';
import 'unread_notifications.dart';

const String _readInvitationsFlag = 'read_invitations';

final Expando<List<NotificationSection>> _sectionsMemo =
    Expando<List<NotificationSection>>('groupedSections');
final Expando<List<ActivityInvitation>> _invitesMemo =
    Expando<List<ActivityInvitation>>('mergedInvitations');

@immutable
class NotificationsState {
  const NotificationsState({
    this.activeTab = 'all',
    this.items = const <AppNotification>[],
    this.nextCursor,
    this.inviteNotificationItems = const <AppNotification>[],
    this.invNextCursor,
    this.pendingInvitations = const <ActivityInvitation>[],
    this.settledOverlay = const <String, String>{},
    this.settledSnapshots = const <String, ActivityInvitation>{},
    this.readInvitationIds = const <String>{},
    this.busyInvitationIds = const <String>{},
    this.loading = false,
    this.loadingInvitations = false,
    this.loadingMore = false,
    this.loadingMoreInvitations = false,
    this.hasFetchedAll = false,
    this.hasFetchedInvitations = false,
    this.error,
    this.invitationsError,
  });

  final String activeTab;
  final List<AppNotification> items;
  final String? nextCursor;
  final List<AppNotification> inviteNotificationItems;
  final String? invNextCursor;
  final List<ActivityInvitation> pendingInvitations;
  final Map<String, String> settledOverlay;
  final Map<String, ActivityInvitation> settledSnapshots;
  final Set<String> readInvitationIds;
  final Set<String> busyInvitationIds;
  final bool loading;
  final bool loadingInvitations;
  final bool loadingMore;
  final bool loadingMoreInvitations;
  final bool hasFetchedAll;
  final bool hasFetchedInvitations;
  final Object? error;
  final Object? invitationsError;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;
  bool get hasMoreInvitations =>
      invNextCursor != null && invNextCursor!.isNotEmpty;

  List<NotificationSection> get groupedSections =>
      _sectionsMemo[this] ??= bucketAndGroupNotifications(items);

  List<ActivityInvitation> get mergedInvitations => _invitesMemo[this] ??=
      mergeInvitations(
        notificationInvites: inviteNotificationItems,
        pendingInvites: pendingInvitations,
        settledOverlay: settledOverlay,
        settledSnapshots: settledSnapshots,
      );

  int get unreadInvCount {
    var count = 0;
    for (final inv in mergedInvitations) {
      final status = InviteLifecycleStatus.tryParse(inv.status);
      if (status == InviteLifecycleStatus.pending &&
          !readInvitationIds.contains(inv.id) &&
          !readInvitationIds.contains(inv.readTrackId)) {
        count++;
      }
    }
    return count;
  }

  NotificationsState copyWith({
    String? activeTab,
    List<AppNotification>? items,
    String? nextCursor,
    bool clearNextCursor = false,
    List<AppNotification>? inviteNotificationItems,
    String? invNextCursor,
    bool clearInvNextCursor = false,
    List<ActivityInvitation>? pendingInvitations,
    Map<String, String>? settledOverlay,
    Map<String, ActivityInvitation>? settledSnapshots,
    Set<String>? readInvitationIds,
    Set<String>? busyInvitationIds,
    bool? loading,
    bool? loadingInvitations,
    bool? loadingMore,
    bool? loadingMoreInvitations,
    bool? hasFetchedAll,
    bool? hasFetchedInvitations,
    Object? error,
    bool clearError = false,
    Object? invitationsError,
    bool clearInvitationsError = false,
  }) =>
      NotificationsState(
        activeTab: activeTab ?? this.activeTab,
        items: items ?? this.items,
        nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
        inviteNotificationItems:
            inviteNotificationItems ?? this.inviteNotificationItems,
        invNextCursor: clearInvNextCursor
            ? null
            : (invNextCursor ?? this.invNextCursor),
        pendingInvitations: pendingInvitations ?? this.pendingInvitations,
        settledOverlay: settledOverlay ?? this.settledOverlay,
        settledSnapshots: settledSnapshots ?? this.settledSnapshots,
        readInvitationIds: readInvitationIds ?? this.readInvitationIds,
        busyInvitationIds: busyInvitationIds ?? this.busyInvitationIds,
        loading: loading ?? this.loading,
        loadingInvitations: loadingInvitations ?? this.loadingInvitations,
        loadingMore: loadingMore ?? this.loadingMore,
        loadingMoreInvitations:
            loadingMoreInvitations ?? this.loadingMoreInvitations,
        hasFetchedAll: hasFetchedAll ?? this.hasFetchedAll,
        hasFetchedInvitations:
            hasFetchedInvitations ?? this.hasFetchedInvitations,
        error: clearError ? null : (error ?? this.error),
        invitationsError: clearInvitationsError
            ? null
            : (invitationsError ?? this.invitationsError),
      );
}

final notificationsControllerProvider =
    NotifierProvider<NotificationsController, NotificationsState>(
  NotificationsController.new,
);

/// Manages `/notifications` (All + Invitations tabs, grouping, mark-all-read,
/// optimistic invite accept/decline, and realtime updates).
class NotificationsController extends Notifier<NotificationsState> {
  static const int _pageSize = 15;
  String? _lastReadBatchKey;
  bool _readIdsLoaded = false;
  bool _screenVisible = false;
  Future<void>? _inFlightInitial;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  NotificationsState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _inFlightInitial = null;
    if (userId != null && userId.isNotEmpty) {
      unawaited(Future.microtask(() {
        if (!ref.mounted) return;
        unawaited(_loadReadInvitationIds());
        unawaited(loadInitial());
      }));
      return const NotificationsState(loading: true, loadingInvitations: true);
    }
    _lastReadBatchKey = null;
    _readIdsLoaded = false;
    _screenVisible = false;
    return const NotificationsState();
  }

  void setScreenVisible(bool visible) {
    _screenVisible = visible;
    if (visible && state.activeTab == 'all') {
      unawaited(markAllReadIfNeeded());
    } else if (visible && state.activeTab == 'invitations') {
      markLoadedInvitationsReadLocally();
    }
  }

  Future<void> _loadReadInvitationIds() async {
    if (_readIdsLoaded) return;
    _readIdsLoaded = true;
    final raw =
        await ref.read(localFlagsProvider).readString(_readInvitationsFlag);
    if (!ref.mounted || raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        state = state.copyWith(
          readInvitationIds: Set.unmodifiable({
            for (final item in decoded)
              if (item is String && item.isNotEmpty) item,
          }),
        );
      }
    } on FormatException {
      // Ignore corrupt local read list.
    }
  }

  Future<void> _persistReadInvitationIds(Set<String> ids) async {
    await ref
        .read(localFlagsProvider)
        .writeString(_readInvitationsFlag, jsonEncode(ids.toList()));
  }

  void setTab(String tab) {
    final normalized = tab == 'invitations' ? 'invitations' : 'all';
    if (state.activeTab != normalized) {
      state = state.copyWith(activeTab: normalized);
    }
    if (normalized == 'invitations') {
      markLoadedInvitationsReadLocally();
    } else if (_screenVisible) {
      unawaited(markAllReadIfNeeded());
    }
  }

  void markInvitationRead(ActivityInvitation inv) {
    final next = <String>{...state.readInvitationIds};
    var changed = false;
    if (inv.id.isNotEmpty && next.add(inv.id)) changed = true;
    if (inv.readTrackId.isNotEmpty && next.add(inv.readTrackId)) changed = true;
    if (!changed) return;
    final frozen = Set<String>.unmodifiable(next);
    state = state.copyWith(readInvitationIds: frozen);
    unawaited(_persistReadInvitationIds(frozen));
  }

  void markLoadedInvitationsReadLocally() {
    final next = <String>{...state.readInvitationIds};
    var changed = false;
    for (final inv in state.mergedInvitations) {
      if (inv.id.isNotEmpty && next.add(inv.id)) changed = true;
      if (inv.readTrackId.isNotEmpty && next.add(inv.readTrackId)) {
        changed = true;
      }
    }
    if (!changed) return;
    final frozen = Set<String>.unmodifiable(next);
    state = state.copyWith(readInvitationIds: frozen);
    unawaited(_persistReadInvitationIds(frozen));
  }

  Future<void> loadInitial() {
    if (!ref.mounted) return Future<void>.value();
    final existing = _inFlightInitial;
    if (existing != null) return existing;

    if (!state.hasFetchedAll && state.items.isEmpty) {
      state = state.copyWith(loading: true, clearError: true);
    }
    if (!state.hasFetchedInvitations && state.inviteNotificationItems.isEmpty) {
      state = state.copyWith(
        loadingInvitations: true,
        clearInvitationsError: true,
      );
    }
    final pending = Future.wait([
      _fetchAllPage(refresh: true),
      _fetchInvitations(refresh: true),
    ]).whenComplete(() {
      _inFlightInitial = null;
    });
    _inFlightInitial = pending;
    return pending;
  }

  Future<void> refreshAll() async {
    if (!ref.mounted) return;
    await Future.wait([
      _fetchAllPage(refresh: true),
      _fetchInvitations(refresh: true),
      ref.read(followRequestsProvider.notifier).refresh(),
      ref.read(unreadNotificationsProvider.notifier).refresh(),
    ]);
  }

  Future<void> _fetchAllPage({required bool refresh}) async {
    try {
      final page = await _api.notifications.list(limit: _pageSize);
      if (!ref.mounted) return;
      state = state.copyWith(
        items: page.data,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        loading: false,
        hasFetchedAll: true,
        clearError: true,
      );
      if (_screenVisible && state.activeTab == 'all') {
        unawaited(markAllReadIfNeeded());
      }
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false, error: error);
    }
  }

  Future<void> _fetchInvitations({required bool refresh}) async {
    try {
      final results = await (
        _api.notifications.list(limit: _pageSize, type: 'ACTIVITY_INVITE'),
        _api.notifications.pendingInvitations(),
      ).wait;
      if (!ref.mounted) return;
      state = state.copyWith(
        inviteNotificationItems: results.$1.data,
        invNextCursor: results.$1.nextCursor,
        clearInvNextCursor: results.$1.nextCursor == null,
        pendingInvitations: results.$2,
        loadingInvitations: false,
        hasFetchedInvitations: true,
        clearInvitationsError: true,
      );
      if (state.activeTab == 'invitations') {
        markLoadedInvitationsReadLocally();
      }
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loadingInvitations: false,
        invitationsError: error,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore) return;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await _api.notifications.list(
        limit: _pageSize,
        cursor: state.nextCursor,
      );
      if (!ref.mounted) return;
      final seen = {for (final n in state.items) n.id};
      final merged = [
        ...state.items,
        for (final n in page.data)
          if (seen.add(n.id)) n,
      ];
      state = state.copyWith(
        items: List.unmodifiable(merged),
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMore: false);
    }
  }

  Future<void> loadMoreInvitations() async {
    if (state.loadingMoreInvitations || !state.hasMoreInvitations) return;
    state = state.copyWith(loadingMoreInvitations: true);
    try {
      final page = await _api.notifications.list(
        limit: _pageSize,
        cursor: state.invNextCursor,
        type: 'ACTIVITY_INVITE',
      );
      if (!ref.mounted) return;
      final seen = {for (final n in state.inviteNotificationItems) n.id};
      final merged = [
        ...state.inviteNotificationItems,
        for (final n in page.data)
          if (seen.add(n.id)) n,
      ];
      state = state.copyWith(
        inviteNotificationItems: List.unmodifiable(merged),
        invNextCursor: page.nextCursor,
        clearInvNextCursor: page.nextCursor == null,
        loadingMoreInvitations: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMoreInvitations: false);
    }
  }

  /// Auto-marks notifications read only while [NotificationsScreen] is visible
  /// on `All notifications`, matching `NotificationsRoute.jsx`.
  Future<void> markAllReadIfNeeded() async {
    if (!ref.mounted ||
        !_screenVisible ||
        state.activeTab != 'all' ||
        !state.hasFetchedAll ||
        state.loading) {
      return;
    }
    final unreadIds = [
      for (final n in state.items)
        if (!n.isRead) n.id,
    ];
    final unreadCount = ref.read(unreadNotificationsProvider);
    if (unreadIds.isEmpty && unreadCount <= 0) return;

    final batchKey = '${unreadIds.join(',')}:$unreadCount';
    if (_lastReadBatchKey == batchKey) return;
    _lastReadBatchKey = batchKey;

    if (!ref.read(onlineProvider)) return;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    state = state.copyWith(
      items: List.unmodifiable([
        for (final n in state.items)
          n.isRead ? n : n.copyWith(read: true, readAt: nowIso),
      ]),
    );
    ref.read(unreadNotificationsProvider.notifier).set(0);

    try {
      await _api.notifications.markAllRead();
    } on ApiFailure {
      // Next refresh or socket reconnect reconciles.
    }
  }

  Future<void> markGroupRead(GroupedNotification group) async {
    if (group.isRead) return;
    final unreadIds = <String>{};
    for (final n in state.items) {
      if (group.groupIds.contains(n.id) && !n.isRead) unreadIds.add(n.id);
    }
    if (unreadIds.isEmpty) return;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    state = state.copyWith(
      items: List.unmodifiable([
        for (final n in state.items)
          unreadIds.contains(n.id) ? n.copyWith(read: true, readAt: nowIso) : n,
      ]),
    );
    if (!ref.read(onlineProvider)) return;
    for (final id in unreadIds) {
      try {
        await _api.notifications.markRead(id);
      } on ApiFailure {
        // Best-effort per id.
      }
    }
  }

  Future<void> dismissNotification(String notificationId) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    final prev = state.items;
    state = state.copyWith(
      items: List.unmodifiable([
        for (final n in prev)
          if (n.id != notificationId) n,
      ]),
    );
    try {
      await _api.notifications.dismiss(notificationId);
    } on ApiFailure {
      if (!ref.mounted) return;
      state = state.copyWith(items: prev);
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
    }
  }

  /// Accepts [inv] optimistically and returns `activityId` on success so the
  /// caller can navigate into the activity (`InvitationList.jsx`).
  Future<String?> acceptInvitation(ActivityInvitation inv) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return null;
    }
    if (state.busyInvitationIds.contains(inv.id)) return null;

    final prevOverlay = state.settledOverlay;
    final prevSnapshots = state.settledSnapshots;
    final prevInvites = state.inviteNotificationItems;
    final prevPending = state.pendingInvitations;
    state = state.copyWith(
      busyInvitationIds: Set.unmodifiable({...state.busyInvitationIds, inv.id}),
      settledOverlay: Map.unmodifiable({
        ...prevOverlay,
        inv.id: 'ACCEPTED',
        if (inv.activityId.isNotEmpty) inv.activityId: 'ACCEPTED',
      }),
      settledSnapshots: Map.unmodifiable({
        ...prevSnapshots,
        if (inv.activityId.isNotEmpty) inv.activityId: inv,
      }),
      inviteNotificationItems: _patchInviteStatus(prevInvites, inv, 'ACCEPTED'),
    );

    try {
      final res = await _api.notifications.acceptInvitation(inv.id);
      if (!ref.mounted) return null;
      unawaited(_fetchInvitations(refresh: true));
      return res.activityId.isNotEmpty ? res.activityId : inv.activityId;
    } on Object {
      if (!ref.mounted) return null;
      state = state.copyWith(
        settledOverlay: prevOverlay,
        settledSnapshots: prevSnapshots,
        inviteNotificationItems: prevInvites,
        pendingInvitations: prevPending,
      );
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
      return null;
    } finally {
      if (ref.mounted) {
        state = state.copyWith(
          busyInvitationIds: Set.unmodifiable(
            state.busyInvitationIds.where((id) => id != inv.id),
          ),
        );
      }
    }
  }

  Future<void> declineInvitation(ActivityInvitation inv) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    if (state.busyInvitationIds.contains(inv.id)) return;

    final prevOverlay = state.settledOverlay;
    final prevSnapshots = state.settledSnapshots;
    final prevInvites = state.inviteNotificationItems;
    final prevPending = state.pendingInvitations;
    state = state.copyWith(
      busyInvitationIds: Set.unmodifiable({...state.busyInvitationIds, inv.id}),
      settledOverlay: Map.unmodifiable({
        ...prevOverlay,
        inv.id: 'DECLINED',
        if (inv.activityId.isNotEmpty) inv.activityId: 'DECLINED',
      }),
      settledSnapshots: Map.unmodifiable({
        ...prevSnapshots,
        if (inv.activityId.isNotEmpty) inv.activityId: inv,
      }),
      inviteNotificationItems: _patchInviteStatus(prevInvites, inv, 'DECLINED'),
    );

    try {
      await _api.notifications.declineInvitation(inv.id);
      if (ref.mounted) unawaited(_fetchInvitations(refresh: true));
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(
        settledOverlay: prevOverlay,
        settledSnapshots: prevSnapshots,
        inviteNotificationItems: prevInvites,
        pendingInvitations: prevPending,
      );
      ref.read(toastsProvider).error('Something went wrong. Please try again.');
    } finally {
      if (ref.mounted) {
        state = state.copyWith(
          busyInvitationIds: Set.unmodifiable(
            state.busyInvitationIds.where((id) => id != inv.id),
          ),
        );
      }
    }
  }

  static List<AppNotification> _patchInviteStatus(
    List<AppNotification> list,
    ActivityInvitation inv,
    String lifecycleStatus,
  ) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    return List.unmodifiable([
      for (final n in list)
        if (n.id == inv.notificationId ||
            n.metadata['invitationId']?.toString() == inv.id ||
            (inv.activityId.isNotEmpty &&
                (n.entityId == inv.activityId ||
                    n.metadata['activityId']?.toString() == inv.activityId)))
          n.copyWith(
            metadata: {
              ...n.metadata,
              'lifecycleStatus': lifecycleStatus,
              'lifecycleUpdatedAt': nowIso,
            },
          )
        else
          n,
    ]);
  }

  /// Handles realtime `notification:new`.
  void onNotificationNew(Object? payload) {
    final map = JsonReader.mapOrNull(payload);
    if (map == null) return;
    final AppNotification notif;
    try {
      notif = AppNotification.fromJson(map);
    } on FormatException {
      return;
    }
    if (notif.type == 'MESSAGE') return;

    final selfId = ref.read(sessionControllerProvider).user?.id ?? '';
    final actorId = (notif.actorId ??
            notif.actor?.id ??
            notif.metadata['actorId']?.toString() ??
            '')
        .trim();
    if (selfId.isNotEmpty && actorId == selfId) return;
    if (selfId.isNotEmpty &&
        notif.recipientId.isNotEmpty &&
        notif.recipientId != selfId) {
      return;
    }

    if (notif.type == 'ACTIVITY_INVITE') {
      final exists =
          state.inviteNotificationItems.any((e) => e.id == notif.id);
      if (!exists) {
        state = state.copyWith(
          inviteNotificationItems: List.unmodifiable([
            notif,
            ...state.inviteNotificationItems,
          ]),
        );
      }
      if (state.hasFetchedInvitations) {
        unawaited(_fetchInvitations(refresh: true));
      }
      return;
    }

    if (notif.actor == null) {
      // Aggregated likes emit raw notification rows without `actor`.
      if (state.hasFetchedAll) unawaited(_fetchAllPage(refresh: true));
      return;
    }

    final filtered = [
      for (final item in state.items)
        if (item.id != notif.id) item,
    ];
    state = state.copyWith(
      items: List.unmodifiable([notif, ...filtered]),
    );
    if (notif.type == 'FOLLOW_REQUEST') {
      unawaited(ref.read(followRequestsProvider.notifier).refresh());
    }
    if (_screenVisible && state.activeTab == 'all') {
      unawaited(markAllReadIfNeeded());
    }
  }

  /// Handles realtime `notification:updated` (e.g., invitation lifecycle update).
  void onNotificationUpdated(Object? payload) {
    final map = JsonReader.mapOrNull(payload);
    if (map == null) return;
    final AppNotification incoming;
    try {
      incoming = AppNotification.fromJson(map);
    } on FormatException {
      return;
    }
    final idx =
        state.inviteNotificationItems.indexWhere((e) => e.id == incoming.id);
    if (idx >= 0) {
      final curTs = DateTime.tryParse(
        state.inviteNotificationItems[idx].metadata['lifecycleUpdatedAt']
                ?.toString() ??
            '',
      );
      final newTs = DateTime.tryParse(
        incoming.metadata['lifecycleUpdatedAt']?.toString() ?? '',
      );
      if (curTs != null && newTs != null && newTs.isBefore(curTs)) return;
      final next = List<AppNotification>.from(state.inviteNotificationItems);
      next[idx] = incoming;
      state = state.copyWith(
        inviteNotificationItems: List.unmodifiable(next),
      );
    }
    if (state.hasFetchedInvitations) {
      unawaited(_fetchInvitations(refresh: true));
    }
  }

  /// Handles realtime `notification:cancelled`.
  void onNotificationCancelled(Object? payload) {
    final map = JsonReader.mapOrNull(payload);
    final id = JsonReader.stringOrNull(map ?? const {}, 'notificationId');
    if (id == null || id.isEmpty) return;
    state = state.copyWith(
      items: List.unmodifiable([
        for (final n in state.items)
          if (n.id != id) n,
      ]),
      inviteNotificationItems: List.unmodifiable([
        for (final n in state.inviteNotificationItems)
          if (n.id != id) n,
      ]),
    );
  }

  /// Handles realtime `invitation:new` / `invitation:updated`.
  void onInvitationChanged() {
    if (state.hasFetchedInvitations) {
      unawaited(_fetchInvitations(refresh: true));
    }
  }
}
