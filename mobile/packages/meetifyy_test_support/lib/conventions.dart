// The workspace's rules as checks, run by the app's test suite
// (app/test/workspace_rules_test.dart) and by `dart run tool/check_imports.dart`.
// Pure dart:io: no Flutter, so the tool can run it too.
//
// A mistake that keeps coming back becomes a rule here rather than a line in
// the docs (D-073).

import 'dart:io';

/// The result of one check: files looked at, and each violation as
/// `path:line: message`.
typedef CheckResult = ({int files, List<String> violations});

/// The dependency rules of mobile/docs/03-architecture.md §3, over every
/// library in the workspace. [mobileRoot] is the `mobile/` directory.
CheckResult checkArchitecture(String mobileRoot) {
  _root = Directory(mobileRoot).absolute.path;
  final roots = [
    'app/lib',
    'packages/meetifyy_api/lib',
    'packages/meetifyy_realtime/lib',
    'packages/meetifyy_ui/lib',
  ];
  final violations = <String>[];
  var files = 0;
  for (final root in roots) {
    for (final file in _dartFiles(Directory('$_root/$root'))) {
      files++;
      violations.addAll(_check(file.absolute).map((v) => v.toString()));
    }
  }
  return (files: files, violations: violations);
}

/// How tests are written, over every test in the workspace:
///
/// - The screen is set with `usePhone()` (meetifyy_test_support/phone.dart),
///   never by assigning `tester.view.physicalSize`: hand-made screens left out
///   the phone's touch slop and hid a gesture race lost on the device.
CheckResult checkTestConventions(String mobileRoot) {
  _root = Directory(mobileRoot).absolute.path;
  final roots = [
    'app/test',
    'packages/meetifyy_api/test',
    'packages/meetifyy_realtime/test',
    'packages/meetifyy_ui/test',
  ];
  final violations = <String>[];
  var files = 0;
  final assignsSize = RegExp(r'physicalSize\s*=');
  for (final root in roots) {
    for (final file in _dartFiles(Directory('$_root/$root'))) {
      files++;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].split('//').first;
        if (assignsSize.hasMatch(code)) {
          violations.add(
            '${_relative(file.absolute.path)}:${i + 1}: set the screen with usePhone() '
            '(meetifyy_test_support/phone.dart): the phone\'s size, bars and touch slop',
          );
        }
      }
    }
  }
  return (files: files, violations: violations);
}

