import 'package:flutter/foundation.dart';

/// Applies an optimistic change, runs [request], and takes the change back if
/// the request fails (the failure is rethrown for the caller to report).
///
///     await optimistic(
///       apply: () => ref.read(postProvider(id).notifier).patch((p) => p.liked()),
///       request: () => api.likePost(id),
///     );
///
/// [apply] returns the undo ([EntityNotifier.patch] does).
Future<T> optimistic<T>({required VoidCallback Function() apply, required Future<T> Function() request}) async {
  final undo = apply();
  try {
    return await request();
  } on Object {
    undo();
    rethrow;
  }
}
