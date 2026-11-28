import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/session/session_controller.dart';
import '../application/background_search_keeper.dart';
import 'instant_match_chat.dart';
import 'instant_match_sheet.dart';
import 'match_popup.dart';

/// App-root host for Instant Match overlays (Sheet, non-dismissible MatchPopup,
/// and full-screen InstantMatchChat), mounted inside `MeetifyyApp` for verified
/// signed-in users (`DashboardLayoutWrapper.jsx`).
class InstantMatchHost extends ConsumerWidget {
  const InstantMatchHost({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final verified = ref.watch(
      sessionControllerProvider.select((s) => s.user?.isVerified == true),
    );
    if (!verified) return child;
    ref.watch(backgroundSearchKeeperProvider);
    return Stack(
      children: [
        Positioned.fill(child: child),
        const Positioned.fill(child: InstantMatchSheetOverlay()),
        const Positioned.fill(child: MatchPopupOverlay()),
        Positioned.fill(child: InstantMatchChatOverlay(router: router)),
      ],
    );
  }
}