/// Code rules over every library in the workspace, each one a mistake that
/// was made more than twice (D-097):
///
/// - Features never call `newIdempotencyKey()` themselves. A key made per
///   request is a new key on the user's retry, so a create whose response was
///   lost is posted twice; one kept forever is refused once the form changes.
///   `SubmissionKey.keyFor(payload)` gets both right. (Found five times in the
///   P0–P10 review.)
/// - A non-secure `Random` never makes a key, token, id, nonce or secret
///   (CLAUDE.md §8): `Random.secure()`.
/// - Nothing turns a missing verification into "not verified". `user?.isVerified
///   ?? false` made a verified person see "verify your account" while the
///   profile loaded, from a saved profile, or after a failed refresh; screens
///   watch `verificationStateProvider` (unknown / verified / notVerified) and
///   show a verify prompt only for notVerified. `?? false`, `?? true` and
///   `== false` on `isVerified` are refused.
/// - Nothing words the offline refusal itself: `.notice(offlineMessage)` (or
///   its text) is only in `OfflineGuard`, so every refused action shows the same
///   centred "You're offline".
/// - Nothing reads a GPU picture back with `toByteData(` except
///   app/lib/core/media/gpu_readback.dart. On a Galaxy Tab A9 (Mali-G57)
///   Impeller returned stale or another picture's pixels for a few percent of
///   reads, under Vulkan and OpenGL ES (2026-12-02): a chat row kept someone
///   else's avatar, and an upload could have carried the wrong photo. Photos
///   go through NativeImage (Android, CPU); drawings through renderVerified.
CheckResult checkCodeRules(String mobileRoot) {
  _root = Directory(mobileRoot).absolute.path;
  final roots = [
    'app/lib',
    'packages/meetifyy_api/lib',
    'packages/meetifyy_realtime/lib',
    'packages/meetifyy_ui/lib',
  ];
  final violations = <String>[];
  var files = 0;
  final pullCall = RegExp(r'\b(?:RefreshRing|PullToRefresh|AppPullToRefresh)\(');
  final pullOwnSize = RegExp(r'\b(?:size|ringSize|bare|dimension)\s*:');
  final pushRoute = RegExp(
    r'\b(?:Navigator\s*\.\s*(?:of|maybeOf)\s*\([^)]*\)|Navigator|GoRouter\s*\.\s*(?:of|maybeOf)\s*\([^)]*\)'
    r'|context|router|nav|widget\.router)\s*\.\s*(?:push|pushNamed|pushReplacement|pushReplacementNamed|pushAndRemoveUntil)\s*[(<]',
  );
  // No placeholder ships (roadmap §4, enforced from P12): a screen that is
  // not built yet has no route in a release; the Lab may show the component.
  final placeholder = RegExp(r'\bPlaceholderScreen\s*\(');
  final freshKey = RegExp(r'\bnewIdempotencyKey\(');
  final weakRandom = RegExp(r'\bRandom\(\)');
  final secretish = RegExp(r'key|token|nonce|secret|lock|idempoten|clientid|sessionid', caseSensitive: false);
  final verifiedGuess = RegExp(r'\bisVerified\s*(?:\?\?|==\s*false\b)');
  final selfFocus = RegExp(r'\bautofocus\s*:\s*true\b');
  final gpuRead = RegExp(r'\.toByteData\s*\(');
  final ownOffline = RegExp(r"""\.notice\(\s*(?:offlineMessage|"You.re offline|'You.re offline)""");
  final connectionCopy = RegExp(r'check your (internet )?connection', caseSensitive: false);
  final connectionAware = RegExp(r'\b(retryHint|isConnectionFailure|NetworkFailure|TimeoutFailure)\b');
  for (final root in roots) {
    for (final file in _dartFiles(Directory('$_root/$root'))) {
      files++;
      final path = _relative(file.absolute.path);
      final inApi = path.startsWith('packages/meetifyy_api/lib/src/transport/');
      final mayReadGpu = path == 'app/lib/core/media/gpu_readback.dart';
      final lines = file.readAsLinesSync();
      if (path.startsWith('app/lib/') && !path.startsWith('app/lib/features/dev_lab/')) {
        for (var i = 0; i < lines.length; i++) {
          if (placeholder.hasMatch(lines[i]) && !lines[i].trimLeft().startsWith('//')) {
            violations.add(
              '$path:${i + 1}: no PlaceholderScreen ships; build the screen or leave the route out (roadmap §4)',
            );
          }
        }
      }
      if (path != 'packages/meetifyy_ui/lib/src/components/feedback/pull_to_refresh.dart') {
        for (final (line, call) in _calls(lines, pullCall)) {
          if (pullOwnSize.hasMatch(call)) {
            violations.add(
              '$path:$line: every pull-to-refresh draws the same ring (PullMetrics.ringSize); '
              'a screen never sets its own size or a round backing',
            );
          }
        }
      }
      if (!_mayPushRoutes(path)) {
        final text = [for (final l in lines) l.split('//').first].join('\n');
        for (final m in pushRoute.allMatches(text)) {
          final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
          violations.add(
            '$path:$line: pages open with context.openPage / router.openPage '
            '(app/router/transitions/meetifyy_page.dart), never push: it is the one entry point that refuses '
            'to stack a screen on itself, so Back is not needed once per copy. Sheets and dialogs use '
            'showDragSheet / showPopoverMenu',
          );
        }
      }
      // "Check your connection" is true only of a connection failure; a file
      // that says it must tell the failures apart (retryHint, isConnectionFailure).
      final tellsFailuresApart = lines.any(connectionAware.hasMatch);
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].split('//').first;
        if (!tellsFailuresApart && connectionCopy.hasMatch(code)) {
          violations.add(
            '$path:${i + 1}: "check your connection" for any failure misleads on a server error; '
            'use retryHint(error) or branch on isConnectionFailure(error)',
          );
        }
        if (path != 'app/lib/core/network/offline_guard.dart' &&
            path != 'app/lib/app/meetifyy_app.dart' &&
            !path.startsWith('app/lib/features/dev_lab/') &&
            ownOffline.hasMatch(code)) {
          violations.add(
            '$path:${i + 1}: an action refused for lack of a network says it in one way: '
            'ref.read(offlineGuardProvider).refuseOffline() (the centred "You\'re offline"); '
            'no screen words it again (owner, 2026-12-05)',
          );
        }
        if (!mayReadGpu && gpuRead.hasMatch(code)) {
          violations.add(
            '$path:${i + 1}: a GPU readback can return another picture\'s pixels on some phones; '
            'process photos with NativeImage (core/media/native_image.dart) and read drawings with '
            'renderVerified / renderVerifiedPng (core/media/gpu_readback.dart)',
          );
        }
        if (verifiedGuess.hasMatch(code)) {
          violations.add(
            '$path:${i + 1}: a missing or unloaded user is not an unverified one; watch '
            'verificationStateProvider and show a verify prompt only for VerificationState.notVerified '
            '(core/session/verification_state.dart)',
          );
        }
        if (!inApi && freshKey.hasMatch(code)) {
          violations.add(
            '$path:${i + 1}: keep one key per submission with SubmissionKey.keyFor(payload); '
            'a key made per request duplicates a create on the user\'s retry',
          );
        }
        if (selfFocus.hasMatch(code)) {
          violations.add('$path:${i + 1}: the keyboard opens only when a field is tapped (D-123)');
        }
        if (weakRandom.hasMatch(code) && secretish.hasMatch(code)) {
          violations.add('$path:${i + 1}: a key, token or id comes from Random.secure() (CLAUDE.md §8)');
        }
      }
    }
  }
  return (files: files, violations: violations);
}

