// The large-text sweep (D-099): runs the app's tests at 1.3x and at 2.0x
// (Android's largest font size) and fails on any layout overflow, listing
// each overflowing widget by source line and its worst overflow.
//
//   cd mobile && dart run tool/check_text_scale.dart [--scale=2.0] [test paths...]
//
// Phone-sized tests (usePhone) take the scale from MEETIFYY_TEST_TEXT_SCALE,
// and every app test measures with the real fonts (test/flutter_test_config),
// so what overflows here overflows on the phone. Other assertion failures at a
// large scale are expected (tests check exact 1.0x geometry) and are counted,
// not failed. Set FLUTTER to the flutter binary when it is not on PATH.

import 'dart:convert';
import 'dart:io';

const defaultScales = ['1.3', '2.0'];

Future<void> main(List<String> arguments) async {
  // --scale=2.0 runs one scale; any other arguments are test paths.
  final scaleArgs = [for (final a in arguments) if (a.startsWith('--scale=')) a.substring(8)];
  final scales = scaleArgs.isEmpty ? defaultScales : scaleArgs;
  final args = [for (final a in arguments) if (!a.startsWith('--scale=')) a];
  final mobile = File(Platform.script.toFilePath()).absolute.parent.parent.path;
  final flutter = Platform.environment['FLUTTER'] ?? 'flutter';
  var overflowed = false;
  for (final scale in scales) {
    stdout.writeln('== text scale $scale');
    final run = await Process.run(
      flutter,
      ['test', '--concurrency=1', '--dart-define=MEETIFYY_TEST_TEXT_SCALE=$scale', ...args],
      workingDirectory: '$mobile/app',
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final output = '${run.stdout}\n${run.stderr}';
    final sites = overflowSites(output);
    final summary = RegExp(r'\+(\d+)(?: ~\d+)?(?: -(\d+))?: (?:All tests passed|Some tests failed)').allMatches(output).lastOrNull;
    if (summary == null) {
      stderr.writeln('flutter test did not run to the end (exit ${run.exitCode}):');
      stderr.writeln(output.split('\n').reversed.take(30).toList().reversed.join('\n'));
      exitCode = 2;
      return;
    }
    stdout.writeln('${summary.group(1)} passed, ${summary.group(2) ?? 0} failed '
        '(failures other than overflow are expected at a large scale)');
    if (sites.isEmpty) {
      stdout.writeln('no overflow');
      continue;
    }
    overflowed = true;
    for (final site in sites) {
      stdout.writeln('  ${site.location}  overflows ${site.worst.toStringAsFixed(1)} px ${site.side} (${site.count}x)');
      if (site.test.isNotEmpty) stdout.writeln('      first seen in ${site.test}');
    }
  }
  if (overflowed) exitCode = 1;
}

class OverflowSite {
  OverflowSite(this.location, this.side);
  final String location;
  final String side;
  double worst = 0;
  int count = 0;
  String test = '';
}

/// For an overflow with no source line (built by a framework widget): its
/// first ancestors from the report's `creator:` chain.
String _chain(String block) {
  final m = RegExp(r'creator: ([^\n]+)').firstMatch(block);
  if (m == null) return '(unattributed)';
  final parts = m.group(1)!.split(' ← ').take(6).join(' < ');
  return '(no source line) $parts';
}

/// Overflow reports in a `flutter test` log, one entry per widget site.
List<OverflowSite> overflowSites(String output) {
  final overflow = RegExp(r'A Render\w+ overflowed by ([\d.]+) pixels on the (\w+)');
  final creator = RegExp(r'The relevant error-causing widget was:\s*\n\s*\S+(?:\s+\S+)?:?\s*\S*?((?:lib|test)/[^\s:]+:\d+)');
  final testLine = RegExp(r'\d\d:\d\d \+\d+(?: ~\d+)?(?: -\d+)?: (?:\S*/app/)?(test/[^:]+: .+)$', multiLine: true);
  final sites = <String, OverflowSite>{};
  final blocks = output.split('EXCEPTION CAUGHT BY RENDERING LIBRARY');
  for (var i = 1; i < blocks.length; i++) {
    final block = blocks[i];
    final o = overflow.firstMatch(block);
    if (o == null) continue;
    final where = creator.firstMatch(block)?.group(1) ?? _chain(block);
    final key = '$where ${o.group(2)}';
    final site = sites.putIfAbsent(key, () => OverflowSite(where, o.group(2)!));
    site.count++;
    if (site.test.isEmpty) site.test = testLine.allMatches(blocks[i - 1]).lastOrNull?.group(1) ?? '';
    final px = double.parse(o.group(1)!);
    if (px > site.worst) site.worst = px;
  }
  return sites.values.toList()..sort((a, b) => b.worst.compareTo(a.worst));
}
