import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import 'events_controller.dart';

/// Fetches one campus event by ID, checking already-loaded scope lists first
/// for an immediate initial paint while confirming fresh details from the server.
final campusEventDetailProvider =
    FutureProvider.autoDispose.family<CampusEvent?, String>((ref, id) async {
  final trimmed = id.trim();
  if (trimmed.isEmpty) return null;
  try {
    return await ref.watch(apiProvider).campusEvents.getById(trimmed);
  } on HttpFailure catch (err) {
    if (err.status == 403 || err.status == 404) return null;
    rethrow;
  }
});

CampusEvent? findCachedCampusEvent(WidgetRef ref, String id) {
  for (final scope in CampusEventScope.values) {
    final list = ref.read(campusEventsProvider(scope)).events;
    for (final ev in list) {
      if (ev.id == id) return ev;
    }
  }
  return null;
}
