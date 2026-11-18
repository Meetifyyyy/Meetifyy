import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../application/unread_notifications.dart';

/// The header's bell (NotificationBell.jsx): a 38 px glass circle with the
/// outline bell (1.75 stroke; the solid bell in the brand colour while
/// Notifications is open) and a 12 px red dot with a 2 px ring in the surface
/// colour while anything is unread. Spoken as "Notifications, new" then.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key, required this.onTap, this.active = false});

  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final unread = ref.watch(unreadNotificationsProvider) > 0;
    return Pressable(
      onTap: onTap,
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
                    active ? MeetifyyIcons.heroBellSolid : MeetifyyIcons.heroBellOutline,
                    size: 22,
                    strokeWidth: 1.75,
                    color: active ? colors.primary : colors.iconBase,
                  ),
                  if (unread)
                    Positioned(
                      top: -3,
                      right: -4,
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
