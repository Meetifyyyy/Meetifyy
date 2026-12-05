import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'load_failed_state.dart';

/// The pill "Try again" of the Communities panes and community search. Same
/// rule as [LoadFailed]: tapping it turns the label into a spinner in place
/// (the pill keeps its size), taps are ignored, and it spins for at least
/// [LoadFailed.minimumSpin] so a quick failure does not blink. The screen must
/// keep the failure on show while [onRetry] runs.
class RetryPill extends StatefulWidget {
  const RetryPill({super.key, required this.label, required this.onRetry});

  final String label;
  final Future<void> Function() onRetry;

  @override
  State<RetryPill> createState() => _RetryPillState();
}

class _RetryPillState extends State<RetryPill> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await Future.wait<void>([widget.onRetry(), Future<void>.delayed(LoadFailed.minimumSpin)]);
    } on Object {
      // The load shows its own failure through the state it owns.
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: () => unawaited(_retry()),
      enabled: !_retrying,
      semanticLabel: _retrying ? 'Loading' : widget.label,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 17.6),
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: colors.border),
        ),
        alignment: Alignment.center,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: _retrying ? 0 : 1,
              child: Text(
                widget.label,
                style: MeetifyyFonts.interStyle(size: 14.4, weight: FontWeight.w600, color: colors.textMain),
              ),
            ),
            if (_retrying) MeetifyySpinner(size: 16, color: colors.textMuted, semanticLabel: null),
          ],
        ),
      ),
    );
  }
}
