/// Notifications feature (P1 bell + P7 screen, grouping, invitations, target routing).
library;

export 'application/notifications_controller.dart'
    show NotificationsController, NotificationsState, notificationsControllerProvider;
export 'application/unread_notifications.dart'
    show UnreadNotifications, unreadNotificationsProvider;
export 'domain/group_notifications.dart'
    show DateBucket, GroupedNotification, NotificationSection, bucketAndGroupNotifications, groupNotificationBucket, othersLabel;
export 'domain/invite_lifecycle.dart'
    show InviteLifecycleStatus, inviteFromNotification, mergeInvitations, resolveInviteStatus;
export 'domain/notification_target.dart'
    show formatNotificationTime, isActivityJoinNotification, isModerationNotification, notificationActionText, notificationTargetPath;
export 'screens/notifications_screen.dart' show NotificationsScreen;
export 'widgets/notification_bell.dart' show NotificationBell;
