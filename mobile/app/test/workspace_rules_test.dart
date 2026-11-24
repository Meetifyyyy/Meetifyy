import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/conventions.dart';

/// The workspace's rules, enforced by every run of the app's tests (D-073):
/// the architecture's import boundaries, code rules and how tests are written. A mistake
/// that keeps coming back is added to meetifyy_test_support/conventions.dart.
void main() {
  // `flutter test` runs from app/; the rules cover the whole of mobile/.
  final root = Directory.current.parent.path;

  test('imports keep the architecture (03-architecture.md §3)', () {
    final result = checkArchitecture(root);
    expect(result.files, greaterThan(100));
    expect(result.violations, isEmpty, reason: result.violations.join('\n'));
  });

  test('creates keep one idempotency key per submission; keys use Random.secure()', () {
    final result = checkCodeRules(root);
    expect(result.files, greaterThan(100));
    expect(result.violations, isEmpty, reason: result.violations.join('\n'));
  });

  test('tests set the screen with usePhone()', () {
    final result = checkTestConventions(root);
    expect(result.files, greaterThan(40));
    expect(result.violations, isEmpty, reason: result.violations.join('\n'));
  });
}
