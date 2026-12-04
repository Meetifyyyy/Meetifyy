import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

bool _warmed = false;

/// Has Android set its text input up before the first field is tapped, without
/// showing the keyboard.
///
/// The first time costs 25-45 ms of the main thread, which Flutter draws on
/// too (measured on the I2208): done on the tap, it froze the start of the
/// composer's first opening after a launch. Call it when nothing is moving.
void warmUpTextInput({required int viewId}) {
  // A focused field may have the keyboard: taking it over would close it.
  final field = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
  if (_warmed || field != null) return;
  _warmed = true;
  TextInput.attach(_NoInput(), TextInputConfiguration(viewId: viewId))
    ..setEditingState(TextEditingValue.empty)
    ..close();
}

/// Takes nothing: its connection is closed at once.
class _NoInput with TextInputClient {
  @override
  TextEditingValue? get currentTextEditingValue => null;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void connectionClosed() {}

  @override
  void performAction(TextInputAction action) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void updateEditingValue(TextEditingValue value) {}

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}
}
