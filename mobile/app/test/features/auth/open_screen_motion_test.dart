import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/widgets/open_screen_motion.dart';

void main() {
  test('the spring settles on its target without overshoot (critically damped)', () {
    var x = 0.0;
    var v = 0.0;
    var peak = 0.0;
    for (var i = 0; i < 120; i++) {
      final next = OpenScreenMotion.stepSpring(x, v, 1, 1 / 60);
      x = next.x;
      v = next.v;
      if (x > peak) peak = x;
    }
    expect(x, closeTo(1, 1e-3));
    expect(peak, lessThanOrEqualTo(1.0001));
  });

  test('a long frame is capped at 64 ms of integration', () {
    final capped = OpenScreenMotion.stepSpring(0, 0, 1, 0.5);
    final exact = OpenScreenMotion.stepSpring(0, 0, 1, 0.064);
    expect(capped.x, closeTo(exact.x, 1e-12));
  });

  group('settling a drag', () {
    int settle(double pos, double start, double speed, {bool released = true}) =>
        OpenScreenMotion.settleTarget(pos: pos, startPos: start, speed: speed, released: released, last: 2);

    test('past 20 % turns the page; short of it springs back', () {
      expect(settle(0.25, 0, 0), 1);
      expect(settle(0.15, 0, 0), 0);
      expect(settle(0.75, 1, 0), 0);
      expect(settle(0.85, 1, 0), 1);
    });

    test('a flick over 450 px/s turns the page whatever the distance', () {
      expect(settle(0.05, 0, -600), 1);
      expect(settle(0.95, 1, 600), 0);
    });

    test('never more than one page from the start, never past the ends', () {
      expect(settle(1.9, 0, -2000), 1);
      expect(settle(-0.1, 0, 2000), 0);
    });

    test('a cancelled gesture settles on the nearest page', () {
      expect(settle(0.6, 0, -900, released: false), 1);
      expect(settle(0.4, 0, 0, released: false), 0);
    });
  });

  group('blobs', () {
    const size = Size(392.7, 875.6);

    test('start at their anchors', () {
      final blobs = OpenScreenMotion.blobsAt(0, size, 2);
      // Blob 0 starts at anchor (0.98, 0.03) with radius 0.42 × short side,
      // shrunk only if two would touch.
      expect(blobs[0].centre.dx, closeTo(0.98 * size.width, 1e-6));
      expect(blobs[0].centre.dy, closeTo(0.03 * size.height, 1e-6));
      expect(blobs[0].radius, lessThanOrEqualTo(0.42 * size.width + 1e-9));
    });

    test('a page later each blob has moved to the next anchor', () {
      final blobs = OpenScreenMotion.blobsAt(1, size, 2);
      expect(blobs[0].centre.dx, closeTo(1.0 * size.width, 1e-6));
      expect(blobs[0].centre.dy, closeTo(1.0 * size.height, 1e-6));
      expect(blobs[2].centre.dx, closeTo(0.98 * size.width, 1e-6));
    });

    test('never overlap: at least 8 px apart at every position', () {
      for (var p = 0.0; p <= 2.0; p += 0.05) {
        final blobs = OpenScreenMotion.blobsAt(p, size, 2);
        for (var i = 0; i < 3; i++) {
          for (var j = i + 1; j < 3; j++) {
            final gap = (blobs[i].centre - blobs[j].centre).distance - blobs[i].radius - blobs[j].radius;
            expect(gap, greaterThanOrEqualTo(8 - 1e-6), reason: 'p=$p blobs $i,$j');
          }
        }
      }
    });
  });
}
