// Runs the workspace's rules (mobile/docs/03-architecture.md §3 and the test
// conventions) without Flutter:
//
//   cd mobile && dart run tool/check_imports.dart
//
// Exits 1 and lists every violation. The same checks run in the app's test
// suite (app/test/workspace_rules_test.dart), so `flutter test` enforces them.

import 'dart:io';

import 'package:meetifyy_test_support/conventions.dart';

void main(List<String> args) {
  final root = File(Platform.script.toFilePath()).absolute.parent.parent.path; // mobile/
  var failed = false;
  for (final (name, result) in [
    ('check_imports', checkArchitecture(root)),
    ('check_tests', checkTestConventions(root)),
    ('check_code', checkCodeRules(root)),
  ]) {
    if (result.violations.isEmpty) {
      stdout.writeln('$name: ${result.files} files, no violations');
      continue;
    }
    failed = true;
    result.violations.forEach(stderr.writeln);
    stderr.writeln('$name: ${result.violations.length} violation(s) in ${result.files} files');
  }
  if (failed) exitCode = 1;
}
