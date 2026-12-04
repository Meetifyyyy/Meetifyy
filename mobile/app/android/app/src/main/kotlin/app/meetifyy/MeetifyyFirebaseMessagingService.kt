package app.meetifyy

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * Handles FCM token rotation (`onNewToken`) so the Dart layer can re-register
 * immediately against the active session. Foreground push notifications are
 * intentionally not surfaced as OS tray banners because live Socket.IO drives
 * the in-app NotificationBanner and unread counters.
 */
class MeetifyyFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        PushChannel.notifyTokenRefresh(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        // Foreground alerts arrive over Socket.IO with the in-app notification banner.
    }
}
