import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/version/version_gate.dart';
import 'package:meetifyy/core/version/version_policy.dart';

/// Ported from core/version/__tests__/compareVersions.test.js.
void main() {
  group('parseVersion', () {
    test('reads a plain store version', () {
      expect(parseVersion('1.2.3'), [1, 2, 3]);
      expect(parseVersion('1.0'), [1, 0]);
      expect(parseVersion('12'), [12]);
    });

    test('tolerates surrounding whitespace', () {
      expect(parseVersion('  1.2.3  '), [1, 2, 3]);
    });

    for (final (label, input) in [
      ('a v prefix', 'v1.2.3'),
      ('a prerelease suffix', '1.2.3-beta'),
      ('build metadata', '1.2.3+build7'),
      ('a commit sha', 'a1b2c3d'),
      ('an empty string', ''),
      ('whitespace only', '   '),
      ('null', null),
    ]) {
      test('refuses to guess at $label', () => expect(parseVersion(input), isNull));
    }
  });

  group('compareVersions', () {
    test('orders by each segment in turn', () {
      expect(compareVersions('1.0.0', '2.0.0'), -1);
      expect(compareVersions('2.0.0', '1.0.0'), 1);
      expect(compareVersions('1.2.0', '1.10.0'), -1);
      expect(compareVersions('1.0.9', '1.0.10'), -1);
    });

    test('compares numerically, not alphabetically', () {
      expect(compareVersions('1.10.0', '1.9.0'), 1);
    });

    test('treats missing segments as zero', () {
      expect(compareVersions('1.0', '1.0.0'), 0);
      expect(compareVersions('1', '1.0.0'), 0);
      expect(compareVersions('1.0', '1.0.1'), -1);
    });

    test('is null when either side is unreadable', () {
      expect(compareVersions('1.0.0', 'nonsense'), isNull);
      expect(compareVersions(null, '1.0.0'), isNull);
    });
  });

  group('evaluateVersion', () {
    test('blocks a build below the minimum', () {
      expect(evaluateVersion(current: '1.0.0', minimum: '1.1.0', latest: '1.2.0'), VersionVerdict.blocked);
    });

    test('nudges a build between the minimum and the latest', () {
      expect(evaluateVersion(current: '1.1.0', minimum: '1.1.0', latest: '1.2.0'), VersionVerdict.outdated);
    });

    test('is happy on the latest build', () {
      expect(evaluateVersion(current: '1.2.0', minimum: '1.1.0', latest: '1.2.0'), VersionVerdict.ok);
    });

    test('is happy on a build newer than the server knows about', () {
      expect(evaluateVersion(current: '1.3.0', minimum: '1.1.0', latest: '1.2.0'), VersionVerdict.ok);
    });

    test('gates nobody when the thresholds are the 0.0.0 defaults', () {
      expect(evaluateVersion(current: '1.0.0', minimum: '0.0.0', latest: '0.0.0'), VersionVerdict.ok);
    });

    // Fail-open: a typo on the server or a missing version must never wall
    // anyone out. A readable latest beside an unreadable minimum may still nudge.
    for (final (label, current, minimum, latest) in [
      ('an unreadable minimum', '1.0.0', 'oops', '1.2.0'),
      ('an unreadable current version', null, '1.1.0', '1.2.0'),
      ('a missing minimum', '1.0.0', null, null),
      ('everything missing', null, null, null),
    ]) {
      test('never blocks on $label', () {
        expect(evaluateVersion(current: current, minimum: minimum, latest: latest), isNot(VersionVerdict.blocked));
      });
    }

    test('still blocks when only the latest is unreadable', () {
      expect(evaluateVersion(current: '1.0.0', minimum: '1.1.0', latest: 'oops'), VersionVerdict.blocked);
    });
  });

  test('storeLink accepts only https and the Play Store scheme', () {
    expect(storeLink('https://play.google.com/store/apps/details?id=app.meetifyy')?.host, 'play.google.com');
    expect(storeLink(' market://details?id=app.meetifyy ')?.scheme, 'market');
    expect(storeLink('http://example.test'), isNull);
    expect(storeLink('javascript:alert(1)'), isNull);
    expect(storeLink('intent://x#Intent;end'), isNull);
    expect(storeLink(''), isNull);
    expect(storeLink(null), isNull);
  });
}