/// Files that may push a route themselves: the one helper, the design
/// system's own overlay APIs (sheets, menus), and the few screens that put
/// their own full-screen modal route on the root navigator (not a router
/// page: no URL, no deep link, nothing a link on the screen can repeat).
bool _mayPushRoutes(String path) =>
    path.startsWith('packages/meetifyy_ui/') ||
    const {
      'app/lib/app/router/transitions/meetifyy_page.dart',
      'app/lib/shared/media/media_cropper.dart',
      'app/lib/shared/media/viewer/media_viewer_sheet.dart',
      'app/lib/features/campus_events/sheets/event_form_sheet.dart',
      'app/lib/features/confessions/sheets/confession_composer.dart',
      'app/lib/features/dev_lab/screens/component_lab_screen.dart',
      // The community About sub-page: a local page of the community screen,
      // guarded there against opening twice.
      'app/lib/features/communities/screens/community_detail_screen.dart',
    }.contains(path);

/// The calls matching [start] in [lines] as (1-based line, text of the call up
/// to its closing parenthesis), comments dropped. Only the call's own
/// arguments count: a nested `PullToRefresh(...)` is a call of its own, but
/// arguments of a child widget inside the call are part of its text, so
/// patterns use named arguments the call alone has.
Iterable<(int, String)> _calls(List<String> lines, RegExp start) sync* {
  final code = [for (final l in lines) l.split('//').first];
  final text = code.join('\n');
  final starts = <int>[];
  var offset = 0;
  for (final l in code) {
    starts.add(offset);
    offset += l.length + 1;
  }
  for (final m in start.allMatches(text)) {
    var depth = 1;
    var i = m.end;
    // Top-level arguments only: skip what is inside nested brackets.
    final top = StringBuffer();
    while (i < text.length && depth > 0) {
      final c = text[i];
      if (c == '(' || c == '[' || c == '{') {
        depth++;
      } else if (c == ')' || c == ']' || c == '}') {
        depth--;
      } else if (depth == 1) {
        top.write(c);
      }
      i++;
    }
    final line = starts.lastIndexWhere((s) => s <= m.start);
    yield (line + 1, top.toString());
  }
}

/// One import/export directive found in a source file.
class Directive {
  Directive(this.file, this.line, this.uri);

  final File file;
  final int line;
  final String uri;
}

/// A rule violation, printed as `path:line: message`.
class Violation {
  Violation(this.directive, this.message);

  final Directive directive;
  final String message;

  @override
  String toString() {
    final rel = _relative(directive.file.path);
    return '$rel:${directive.line}: ${directive.uri} — $message';
  }
}


String _root = '';

String _relative(String path) =>
    path.startsWith('$_root/') ? path.substring(_root.length + 1) : path;

