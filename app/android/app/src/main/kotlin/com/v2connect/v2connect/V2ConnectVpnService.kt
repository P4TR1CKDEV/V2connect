package com.v2connect.v2connect

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor

class V2ConnectVpnService : VpnService() {

    companion object {
        const val ACTION_START = "com.v2connect.v2connect.VPN_START"
        const val ACTION_STOP = "com.v2connect.v2connect.VPN_STOP"
        const val ACTION_UPDATE_LIVE = "com.v2connect.v2connect.VPN_UPDATE_LIVE"
        const val ACTION_DISCONNECT_CLICK = "com.v2connect.v2connect.VPN_DISCONNECT_CLICK"

        const val EXTRA_PROFILE_NAME = "profile_name"
        const val EXTRA_HTTP_PORT = "http_port"
        const val EXTRA_STATS = "stats"

        const val CHANNEL_LIVE = "v2connect_live_usage"
        const val CHANNEL_EVENTS = "v2connect_events"
        const val LIVE_NOTIFICATION_ID = 1001
        const val EVENT_NOTIFICATION_ID = 1002

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var onDisconnectRequested: (() -> Unit)? = null

        fun ensureChannels(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val liveCh = NotificationChannel(
                CHANNEL_LIVE,
                "Active Tunnel Data Usage",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Permanent notification showing live tunnel data usage while connected"
                setShowBadge(false)
            }
            val eventCh = NotificationChannel(
                CHANNEL_EVENTS,
                "Connection Status Alerts",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Notifies when V2connect connects, disconnects, or reconnects"
            }
            nm.createNotificationChannel(liveCh)
            nm.createNotificationChannel(eventCh)
        }

        fun postEventNotification(context: Context, title: String, body: String) {
            ensureChannels(context)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pending = PendingIntent.getActivity(
                context, 0, openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notif = Notification.Builder(context, CHANNEL_EVENTS)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setContentIntent(pending)
                .setAutoCancel(true)
                .build()
            nm.notify(EVENT_NOTIFICATION_ID, notif)
        }
    }

    private var vpnInterface: ParcelFileDescriptor? = null
    private var currentTitle: String = "V2connect • Connected"
    private var currentStats: String = "↓0B ↑0B • Connected"

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannels(this)
        when (intent?.action) {
            ACTION_START -> {
                val name = intent.getStringExtra(EXTRA_PROFILE_NAME) ?: "Tunnel"
                val httpPort = intent.getIntExtra(EXTRA_HTTP_PORT, 10809)
                currentTitle = "V2connect • $name"
                currentStats = "↓0B ↑0B • Tunnel active"
                startForeground(LIVE_NOTIFICATION_ID, buildLiveNotification(currentTitle, currentStats))
                establishVpn(name, httpPort)
                isRunning = true
            }
            ACTION_UPDATE_LIVE -> {
                if (isRunning) {
                    val t = intent.getStringExtra(EXTRA_PROFILE_NAME)
                    val s = intent.getStringExtra(EXTRA_STATS)
                    if (!t.isNullOrEmpty()) currentTitle = t
                    if (!s.isNullOrEmpty()) currentStats = s
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.notify(LIVE_NOTIFICATION_ID, buildLiveNotification(currentTitle, currentStats))
                }
            }
            ACTION_DISCONNECT_CLICK -> {
                onDisconnectRequested?.invoke()
                teardown()
            }
            ACTION_STOP -> {
                teardown()
            }
        }
        return START_STICKY
    }

    private fun establishVpn(name: String, httpPort: Int) {
        try {
            vpnInterface?.close()
            val builder = Builder()
                .setSession("V2connect: $name")
                .setMtu(1420)
                .addAddress("10.200.200.1", 24)
                .addDnsServer("1.1.1.1")
                .addDisallowedApplication(packageName)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setHttpProxy(ProxyInfo.buildDirectProxy("127.0.0.1", httpPort))
            }
            vpnInterface = builder.establish()
        } catch (_: Exception) {
        }
    }

    private fun buildLiveNotification(title: String, stats: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this, 1, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = Intent(this, V2ConnectVpnService::class.java).apply {
            action = ACTION_DISCONNECT_CLICK
        }
        val stopPending = PendingIntent.getService(
            this, 2, stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopAction = Notification.Action.Builder(
            null, "Disconnect", stopPending
        ).build()

        return Notification.Builder(this, CHANNEL_LIVE)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(stats)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPending)
            .addAction(stopAction)
            .build()
    }

    private fun teardown() {
        isRunning = false
        try {
            vpnInterface?.close()
        } catch (_: Exception) {}
        vpnInterface = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        teardown()
        super.onDestroy()
    }
}
