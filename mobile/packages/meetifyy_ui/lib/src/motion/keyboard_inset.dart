import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Where the on-screen keyboard's top edge is, as a distance from the bottom
/// of the screen in logical pixels (the IME inset, navigation bar included),
/// for the frame being built.
///
/// The app provides a prediction that moves with the keyboard
/// (mobile/docs/03-architecture.md §12, R-16); without a scope this reads
/// the inset Flutter reports, which trails the keyboard by a frame or two.
/// The keyboard overlays the page: nothing resizes for it, and each surface
/// that must stay above it asks here.
class KeyboardInset extends InheritedNotifier<ValueListenable<double>> {
  const KeyboardInset({super.key, required ValueListenable<double> inset, required super.child})
      : super(notifier: inset);

  /// The keyboard's inset for [context], rebuilding it as the keyboard moves.
  static double of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<KeyboardInset>();
    final predicted = scope?.notifier;
    if (predicted != null) return predicted.value;
    return MediaQuery.viewInsetsOf(context).bottom;
  }
}

/// Lifts a bottom-docked [child] (a composer, a chat input) so it stays on
/// the keyboard: by the keyboard's inset less [base], the part of the screen
/// the child already clears (usually the navigation bar it sits above). A
/// compositor translation, no layout, as the web's `--kb-*` transform.
class KeyboardLift extends StatelessWidget {
  const KeyboardLift({super.key, this.base, required this.child});

  /// Defaults to the navigation bar's height (`MediaQuery.viewPaddingOf`).
  final double? base;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final clear = base ?? MediaQuery.viewPaddingOf(context).bottom;
    final lift = math.max(0.0, KeyboardInset.of(context) - clear);
    return Transform.translate(offset: Offset(0, -lift), child: child);
  }
}
