package com.local.mirror

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.database.ContentObserver
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Telephony
import android.telephony.TelephonyManager

class CompanionService : Service() {
    private var server: HttpServer? = null

    private val phoneReceiver = object : BroadcastReceiver() {
        @Suppress("DEPRECATION")
        override fun onReceive(c: Context, i: Intent) {
            val num = i.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
            if (!num.isNullOrEmpty()) Api.incoming = num
            Signal.poke()
        }
    }

    private val smsObserver = object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) { Api.smsVersion++; Signal.poke() }
    }

    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Lang.load(this)
        if (server != null) return START_STICKY
        Pairing.refresh()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("conn", t("Connection"), NotificationManager.IMPORTANCE_LOW))
        val notif = Notification.Builder(this, "conn")
            .setContentTitle(t("Android Mirror is running"))
            .setContentText(t("Your Mac can connect on this Wi-Fi network"))
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(true).build()
        startForeground(1, notif)

        val api = Api(applicationContext)
        val s = HttpServer(8765) { api.handle(it) }
        s.start()
        server = s
        port = s.boundPort

        registerReceiver(phoneReceiver, IntentFilter("android.intent.action.PHONE_STATE"))
        try { contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, smsObserver) } catch (_: Exception) {}

        running = true
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        try { unregisterReceiver(phoneReceiver) } catch (_: Exception) {}
        contentResolver.unregisterContentObserver(smsObserver)
        server?.stop()
        server = null
        super.onDestroy()
    }

    companion object {
        @Volatile var running = false
        @Volatile var port = 8765
    }
}
