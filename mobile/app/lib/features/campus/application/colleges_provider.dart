import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';

/// Public approved college list (`GET /api/academics/colleges`), sorted by name.
final collegesProvider = FutureProvider<List<CollegeOption>>((ref) async {
  final list = await ref.watch(apiProvider).campus.getColleges();
  final sorted = [
    for (final c in list)
      if (c.id.isNotEmpty && c.name.isNotEmpty) c,
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return List.unmodifiable(sorted);
});
