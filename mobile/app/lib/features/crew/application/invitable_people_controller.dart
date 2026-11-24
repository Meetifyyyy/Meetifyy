import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';

@immutable
class InvitablePerson {
  const InvitablePerson({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatar,
  });

  final String id;
  final String username;
  final String displayName;
  final String? avatar;

  String get shownName => displayName.isNotEmpty ? displayName : username;
}

@immutable
class InvitablePeopleState {
  const InvitablePeopleState({
    this.people = const <InvitablePerson>[],
    this.statuses = const <String, ActivityInvitationStatusEntry>{},
    this.loading = false,
    this.error,
  });

  final List<InvitablePerson> people;
  final Map<String, ActivityInvitationStatusEntry> statuses;
  final bool loading;
  final Object? error;

  InvitablePeopleState copyWith({
    List<InvitablePerson>? people,
    Map<String, ActivityInvitationStatusEntry>? statuses,
    bool? loading,
    Object? error = _sentinel,
  }) =>
      InvitablePeopleState(
        people: people ?? this.people,
        statuses: statuses ?? this.statuses,
        loading: loading ?? this.loading,
        error: identical(error, _sentinel) ? this.error : error,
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
        limit: 50,
      );
      final statusesFuture = (activityId != null && activityId!.isNotEmpty)
          ? api.activities
              .getInvitationStatuses(activityId!)
              .catchError((_) => const <String, ActivityInvitationStatusEntry>{})
          : Future<Map<String, ActivityInvitationStatusEntry>>.value(
              const <String, ActivityInvitationStatusEntry>{},
            );

      final (connections, statuses) = await (connectionsFuture, statusesFuture).wait;
      if (!ref.mounted || gen != _gen) return;
      final list = <InvitablePerson>[
        for (final u in connections)
          if (u.id != me.id)
            InvitablePerson(
              id: u.id,
              username: u.username,
              displayName: u.shownName,
              avatar: u.avatar,
            ),
      ];
      state = InvitablePeopleState(
        people: List<InvitablePerson>.unmodifiable(list),
        statuses: statuses,
        loading: false,
      );
    } on Object catch (err) {
      if (!ref.mounted || gen != _gen) return;
      state = state.copyWith(loading: false, error: err);
    }
  }
}

const Object _sentinel = Object();
