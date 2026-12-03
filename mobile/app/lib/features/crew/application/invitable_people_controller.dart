import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/share/share_picker.dart' show sharePickerClosedLabel;

@immutable
class InvitablePerson {
  const InvitablePerson({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatar,
    this.closedLabel,
  });

  final String id;
  final String username;
  final String displayName;
  final String? avatar;

  /// Why this person cannot be invited; null for everyone who can.
  final String? closedLabel;

  String get shownName => displayName.isNotEmpty ? displayName : username;
}

@immutable
class InvitablePeopleState {
  const InvitablePeopleState({
    this.people = const <InvitablePerson>[],
    this.statuses = const <String, ActivityInvitationStatusEntry>{},
    this.loading = false,
    this.error,
    this.statusesUnknown = false,
  });

  final List<InvitablePerson> people;
  final Map<String, ActivityInvitationStatusEntry> statuses;
  final bool loading;
  final Object? error;

  /// The host's invitation statuses failed to load (or are reloading after a
  /// failure): who is already in is unknown, so nobody can be picked
  /// (InviteFriendsModal.jsx `statusUnknown`).
  final bool statusesUnknown;

  InvitablePeopleState copyWith({
    List<InvitablePerson>? people,
    Map<String, ActivityInvitationStatusEntry>? statuses,
    bool? loading,
    Object? error = _sentinel,
    bool? statusesUnknown,
  }) =>
      InvitablePeopleState(
        people: people ?? this.people,
        statuses: statuses ?? this.statuses,
        loading: loading ?? this.loading,
        error: identical(error, _sentinel) ? this.error : error,
        statusesUnknown: statusesUnknown ?? this.statusesUnknown,
      );
}

final invitablePeopleProvider = NotifierProvider.autoDispose
    .family<InvitablePeopleController, InvitablePeopleState, String?>(
  InvitablePeopleController.new,
);

/// Loads invitable connections + host invitation statuses (`InviteFriendsModal.jsx`
/// + `useInvitablePeople.js`).
class InvitablePeopleController extends Notifier<InvitablePeopleState> {
  InvitablePeopleController(this.activityId);

  final String? activityId;
  int _gen = 0;

  @override
  InvitablePeopleState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    unawaited(Future<void>.microtask(load));
    return const InvitablePeopleState(loading: true);
  }

  Future<void> load({String query = ''}) async {
    final gen = ++_gen;
    final me = ref.read(sessionControllerProvider).user;
    if (me == null) {
      state = const InvitablePeopleState(loading: false);
      return;
    }
    state = state.copyWith(loading: state.people.isEmpty, error: null);
    try {
      final api = ref.read(apiProvider);
      final connectionsFuture = api.users.getConnections(
        query: query.trim(),
        audience: 'message',
        limit: 50,
      );
      // A failed status load must not read as "nobody is in yet": it is
      // reported (null) and picking stays blocked until a retry succeeds.
      final statusesFuture = (activityId != null && activityId!.isNotEmpty)
          ? api.activities
              .getInvitationStatuses(activityId!)
              .then<Map<String, ActivityInvitationStatusEntry>?>((s) => s)
              .catchError((_) => null)
          : Future<Map<String, ActivityInvitationStatusEntry>?>.value(
              const <String, ActivityInvitationStatusEntry>{},
            );

      final (connections, statuses) = await (connectionsFuture, statusesFuture).wait;
      if (!ref.mounted || gen != _gen) return;
      final list = <InvitablePerson>[
        for (final u in connections)
          // Only a search shows someone who cannot be invited yet.
          if (u.id != me.id && (u.accepts('activity') || query.trim().isNotEmpty))
            InvitablePerson(
              id: u.id,
              username: u.username,
              displayName: u.shownName,
              avatar: u.avatar,
              closedLabel: sharePickerClosedLabel(u, 'activity'),
            ),
      ];
      state = InvitablePeopleState(
        people: List<InvitablePerson>.unmodifiable(list),
        statuses: statuses ?? const <String, ActivityInvitationStatusEntry>{},
        loading: false,
        statusesUnknown: statuses == null,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loading: false, error: err);
    }
  }

  /// Loads the host's invitation statuses again after a failure.
  Future<void> retryStatuses() async {
    final id = activityId;
    if (id == null || id.isEmpty) return;
    final gen = _gen;
    state = state.copyWith(statusesUnknown: true);
    try {
      final statuses = await ref.read(apiProvider).activities.getInvitationStatuses(id);
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(statuses: statuses, statusesUnknown: false);
    } on Object {
      // Still unknown; the notice and its Retry stay.
    }
  }
}

const Object _sentinel = Object();