final _directivePattern = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''');

Iterable<Directive> _directives(File file) sync* {
  final lines = file.readAsLinesSync();
  for (var i = 0; i < lines.length; i++) {
    final match = _directivePattern.firstMatch(lines[i]);
    if (match != null) yield Directive(file, i + 1, match.group(1)!);
  }
}

/// The path (relative to `mobile/`) an import refers to, when it points into
/// this workspace; null for dart:, third-party packages and unknown packages.
String? _resolve(Directive d) {
  final uri = d.uri;
  if (uri.startsWith('dart:')) return null;
  if (uri.startsWith('package:')) {
    final rest = uri.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash < 0) return null;
    final package = rest.substring(0, slash);
    final path = rest.substring(slash + 1);
    return switch (package) {
      'meetifyy' => 'app/lib/$path',
      'meetifyy_api' => 'packages/meetifyy_api/lib/$path',
      'meetifyy_realtime' => 'packages/meetifyy_realtime/lib/$path',
      'meetifyy_ui' => 'packages/meetifyy_ui/lib/$path',
      'meetifyy_test_support' => 'packages/meetifyy_test_support/lib/$path',
      _ => null,
    };
  }
  // Relative import.
  final resolved = File(d.file.parent.uri.resolve(uri).toFilePath()).absolute.path;
  return _relative(_normalise(resolved));
}

String _normalise(String path) {
  final parts = <String>[];
  for (final part in path.split('/')) {
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (part != '.' && part.isNotEmpty) {
      parts.add(part);
    }
  }
  return '/${parts.join('/')}';
}

String? _packageOf(String uri) {
  if (!uri.startsWith('package:')) return null;
  final rest = uri.substring('package:'.length);
  final slash = rest.indexOf('/');
  return slash < 0 ? rest : rest.substring(0, slash);
}

/// A feature's presentation layer: its flat `screens/`, `widgets/` and
/// `sheets/` folders (D-049).
bool _isPresentation(String path) =>
    path.startsWith('app/lib/features/') &&
    (path.contains('/screens/') || path.contains('/widgets/') || path.contains('/sheets/'));

/// `features/<name>/...` → name, for a path relative to mobile/.
String? _featureOf(String path) {
  const prefix = 'app/lib/features/';
  if (!path.startsWith(prefix)) return null;
  final rest = path.substring(prefix.length);
  final slash = rest.indexOf('/');
  return slash < 0 ? null : rest.substring(0, slash);
}

List<Violation> _check(File file) {
  final source = _relative(file.path);
  final violations = <Violation>[];
  final sourceFeature = _featureOf(source);

  for (final d in _directives(file)) {
    final package = _packageOf(d.uri);
    final target = _resolve(d);

    void fail(String message) => violations.add(Violation(d, message));

    // Rule 1: the pure Dart packages never import Flutter or the app.
    if (source.startsWith('packages/meetifyy_api/') ||
        source.startsWith('packages/meetifyy_realtime/')) {
      if (package == 'flutter' || package == 'flutter_test') {
        fail('pure Dart packages must not import Flutter');
      }
      if (package == 'meetifyy' || package == 'meetifyy_ui') {
        fail('pure Dart packages must not import the app or the design system');
      }
    }
    if (source.startsWith('packages/meetifyy_realtime/') && package == 'meetifyy_api') {
      fail('the realtime client is protocol-only and must not import meetifyy_api');
    }

    // Rule 2: the design system takes plain values, never data.
    if (source.startsWith('packages/meetifyy_ui/')) {
      if (package == 'meetifyy_api' || package == 'meetifyy_realtime' || package == 'meetifyy') {
        fail('the design system must not import the API, realtime or the app');
      }
    }

    if (target != null && source.startsWith('app/lib/')) {
      // Rule 3: core never reaches into shared or features.
      if (source.startsWith('app/lib/core/') &&
          (target.startsWith('app/lib/shared/') || target.startsWith('app/lib/features/'))) {
        fail('core/ must not import shared/ or features/');
      }
      // Rule 4: shared never reaches into features.
      if (source.startsWith('app/lib/shared/') && target.startsWith('app/lib/features/')) {
        fail('shared/ must not import features/');
      }
      // Rule 5: another feature only through its public barrel.
      final targetFeature = _featureOf(target);
      if (targetFeature != null && targetFeature != sourceFeature) {
        final barrel = 'app/lib/features/$targetFeature/$targetFeature.dart';
        if (target != barrel) {
          fail('import another feature only through its barrel features/$targetFeature/$targetFeature.dart');
        }
      }
      // Rule 6: presentation talks to application, never to data directly.
      if (sourceFeature != null && _isPresentation(source)) {
        if (target.startsWith('app/lib/features/$sourceFeature/data/')) {
          fail('presentation/ must not import its data/ layer; go through application/');
        }
      }
    }

    // Rule 6 (packages): presentation never touches transport or storage.
    if (_isPresentation(source) &&
        (package == 'dio' || package == 'drift' || package == 'meetifyy_realtime')) {
      fail('presentation/ must not import dio, drift or meetifyy_realtime');
    }

    // Rule 7: storage has one owner (credentials live in the native session
    // vault, reached only through core/session/session_vault.dart).
    if (package == 'drift' && source.startsWith('app/lib/') && !source.startsWith('app/lib/core/storage/')) {
      fail('only core/storage/ may import drift');
    }
  }
  return violations;
}

Iterable<File> _dartFiles(Directory dir) sync* {
  if (!dir.existsSync()) return;
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final path = entity.path;
    if (!path.endsWith('.dart')) continue;
    if (path.endsWith('.g.dart') || path.endsWith('.freezed.dart')) continue;
    if (path.contains('/.dart_tool/') || path.contains('/build/')) continue;
    yield entity;
  }
}

