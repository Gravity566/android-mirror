package com.local.mirror

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

data class Notif(val key: String, val pkg: String, val app: String, val title: String, val text: String, val time: Long)

object NotifStore {
    val items = LinkedHashMap<String, Notif>()
    @Volatile var version = 0
    @Volatile var service: NotifService? = null
}

class NotifService : NotificationListenerService() {
    override fun onListenerConnected() {
        NotifStore.service = this
        try { activeNotifications?.forEach { add(it) } } catch (_: Exception) {}
    }

    override fun onListenerDisconnected() { NotifStore.service = null }

    override fun onNotificationPosted(sbn: StatusBarNotification) = add(sbn)

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        synchronized(NotifStore.items) { NotifStore.items.remove(sbn.key) }
        NotifStore.version++
        Signal.poke()
    }

    private fun add(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName) return
        val n = sbn.notification
        if (n.flags and android.app.Notification.FLAG_GROUP_SUMMARY != 0) return
        val extras = n.extras
        val title = extras.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = (extras.getCharSequence(android.app.Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(android.app.Notification.EXTRA_TEXT))?.toString() ?: ""
        if (title.isEmpty() && text.isEmpty()) return
        val app = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
        } catch (_: Exception) { sbn.packageName }
        synchronized(NotifStore.items) {
            NotifStore.items[sbn.key] = Notif(sbn.key, sbn.packageName, app, title, text, sbn.postTime)
            while (NotifStore.items.size > 100) NotifStore.items.remove(NotifStore.items.keys.first())
        }
        NotifStore.version++
        Signal.poke()
    }
}
