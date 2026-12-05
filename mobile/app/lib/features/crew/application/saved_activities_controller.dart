import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../../../core/network/offline_guard.dart';

const String _savedActivitiesKey = 'meetifyy_saved_activities';

/// Shared bookmarked activity IDs (`savedActivitiesStore.js`), persisted in
/// `LocalFlagsStore` (`'meetifyy_saved_activities'`, cleared on sign-out) and
/// hydrated from `GET /api/activities/bookmarks/ids`.
final savedActivitiesProvider =
    NotifierProvider<SavedActivitiesController, Set<String>>(
  SavedActivitiesController.new,
);

class SavedActivitiesController extends Notifier<Set<String>> {
  bool _hydratedServer = false;

  @override
  Set<String> build() {
    final uid = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _hydratedServer = false;
    if (uid == null || uid.isEmpty) return const <String>{};
    unawaited(_loadLocal());
    return const <String>{};
  }

  Future<void> _loadLocal() async {
    try {
      final raw = await ref.read(localFlagsProvider).readString(_savedActivitiesKey);
      if (!ref.mounted || raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final merged = <String>{
          ...state,
          for (final item in decoded)
            if (item is String && item.trim().isNotEmpty)
              cleanActivityId(item),
        };
        state = Set<String>.unmodifiable(merged);
      }
    } on Object {
      // Ignore corrupt local flag.
    }
  }

  Future<void> _persist(Set<String> ids) async {
    try {
      await ref
          .read(localFlagsProvider)
          .writeString(_savedActivitiesKey, jsonEncode(ids.toList(growable: false)));
    } on Object {
      // Ignore persistence failures.
    }
  }

  Future<void> hydrateFromServer({bool force = false}) async {
    if (_hydratedServer && !force) return;
    if (!ref.read(onlineProvider)) return;
    _hydratedServer = true;
    try {
      final ids = await ref.read(apiProvider).activities.bookmarkIds();
      if (!ref.mounted) return;
      final next = Set<String>.unmodifiable(ids);
      state = next;
      await _persist(next);
    } on Object {
      _hydratedServer = false;
    }
  }

  bool isSaved(String id) => state.contains(cleanActivityId(id));

  Future<bool> toggle(String rawId) async {
    final id = cleanActivityId(rawId);
    if (id.isEmpty) return false;
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return state.contains(id);
    }

    unawaited(HapticFeedback.selectionClick());
    final wasSaved = state.contains(id);
    final optimistic = Set<String>.of(state);
    if (wasSaved) {
      optimistic.remove(id);
    } else {
      optimistic.add(id);
    }
    state = Set<String>.unmodifiable(optimistic);
    unawaited(_persist(state));

    try {
      final api = ref.read(apiProvider).activities;
      if (wasSaved) {
        await api.unbookmark(id);
      } else {
        await api.bookmark(id);
      }
      return !wasSaved;
    } on Object {
      if (!ref.mounted) return wasSaved;
      final rollback = Set<String>.of(state);
      if (wasSaved) {
        rollback.add(id);
      } else {
        rollback.remove(id);
      }
      state = Set<String>.unmodifiable(rollback);
      unawaited(_persist(state));
      ref.read(toastsProvider).error("Couldn't update bookmark. Try again.");
      return wasSaved;
    }
  }
}
