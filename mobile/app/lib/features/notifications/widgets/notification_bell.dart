import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/unread_notifications.dart';

/// The header's bell (NotificationBell.jsx): a 38 px glass circle with the
/// outline bell (1.75 stroke; the solid bell in the brand colour while
/// Notifications is open) and a 12 px red dot with a 2 px ring in the surface
/// colour while anything is unread. Spoken as "Notifications, new" then.
class NotificationBell extends ConsumerStatefulWidget {
  const NotificationBell({super.key, required this.onTap, this.active = false});

  final VoidCallback onTap;
  final bool active;

  @override
  ConsumerState<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends ConsumerState<NotificationBell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _popController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );
  late final Animation<double> _popScale = CurvedAnimation(
    parent: _popController,
    curve: const Cubic(0.34, 1.56, 0.64, 1),
  );
  bool _hasBuilt = false;
  bool _wasUnread = false;

  @override
  void dispose() {
    _popController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final unread = ref.watch(unreadNotificationsProvider) > 0;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    if (!_hasBuilt) {
      _hasBuilt = true;
      _wasUnread = unread;
      _popController.value = 1;
    } else if (!_wasUnread && unread) {
      _wasUnread = true;
      if (disableAnimations) {
        _popController.value = 1;
      } else {
        _popController.forward(from: 0);
      }
    } else if (!unread) {
      _wasUnread = false;
    }

    return Pressable(
      onTap: widget.onTap,
      semanticLabel: unread ? 'Notifications, new' : 'Notifications',
      pressedScale: 0.94,
      pressedOpacity: 1,
      child: SizedBox.square(
        dimension: 38,
        child: GlassSurface(
          shape: GlassShape.circle,
          child: Center(
            child: SizedBox.square(
              dimension: 22,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  MeetifyyIcon(
                    widget.active
                        ? MeetifyyIcons.heroBellSolid
                        : MeetifyyIcons.heroBellOutline,
                    size: 22,
                    strokeWidth: 1.75,
                    color: widget.active ? colors.primaryInk : colors.iconBase,
                  ),
                  if (unread)
                    Positioned(
                      top: -3,
                      right: -4,
                      child: ScaleTransition(
                        scale: _popScale,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444),
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.bgWhite, width: 2),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
