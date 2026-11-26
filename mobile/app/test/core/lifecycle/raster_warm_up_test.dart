import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/raster_warm_up.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The first frame draws the warm-up scene (R-24); two frames later it is
/// gone, and the app under it keeps its state.
void main() {
  testWidgets('the scene is drawn first, then removed without rebuilding the app', (tester) async {
    await tester.pumpWidget(
      MeetifyyTheme(
        data: MeetifyyThemeData.light,
        child: const Directionality(textDirection: TextDirection.ltr, child: RasterWarmUp(child: _Counter())),
      ),
    );
    expect(find.byType(GlassSurface), findsWidgets);
    final state = tester.state<_CounterState>(find.byType(_Counter));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byType(GlassSurface), findsNothing);
    expect(identical(tester.state<_CounterState>(find.byType(_Counter)), state), isTrue,
        reason: 'the app under the warm-up is not rebuilt from scratch');
  });
}

class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
