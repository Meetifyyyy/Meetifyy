import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Fails when a design token drifts from the website's
/// frontend/src/styles/variables.css (mobile/docs/05-design-system.md §2).
void main() {
  final cssFile = File('../../../frontend/src/styles/variables.css');

  late Map<String, String> root;
  late Map<String, String> dark;
  late Map<String, String> phoneDark;

  Map<String, String> declarations(String block) {
    final out = <String, String>{};
    for (final m in RegExp(r'--([\w-]+)\s*:\s*([^;]+);').allMatches(block)) {
      out[m.group(1)!] = m.group(2)!.trim();
    }
    return out;
  }

  String blockAfter(String css, String selector, {int from = 0}) {
    final start = css.indexOf(selector, from);
    expect(start, isNonNegative, reason: 'selector $selector not found in variables.css');
    final open = css.indexOf('{', start);
    var depth = 0;
    for (var i = open; i < css.length; i++) {
      if (css[i] == '{') depth++;
      if (css[i] == '}') {
        depth--;
        if (depth == 0) return css.substring(open + 1, i);
      }
    }
    fail('unbalanced braces after $selector');
  }

  setUpAll(() {
    expect(cssFile.existsSync(), isTrue, reason: 'run from packages/meetifyy_ui inside the repository');
    final css = cssFile.readAsStringSync().replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
    root = declarations(blockAfter(css, ':root {'));
    dark = {...root, ...declarations(blockAfter(css, '[data-theme="dark"] {'))};
    final media = css.indexOf('@media (max-width: 768px)');
    phoneDark = declarations(blockAfter(css, "[data-theme='dark']", from: media));
  });

  Color parse(String value) {
    final v = value.trim();
    final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(v);
    if (hex != null) return Color(0xFF000000 | int.parse(hex.group(1)!, radix: 16));
    final fn = RegExp(r'^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$').firstMatch(v);
    if (fn != null) {
      return Color.fromRGBO(
        int.parse(fn.group(1)!),
        int.parse(fn.group(2)!),
        int.parse(fn.group(3)!),
        double.parse(fn.group(4) ?? '1'),
      );
    }
    throw FormatException('not a colour: $value');
  }

  bool isColour(String value) => RegExp(r'^(#[0-9a-fA-F]{6}|rgba?\()').hasMatch(value.trim());

  void expectSame(Color actual, Color expected, String what) {
    expect(actual.toARGB32(), expected.toARGB32(), reason: what);
  }

  for (final theme in ['light', 'dark']) {
    test('$theme colours match variables.css', () {
      final css = theme == 'light' ? root : dark;
      final colors = theme == 'light' ? MeetifyyColors.light : MeetifyyColors.dark;
      var compared = 0;
      for (final name in MeetifyyColors.cssNames) {
        final value = css[name];
        if (value == null || !isColour(value)) continue;
        expectSame(colors.byCssName(name)!, parse(value), '$theme --$name');
        compared++;
      }
      expect(compared, greaterThanOrEqualTo(25), reason: 'too few tokens compared; parser broke?');
    });
  }

  test('glass and empty-cover values match', () {
    expectSame(MeetifyyColors.light.glass, parse(root['bg-glass']!), 'light --bg-glass');
    expectSame(MeetifyyColors.dark.glass, parse(dark['bg-glass']!), 'dark --bg-glass');
    for (final (theme, css, colors) in [('light', root, MeetifyyColors.light), ('dark', dark, MeetifyyColors.dark)]) {
      final stops = RegExp(r'#[0-9a-fA-F]{6}').allMatches(css['empty-cover-gradient']!).map((m) => parse(m.group(0)!)).toList();
      expectSame(colors.emptyCoverStart, stops[0], '$theme empty cover start');
      expectSame(colors.emptyCoverEnd, stops[1], '$theme empty cover end');
    }
  });

  test('phone-width dark surface is pure black', () {
    expectSame(MeetifyyColors.dark.surfaceScreenCompact, parse(phoneDark['color-surface-screen']!), 'dark phone --color-surface-screen');
    expect(MeetifyyColors.dark.surfaceScreen(393), MeetifyyColors.dark.surfaceScreenCompact);
    expect(MeetifyyColors.dark.surfaceScreen(1024), MeetifyyColors.dark.bgWhite);
  });

  test('type scale, radii and nav height match', () {
    double px(String value) {
      final v = value.split('/').first.trim();
      if (v.endsWith('rem')) return double.parse(v.replaceAll('rem', '')) * 16;
      if (v.endsWith('px')) return double.parse(v.replaceAll('px', ''));
      return double.parse(v);
    }

    final sizes = {
      'font-size-2xs': TypeScale.size2xs,
      'font-size-xs': TypeScale.sizeXs,
      'font-size-sm': TypeScale.sizeSm,
      'font-size-base': TypeScale.sizeBase,
      'font-size-md': TypeScale.sizeMd,
      'font-size-lg': TypeScale.sizeLg,
      'font-size-xl': TypeScale.sizeXl,
      'font-size-2xl': TypeScale.size2xl,
      'font-size-3xl': TypeScale.size3xl,
      'radius-sm': Radii.sm,
      'radius-md': Radii.md,
      'radius-lg': Radii.lg,
      'radius-xl': Radii.xl,
      'community-card-radius': Radii.communityCard,
    };
    for (final MapEntry(:key, :value) in sizes.entries) {
      expect(px(root[key]!), closeTo(value, 0.001), reason: '--$key');
    }
    // The app's nav is taller than the web's on purpose (owner, 2026-11-27:
    // a name under each icon), so it is pinned on its own.
    expect(LayoutTokens.bottomNavHeight, 64);
    final leading = {
      'leading-tight': TypeScale.leadingTight,
      'leading-snug': TypeScale.leadingSnug,
      'leading-normal': TypeScale.leadingNormal,
      'leading-relaxed': TypeScale.leadingRelaxed,
    };
    for (final MapEntry(:key, :value) in leading.entries) {
      expect(double.parse(root[key]!), value, reason: '--$key');
    }
    expect(root['tracking-tight'], '-0.02em');
    expect(root['community-avatar-radius'], '28%');
    expect(Radii.communityAvatar(52), closeTo(52 * 0.28, 1e-9));
  });

  test('CSS shadow blur converts to the same Gaussian', () {
    final shadow = cssShadow(0, 4, 12, const Color(0xFF000000));
    // Flutter's own conversion must land on the CSS sigma (blur / 2).
    expect(Shadow.convertRadiusToSigma(shadow.blurRadius), closeTo(6, 1e-9));
  });
}
