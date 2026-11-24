import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';

const String recentSearchesFlagKey = 'meetifyy_recent_searches';

/// Maximum recent search chips kept and shown on `/search` (`SearchResultsRoute.jsx`).
const int maxRecentSearches = 10;

final recentSearchesProvider =
    NotifierProvider<RecentSearchesController, List<String>>(
  RecentSearchesController.new,
);

/// Normalized recent search history persisted locally and synced with
/// `/api/search/recent` (`SearchResultsRoute.jsx`).
class RecentSearchesController extends Notifier<List<String>> {
  @override
  List<String> build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    if (userId != null && userId.isNotEmpty) {
      unawaited(Future.microtask(_hydrate));
    }
    return const <String>[];
  }

  static List<String> sanitize(Iterable<Object?> raw) {
    final seenLower = <String>{};
    final out = <String>[];
    for (final entry in raw) {
      if (entry is! String) continue;
      final trimmed = entry.trim();
      if (trimmed.length < 2 || trimmed.length > 100) continue;
      if (seenLower.add(trimmed.toLowerCase())) {
        out.add(trimmed);
        if (out.length >= maxRecentSearches) break;
      }
    }
    return List.unmodifiable(out);
  }

  Future<void> _hydrate() async {
    final flags = ref.read(localFlagsProvider);
    final raw = await flags.readString(recentSearchesFlagKey);
    if (!ref.mounted) return;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          state = sanitize(decoded);
        }
      } on FormatException {
        // Ignore invalid local JSON.
      }
    }

    try {
      final serverList = await ref.read(apiProvider).search.recentSearches();
      if (!ref.mounted) return;
      if (serverList.isNotEmpty) {
        final normalized = sanitize(serverList);
        state = normalized;
        await flags.writeString(
          recentSearchesFlagKey,
          jsonEncode(normalized),
        );
      }
    } on Object {
      // Offline / transient error keeps local list.
    }
  }

  Future<void> addTerm(String term) async {
    final clean = term.trim();
    if (clean.length < 2 || clean.length > 100) return;

    final next = sanitize([clean, ...state]);
    state = next;
    await ref
        .read(localFlagsProvider)
        .writeString(recentSearchesFlagKey, jsonEncode(next));

    try {
      final serverList =
          await ref.read(apiProvider).search.addRecentSearch(clean);
      if (!ref.mounted) return;
      if (serverList.isNotEmpty) {
        final normalized = sanitize(serverList);
        state = normalized;
        await ref
            .read(localFlagsProvider)
            .writeString(recentSearchesFlagKey, jsonEncode(normalized));
      }
    } on Object {
      // Keep local update on transient network failure.
    }
  }

  Future<void> removeTerm(String term) async {
    final lower = term.trim().toLowerCase();
    final next = List<String>.unmodifiable([
      for (final s in state)
        if (s.toLowerCase() != lower) s,
    ]);
    state = next;
    await ref
        .read(localFlagsProvider)
        .writeString(recentSearchesFlagKey, jsonEncode(next));

    try {
      await ref.read(apiProvider).search.removeRecentSearch(term.trim());
    } on Object {
      // Optimistic removal stays applied locally.
    }
  }

  Future<void> clearAll() async {
    state = const <String>[];
    await ref.read(localFlagsProvider).remove(recentSearchesFlagKey);
    try {
      await ref.read(apiProvider).search.clearRecentSearches();
    } on Object {
      // Optimistic clear stays applied locally.
    }
  }
}
