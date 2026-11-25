import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Clean-ups that session-scoped features hand to the session for sign-out.
///
/// The session cannot read those features' providers: they watch the session,
/// so a read from inside it is a dependency cycle (Riverpod's
/// CircularDependencyError, which aborted the sign-out clean-up half way in
/// debug builds, 2026-11-25). A feature registers its clean-up here instead;
/// this provider depends on nothing.
final signOutTasksProvider = Provider<SignOutTasks>((ref) => SignOutTasks());

class SignOutTasks {
  final _tasks = <String, Future<void> Function()>{};

  /// Registers [task] under [name], replacing an earlier one.
  void register(String name, Future<void> Function() task) => _tasks[name] = task;

  /// Removes [task] if it is still the one registered under [name].
  void unregister(String name, Future<void> Function() task) {
    if (identical(_tasks[name], task)) _tasks.remove(name);
  }

  /// The task registered under [name], if any.
  Future<void> Function()? operator [](String name) => _tasks[name];
}
