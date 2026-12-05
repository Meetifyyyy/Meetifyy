import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The kept requests (`GET` paths) whose latest answer was the saved copy on
/// this device because the connection failed, not the server's. A screen that
/// shows one can say so, and refreshes when the connection returns. A path
/// leaves the set the next time the server answers it.
final savedCopiesProvider = NotifierProvider<SavedCopies, Set<String>>(SavedCopies.new);

class SavedCopies extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void answered(String path, {required bool saved}) {
    if (saved == state.contains(path)) return;
    state = saved ? {...state, path} : ({...state}..remove(path));
  }
}
