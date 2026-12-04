import 'dart:async';

import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Lists are whole in their first frame: how long a frame takes says nothing in
/// a test.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  StagedList.budget = null;
  await testMain();
}
