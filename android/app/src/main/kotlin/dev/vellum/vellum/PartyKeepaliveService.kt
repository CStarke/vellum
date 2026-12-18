package dev.vellum.vellum

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel

/**
 * Coordinates Android network-handoff callbacks, Wi-Fi locks, and a lightweight
 * fallback foreground service for active Listening Party sessions.
 */
object PartyKeepaliveController {
    private const val CHANNEL_NAME = "dev.vellum.vellum/party_keepalive"

    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var isActive = false
    private var lastTransportSignature: String? = null
    private var lastNetworkNotifyMs = 0L

    fun attachChannel(context: Context, methodChannel: MethodChannel) {
        appContext = context.applicationContext
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepaliveState" -> {
                    val active = call.argument<Boolean>("active") == true
                    val roomCode = call.argument<String>("roomCode")
                    val needsFallbackService = call.argument<Boolean>("needsFallbackService") == true
                    updateState(
                        context = appContext ?: context.applicationContext,
                        active = active,
                        roomCode = roomCode,
                        needsFallbackService = needsFallbackService,
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detachChannel(methodChannel: MethodChannel) {
        if (channel === methodChannel) {
            channel = null
        }
    }

    fun notifyLeaveFromNotification() {
        mainHandler.post {
            channel?.invokeMethod("onNotificationLeave", null)
        }
    }

    private fun notifyNetworkChanged() {
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastNetworkNotifyMs < 750L) return
        lastNetworkNotifyMs = now
        mainHandler.post {
            if (isActive) {
                channel?.invokeMethod("onNetworkChanged", null)
            }
        }
    }

    fun updateState(
        context: Context,
        active: Boolean,
        roomCode: String?,
        needsFallbackService: Boolean,
    ) {
        isActive = active
        if (active) {
            acquireWifiLock(context)
            registerNetworkCallback(context)
            if (needsFallbackService) {
                val intent = Intent(context, PartyKeepaliveService::class.java).apply {
                    action = PartyKeepaliveService.ACTION_START
                    putExtra(PartyKeepaliveService.EXTRA_ROOM_CODE, roomCode ?: "")
                }
                try {
                    ContextCompat.startForegroundService(context, intent)
                } catch (_: Exception) {
                    // Fallback service cannot be started from a restricted state; ignore safely.
                }
            } else {
                stopFallbackService(context)
            }
        } else {
            unregisterNetworkCallback(context)
            releaseWifiLock()
            stopFallbackService(context)
        }
    }

    private fun stopFallbackService(context: Context) {
        try {
            val stopIntent = Intent(context, PartyKeepaliveService::class.java).apply {
                action = PartyKeepaliveService.ACTION_STOP
            }
            context.stopService(stopIntent)
        } catch (_: Exception) {}
    }

    private fun acquireWifiLock(context: Context) {
        try {
            if (wifiLock == null) {
                val wifiManager =
                    context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        ?: return
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wifiManager.createWifiLock(mode, "dev.vellum.vellum:PartyWifiLock").apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLock?.isHeld == false) {
                wifiLock?.acquire()
            }
        } catch (_: Exception) {}
    }

    private fun releaseWifiLock() {
        try {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun registerNetworkCallback(context: Context) {
        if (networkCallback != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        lastTransportSignature = currentTransportSignature(cm)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                lastTransportSignature = currentTransportSignature(cm)
                notifyNetworkChanged()
            }

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                val sig = buildTransportSignature(capabilities)
                if (sig != lastTransportSignature) {
                    lastTransportSignature = sig
                    notifyNetworkChanged()
                }
            }

            override fun onLost(network: Network) {
                lastTransportSignature = null
            }
        }
        try {
            cm.registerDefaultNetworkCallback(callback)
            networkCallback = callback
        } catch (_: Exception) {}
    }

    private fun unregisterNetworkCallback(context: Context) {
        val callback = networkCallback ?: return
        networkCallback = null
        lastTransportSignature = null
        try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.unregisterNetworkCallback(callback)
        } catch (_: Exception) {}
    }

    private fun currentTransportSignature(cm: ConnectivityManager): String? {
        val active = cm.activeNetwork ?: return null
        val caps = cm.getNetworkCapabilities(active) ?: return null
        return buildTransportSignature(caps)
    }

    private fun buildTransportSignature(caps: NetworkCapabilities): String {
        val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        val cell = caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        val vpn = caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        val validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        return "$wifi|$cell|$vpn|$validated"
    }

    const val METHOD_CHANNEL_NAME = CHANNEL_NAME
}

class PartyKeepaliveService : Service() {
    companion object {
        const val ACTION_START = "dev.vellum.vellum.action.PARTY_KEEPALIVE_START"
        const val ACTION_STOP = "dev.vellum.vellum.action.PARTY_KEEPALIVE_STOP"
        const val ACTION_LEAVE = "dev.vellum.vellum.action.PARTY_KEEPALIVE_LEAVE"
        const val EXTRA_ROOM_CODE = "room_code"

        private const val CHANNEL_ID = "dev.vellum.vellum.party"
        private const val NOTIFICATION_ID = 2001
        private const val PAUSED_WAKE_LOCK_CAP_MS = 2L * 60L * 60L * 1000L
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private val handler = Handler(Looper.getMainLooper())
    private val wakeLockTimeoutRunnable = Runnable { releaseWakeLock() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopAndRelease()
                return START_NOT_STICKY
            }
            ACTION_LEAVE -> {
                PartyKeepaliveController.notifyLeaveFromNotification()
                PartyKeepaliveController.updateState(
                    context = applicationContext,
                    active = false,
                    roomCode = null,
                    needsFallbackService = false,
                )
                stopAndRelease()
                return START_NOT_STICKY
            }
            else -> {
                val roomCode = intent?.getStringExtra(EXTRA_ROOM_CODE)?.takeIf { it.isNotBlank() }
                val notification = buildNotification(roomCode)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    ServiceCompat.startForeground(
                        this,
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                acquireWakeLockWithCap()
                return START_NOT_STICKY
            }
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        stopAndRelease()
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    private fun stopAndRelease() {
        releaseWakeLock()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun acquireWakeLockWithCap() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "dev.vellum.vellum:PartyKeepaliveWakeLock",
                ).apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(PAUSED_WAKE_LOCK_CAP_MS)
            }
            handler.removeCallbacks(wakeLockTimeoutRunnable)
            handler.postDelayed(wakeLockTimeoutRunnable, PAUSED_WAKE_LOCK_CAP_MS)
        } catch (_: Exception) {}
    }

    private fun releaseWakeLock() {
        handler.removeCallbacks(wakeLockTimeoutRunnable)
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun buildNotification(roomCode: String?): Notification {
        ensureNotificationChannel()
        val openIntent = Intent(this, MainActivity::class.java).apply {
            this.flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(this, 2001, openIntent, piFlags)

        val leaveIntent = Intent(this, PartyKeepaliveService::class.java).apply {
            action = ACTION_LEAVE
        }
        val leavePendingIntent = PendingIntent.getService(this, 2002, leaveIntent, piFlags)

        val title = if (roomCode != null) "Listening Party • $roomCode" else "Listening Party"
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText("Connected in background")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(contentIntent)
            .addAction(0, "Leave", leavePendingIntent)
            .build()
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Listening Party",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Keeps Listening Party sync connected while paused in the background."
            setShowBadge(false)
            setSound(null, null)
        }
        nm.createNotificationChannel(channel)
    }
}
