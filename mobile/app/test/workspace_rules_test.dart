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

  test('"check your connection" only where the failure is told apart (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final lib = Directory('${probe.path}/app/lib')..createSync(recursive: true);
    File('${lib.path}/blind.dart').writeAsStringSync(
      "const message = 'Please check your connection and try again.';\n",
    );
    File('${lib.path}/aware.dart').writeAsStringSync(
      "String message(Object? e) => isConnectionFailure(e) ? 'Check your connection.' : 'Try again.';\n",
    );
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(1));
    expect(result.violations.single, startsWith('app/lib/blind.dart:1:'));
  });

  test('every pull-to-refresh draws the one ring size, without a backing (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final lib = Directory('${probe.path}/app/lib')..createSync(recursive: true);
    File('${lib.path}/own_size.dart').writeAsStringSync(
      'Widget a() => RefreshRing(progress: p, size: 40);\n'
      'Widget b() => AppPullToRefresh(\n  onRefresh: r,\n  bare: true,\n  child: x);\n',
    );
    File('${lib.path}/fine.dart').writeAsStringSync(
      'Widget a() => RefreshRing(progress: p);\n'
      'Widget b() => AppPullToRefresh(onRefresh: r, child: ListView(padding: const EdgeInsets.all(1), children: [SizedBox(size: 3)]));\n',
    );
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(2));
    expect(result.violations.map((v) => v.split(':').first).toSet(), {'app/lib/own_size.dart'});
  });

  test('no field opens the keyboard by itself (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final lib = Directory('${probe.path}/app/lib')..createSync(recursive: true);
    File('${lib.path}/eager.dart').writeAsStringSync('Widget a() => EditableText(autofocus: true);\n');
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(1));
    expect(result.violations.single, startsWith('app/lib/eager.dart:1:'));
  });

  test('a missing verification is never read as "not verified" (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final lib = Directory('${probe.path}/app/lib')..createSync(recursive: true);
    File('${lib.path}/old_home.dart').writeAsStringSync(
      'final a = ref.watch(sessionControllerProvider.select((s) => s.user?.isVerified ?? false));\n'
      'final b = currentUser?.isVerified == false;\n'
      'final c = target?.isVerified ?? true;\n',
    );
    File('${lib.path}/fixed_home.dart').writeAsStringSync(
      'final a = ref.watch(verificationStateProvider);\n'
      'final b = user?.isVerified != true; // an action guard\n'
      '// final c = user?.isVerified ?? false;\n',
    );
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(3));
    expect(result.violations.map((v) => v.split(':').first).toSet(), {'app/lib/old_home.dart'});
  });

  test('pixels are read back from the GPU only through gpu_readback.dart (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final media = Directory('${probe.path}/app/lib/core/media')..createSync(recursive: true);
    File('${probe.path}/app/lib/share.dart').writeAsStringSync(
      'Future<void> f(ui.Image i) async {\n  final d = await i.toByteData(format: ui.ImageByteFormat.png);\n}\n',
    );
    File('${media.path}/gpu_readback.dart').writeAsStringSync(
      'Future<void> f(ui.Image i) async => i.toByteData();\n',
    );
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(1));
    expect(result.violations.single, startsWith('app/lib/share.dart:2:'));
  });

  test('no PlaceholderScreen ships; the Lab may show it (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final features = Directory('${probe.path}/app/lib/features')..createSync(recursive: true);
    Directory('${features.path}/dev_lab').createSync();
    File('${features.path}/route.dart').writeAsStringSync('Widget a() => const PlaceholderScreen(name: "Soon");\n');
    File('${features.path}/dev_lab/lab.dart').writeAsStringSync('Widget a() => const PlaceholderScreen(name: "Lab");\n');
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(1));
    expect(result.violations.single, startsWith('app/lib/features/route.dart:1:'));
  });

  test('pages open only through openPage; push is refused outside the helper (probe)', () {
    final probe = Directory.systemTemp.createTempSync('meetifyy_rules_');
    addTearDown(() => probe.deleteSync(recursive: true));
    final lib = Directory('${probe.path}/app/lib/features')..createSync(recursive: true);
    File('${lib.path}/bypass.dart').writeAsStringSync(
      'void a(BuildContext context) => context.push<void>(Routes.x);\n'
      'void b(GoRouter router) => router.push(Routes.x);\n'
      'void c(BuildContext context) => GoRouter.of(context).push(Routes.x);\n'
      'void d(BuildContext context) => Navigator.of(context, rootNavigator: true)\n    .push<void>(route);\n'
      'void e(BuildContext context) => Navigator.push(context, route);\n',
    );
    File('${lib.path}/fine.dart').writeAsStringSync(
      'void a(BuildContext context) => context.openPage<void>(Routes.x);\n'
      'void b(GoRouter router) => router.go(Routes.x);\n'
      'void c() => _waveform.push(1.0);\n'
      'void d(BuildContext context) => Navigator.of(context).pop();\n',
    );
    final result = checkCodeRules(probe.path);
    expect(result.violations, hasLength(5), reason: result.violations.join('\n'));
    expect(result.violations.every((v) => v.startsWith('app/lib/features/bypass.dart:')), isTrue);
  });

  test('tests set the screen with usePhone()', () {
    final result = checkTestConventions(root);
    expect(result.files, greaterThan(40));
    expect(result.violations, isEmpty, reason: result.violations.join('\n'));
  });
}
