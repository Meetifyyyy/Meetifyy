// Enforces the dependency rules in mobile/docs/03-architecture.md §3.
//
//   cd mobile && dart run tool/check_imports.dart
//
// Exits 1 and lists every violation. Run with `flutter analyze` (both must be
// clean before anything is marked done). Pure dart:io; no packages.

import 'dart:io';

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

late final String _root;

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

    // Rule 7: storage and credentials have one owner each.
    if (package == 'drift' && source.startsWith('app/lib/') && !source.startsWith('app/lib/core/storage/')) {
      fail('only core/storage/ may import drift');
    }
    if (package == 'flutter_secure_storage' && !source.startsWith('app/lib/core/session/')) {
      fail('only core/session/ may import flutter_secure_storage');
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

void main(List<String> args) {
  final script = File(Platform.script.toFilePath()).absolute;
  _root = script.parent.parent.path; // mobile/
  final roots = [
    'app/lib',
    'packages/meetifyy_api/lib',
    'packages/meetifyy_realtime/lib',
    'packages/meetifyy_ui/lib',
  ];
  final violations = <Violation>[];
  var files = 0;
  for (final root in roots) {
    for (final file in _dartFiles(Directory('$_root/$root'))) {
      files++;
      violations.addAll(_check(file.absolute));
    }
  }
  if (violations.isEmpty) {
    stdout.writeln('check_imports: $files files, no violations');
    return;
  }
  for (final v in violations) {
    stderr.writeln(v);
  }
  stderr.writeln('check_imports: ${violations.length} violation(s) in $files files');
  exitCode = 1;
}
