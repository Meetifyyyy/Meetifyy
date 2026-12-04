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

  /// The raw keyboard inset listenable without registering a widget build
  /// dependency. Stateful widgets and render objects can subscribe directly so
  /// keyboard animation frames never trigger `build()`.
  static ValueListenable<double>? listenableOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<KeyboardInset>()?.notifier;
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

/// Keeps [child] clear of the keyboard: padded at the bottom by the keyboard
/// or by [base], whichever is taller, plus [padding].
///
/// Use this instead of reading [KeyboardInset.of] in a page's `build`: the
/// keyboard moves on every frame, and a page that reads it there rebuilds on
/// every frame, even a tab that is not on screen. Here only the padding does.
class KeyboardPadding extends StatelessWidget {
  const KeyboardPadding({super.key, required this.base, this.padding = EdgeInsets.zero, required this.child})
    : _less = 0;

  /// Only what the keyboard covers beyond [base], for a list whose own padding
  /// already has [base] in it.
  const KeyboardPadding.beyond({super.key, required this.base, required this.child})
    : padding = EdgeInsets.zero,
      _less = base;

  final double base;
  final EdgeInsets padding;
  final double _less;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget padded(double keyboard, Widget child) => Padding(
      padding: padding.copyWith(bottom: padding.bottom + math.max(base, keyboard) - _less),
      child: child,
    );
    final inset = KeyboardInset.listenableOf(context);
    if (inset == null) return padded(MediaQuery.viewInsetsOf(context).bottom, child);
    return ValueListenableBuilder<double>(
      valueListenable: inset,
      builder: (context, keyboard, child) => padded(keyboard, child!),
      child: child,
    );
  }
}

/// The room [base] (a navigation bar, a docked bar) needs at the end of a page
/// that [KeyboardPadding] already ends at the keyboard: it closes up as the
/// keyboard covers what it was for, so no blank space is left to scroll into.
class KeyboardClearance extends StatelessWidget {
  const KeyboardClearance({super.key, required this.base});

  final double base;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: math.max(0, base - KeyboardInset.of(context)));
}

/// Opens the keyboard for [field], as a tap on its text does. Focus alone is
/// not enough: a field keeps it when Back closes the keyboard, and asking a
/// focused field for focus does nothing.
void openKeyboard(FocusNode field) {
  final editable = field.context?.findAncestorStateOfType<EditableTextState>();
  if (editable == null) return field.requestFocus();
  editable.requestKeyboard();
}

/// Makes the whole box drawn around a text field open it, not only its text.
class FieldTapArea extends StatelessWidget {
  const FieldTapArea({super.key, required this.focusNode, required this.child});

  final FocusNode focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onTap: () => openKeyboard(focusNode),
    child: child,
  );
}

/// Tells a page when the keyboard opens or closes, and nothing in between.
mixin KeyboardWatcher<T extends StatefulWidget> on State<T> {
  ValueListenable<double>? _inset;

  bool get keyboardOpen => _open;
  bool _open = false;

  /// The keyboard started to open, or finished closing. Call `setState` here
  /// if what is drawn depends on [keyboardOpen].
  void onKeyboardChanged() {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = KeyboardInset.listenableOf(context);
    if (!identical(inset, _inset)) {
      _inset?.removeListener(_read);
      _inset = inset;
      inset?.addListener(_read);
    }
    _update(inset?.value ?? MediaQuery.viewInsetsOf(context).bottom);
  }

  void _read() => _update(_inset!.value);

  void _update(double keyboard) {
    final open = keyboard > 0;
    if (open == _open) return;
    _open = open;
    onKeyboardChanged();
  }

  @override
  void dispose() {
    _inset?.removeListener(_read);
    super.dispose();
  }
}
