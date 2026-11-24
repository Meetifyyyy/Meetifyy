import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/push/push_controller.dart';

/// Contextual push notification opt-in banner shown on the `All notifications`
/// tab (`shared/push/PushOptInCard.jsx` + `.module.css`).
class PushOptInCard extends ConsumerStatefulWidget {
  const PushOptInCard({super.key});

  @override
  ConsumerState<PushOptInCard> createState() => _PushOptInCardState();
}

class _PushOptInCardState extends ConsumerState<PushOptInCard> {
  bool _busy = false;

  Future<void> _onTurnOn() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(pushControllerProvider.notifier);
      await controller.enablePush(silent: true);
      if (mounted) {
        await controller.dismissOptInCard();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final push = ref.watch(pushControllerProvider);
    if (!push.shouldShowOptInCard) return const SizedBox.shrink();

    final colors = context.colors;
    final controller = ref.read(pushControllerProvider.notifier);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: colors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Know when it happens',
            style: MeetifyyFonts.interStyle(
              size: 13,
              weight: FontWeight.w500,
              height: 1.35,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Get a notification for messages, replies and invites, even when Meetifyy is closed. You can choose which ones in Settings.',
            style: MeetifyyFonts.interStyle(
              size: 13,
              height: 1.5,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Pressable(
                onTap: _busy
                    ? null
                    : () => unawaited(controller.dismissOptInCard()),
                child: Opacity(
                  opacity: _busy ? 0.6 : 1.0,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9999),
                      border: Border.all(color: colors.borderLight),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'Not now',
                      style: MeetifyyFonts.interStyle(
                        size: 14,
                        weight: FontWeight.w600,
                        height: 1.2,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Pressable(
                onTap: _busy ? null : () => unawaited(_onTurnOn()),
                child: Opacity(
                  opacity: _busy ? 0.6 : 1.0,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(9999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'Turn on',
                      style: MeetifyyFonts.interStyle(
                        size: 14,
                        weight: FontWeight.w600,
                        height: 1.2,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
