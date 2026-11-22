import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../core/session/session_controller.dart';

/// Single normalized cache of loaded [UserProfile] entities keyed by lowercase
/// username. Resets automatically whenever the signed-in user changes.
final userProfileCacheProvider =
    NotifierProvider<UserProfileCacheController, Map<String, UserProfile>>(
  UserProfileCacheController.new,
);

/// Watches one cached [UserProfile] by username (case-insensitive).
final userProfileEntityProvider =
    Provider.family<UserProfile?, String>((ref, username) {
  final key = username.trim().toLowerCase();
  if (key.isEmpty) return null;
  return ref.watch(userProfileCacheProvider.select((map) => map[key]));
});

class UserProfileCacheController extends Notifier<Map<String, UserProfile>> {
  @override
  Map<String, UserProfile> build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    return const <String, UserProfile>{};
  }

  UserProfile? getByUsername(String username) {
    final key = username.trim().toLowerCase();
    return key.isEmpty ? null : state[key];
  }

  void put(UserProfile profile) {
    final key = profile.username.trim().toLowerCase();
    if (key.isEmpty) return;
    state = {...state, key: profile};
  }

  void patch(String username, UserProfile Function(UserProfile current) update) {
    final key = username.trim().toLowerCase();
    final current = state[key];
    if (current == null) return;
    state = {...state, key: update(current)};
  }

  void remove(String username) {
    final key = username.trim().toLowerCase();
    if (!state.containsKey(key)) return;
    final next = Map<String, UserProfile>.of(state)..remove(key);
    state = next;
  }
}
