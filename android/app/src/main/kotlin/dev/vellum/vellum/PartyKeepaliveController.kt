package dev.vellum.vellum

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps an active Listening Party connected while Vellum is in the background.
 *
 * During a party the media notification stays in the foreground across pauses
 * (`androidStopForegroundOnPause: false`), which keeps the process alive. This
 * controller adds what that doesn't cover:
 *  - a partial [PowerManager.WakeLock] so the Dart heartbeat keeps running
 *    while paused with the screen off (the relay drops silent members),
 *  - a [WifiManager.WifiLock] so Wi-Fi isn't powered down mid-party,
 *  - a debounced default-network callback so Dart can verify the socket after
 *    a Wi-Fi <-> cellular handoff.
 *
 * Everything is released when Dart reports the party inactive: on leave, and
 * by the Dart-side 2-hour paused idle sleep.
 */
object PartyKeepaliveController {
    const val METHOD_CHANNEL_NAME = "dev.vellum.vellum/party_keepalive"
    private const val TAG = "VellumParty"
    private const val NETWORK_DEBOUNCE_MS = 750L

    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var isActive = false
    private var lastTransportSignature: String? = null

    private val networkChangedRunnable = Runnable {
        if (isActive) {
            channel?.invokeMethod("onNetworkChanged", null)
        }
    }

    fun attachChannel(context: Context, methodChannel: MethodChannel) {
        appContext = context.applicationContext
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepaliveState" -> {
                    updateState(
                        context = appContext ?: context.applicationContext,
                        active = call.argument<Boolean>("active") == true,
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

    private fun updateState(context: Context, active: Boolean) {
        isActive = active
        if (active) {
            acquireWifiLock(context)
            acquireWakeLock(context)
            registerNetworkCallback(context)
        } else {
            mainHandler.removeCallbacks(networkChangedRunnable)
            unregisterNetworkCallback(context)
            releaseWakeLock()
            releaseWifiLock()
        }
    }

    /**
     * Debounced (trailing): a burst of callbacks during a handoff (onAvailable,
     * then capabilities/validation changes) yields one notification after the
     * network settles, instead of dropping the later, more useful events.
     */
    private fun notifyNetworkChanged() {
        mainHandler.removeCallbacks(networkChangedRunnable)
        mainHandler.postDelayed(networkChangedRunnable, NETWORK_DEBOUNCE_MS)
    }

    private fun acquireWakeLock(context: Context) {
        try {
            if (wakeLock == null) {
                val pm = context.applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                    ?: return
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "dev.vellum.vellum:PartyWakeLock",
                ).apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                // Released explicitly on leave / paused idle sleep, and by the
                // OS if the process dies.
                @Suppress("WakelockTimeout")
                wakeLock?.acquire()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not acquire party wake lock", e)
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not release party wake lock", e)
        }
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
        } catch (e: Exception) {
            Log.w(TAG, "Could not acquire party Wi-Fi lock", e)
        }
    }

    private fun releaseWifiLock() {
        try {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not release party Wi-Fi lock", e)
        }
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
        } catch (e: Exception) {
            Log.w(TAG, "Could not register network callback", e)
        }
    }

    private fun unregisterNetworkCallback(context: Context) {
        val callback = networkCallback ?: return
        networkCallback = null
        lastTransportSignature = null
        try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            Log.w(TAG, "Could not unregister network callback", e)
        }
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
}
