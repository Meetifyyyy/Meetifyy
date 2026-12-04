import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  Simulation spring() => SpringSimulation(SpringDescription.withDampingRatio(mass: 1, stiffness: 340), 0, 1, 0);

  test('a stall is not played: the motion goes on from where it was', () {
    final steady = SteadySimulation(spring());
    steady.x(0);
    steady.x(0.016);
    // 60 ms blocked: one frame's worth of movement, not four.
    expect(steady.x(0.076), closeTo(spring().x(0.016 + 1 / 60), 1e-9));
    expect(steady.x(0.092), closeTo(spring().x(0.032 + 1 / 60), 1e-9));
  });

  test('smooth frames, and a long absence, play as they are', () {
    final steady = SteadySimulation(spring());
    for (var t = 0.0; t < 0.2; t += 0.016) {
      expect(steady.x(t), spring().x(t));
    }
    expect(steady.x(2), closeTo(1, 0.001));
    expect(steady.isDone(2), isTrue);
  });
}
