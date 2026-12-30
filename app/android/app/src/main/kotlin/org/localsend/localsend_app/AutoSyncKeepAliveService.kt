package org.localsend.localsend_app

import android.app.AlarmManager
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
import android.net.NetworkRequest
import android.net.Uri
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Pure native Android ForegroundService (`START_STICKY`, `specialUse`, `stopWithTask=false`)
 * that runs the `:53318` auto photo/video sync server completely independently of the Flutter UI.
 *
 * Key keep-alive properties:
 * - Survives screen lock, switching to games/other apps, and MainActivity destruction.
 * - Acquires WifiLock + MulticastLock + PARTIAL_WAKE_LOCK ONLY while connected to Wi-Fi
 *   (releases immediately on 4G/5G so outside battery drain is zero).
 * - Owns the Clash/VPN bypass `bindProcessToNetwork(wifiNetwork)` callback so LAN traffic
 *   keeps working even when MainActivity is destroyed.
 * - Sends periodic LocalSend v2 UDP multicast announcements while on Wi-Fi so the Windows PC
 *   discovers the phone immediately upon returning to the office, even while locked in a pocket.
 */
class AutoSyncKeepAliveService : Service() {

    companion object {
        private const val TAG = "AutoSyncKeepAlive"
        private const val PREFS_NAME = "ls_native_auto_sync"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_SYNC_PORT = "sync_port"
        private const val KEY_BASE_PORT = "base_port"
        private const val KEY_ALIAS = "alias"
        private const val KEY_PHONE_ID = "phone_id"
        private const val KEY_DEVICE_MODEL = "device_model"
        private const val KEY_TRUSTED_CLIENTS = "trusted_clients_json"
        private const val KEY_MULTICAST_GROUP = "multicast_group"

        private const val CHANNEL_ID = "localsend_auto_sync_keepalive_v1"
        private const val PAIRING_CHANNEL_ID = "localsend_auto_sync_pairing_v1"
        private const val NOTIFICATION_ID = 53318
        private const val PAIRING_NOTIFICATION_ID = 53319

        private const val HEADER_CLIENT_ID = "x-localsend-client-id"
        private const val HEADER_CLIENT_ALIAS = "x-localsend-client-alias"
        private const val HEADER_SYNC_TOKEN = "x-localsend-sync-token"

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        private var activeInstance: AutoSyncKeepAliveService? = null

        @Volatile
        private var pendingClientId: String? = null

        @Volatile
        private var pendingClientAlias: String? = null

        @Volatile
        private var pendingClientToken: String? = null

        @Volatile
        private var pendingClientIp: String? = null

        private val deniedClientIds = ConcurrentHashMap.newKeySet<String>()
        private val totalSyncedCount = AtomicInteger(0)
        private val lastSyncedAtMillis = AtomicLong(0L)
        private val lastClientHeartbeatMillis = AtomicLong(0L)

        private const val PC_HEARTBEAT_TIMEOUT_MS = 35_000L

        @Volatile
        private var lastPeerAlias: String? = null

        @Volatile
        private var lastConnectedPeerAlias: String? = null

        @Volatile
        private var lastFileName: String = ""

        @Volatile
        private var wifiConnected: Boolean = false

        @Volatile
        var currentWifiSsid: String? = null
            private set

        fun cleanSsid(raw: String?): String? {
            if (raw.isNullOrBlank()) return null
            val stripped = raw.trim().removeSurrounding("\"").trim()
            if (stripped.isEmpty() || stripped.equals("<unknown ssid>", ignoreCase = true) || stripped == "0x") {
                return null
            }
            return stripped
        }

        fun isPcCurrentlyConnected(): Boolean {
            val last = lastClientHeartbeatMillis.get()
            return last > 0L && (System.currentTimeMillis() - last) <= PC_HEARTBEAT_TIMEOUT_MS
        }

        fun saveConfig(
            context: Context,
            syncPort: Int,
            basePort: Int,
            alias: String,
            phoneId: String,
            deviceModel: String,
            multicastGroup: String,
            trustedClientsJson: String?,
        ) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val editor = prefs.edit()
                .putBoolean(KEY_ENABLED, true)
                .putInt(KEY_SYNC_PORT, syncPort)
                .putInt(KEY_BASE_PORT, basePort)
                .putString(KEY_ALIAS, alias)
                .putString(KEY_PHONE_ID, phoneId)
                .putString(KEY_DEVICE_MODEL, deviceModel)
                .putString(KEY_MULTICAST_GROUP, multicastGroup)
            if (!trustedClientsJson.isNullOrEmpty()) {
                val existing = parseTrustedClients(prefs.getString(KEY_TRUSTED_CLIENTS, "{}") ?: "{}").toMutableMap()
                val incoming = parseTrustedClients(trustedClientsJson)
                var merged = false
                for ((cid, pair) in incoming) {
                    if (!existing.containsKey(cid)) {
                        existing[cid] = pair
                        merged = true
                    }
                }
                if (merged || prefs.getString(KEY_TRUSTED_CLIENTS, null) == null) {
                    editor.putString(KEY_TRUSTED_CLIENTS, encodeTrustedClients(existing))
                }
            }
            editor.apply()
            activeInstance?.onConfigUpdated()
        }

        fun isEnabled(context: Context): Boolean {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return prefs.getBoolean(KEY_ENABLED, false)
        }

        fun startServiceCompat(context: Context) {
            val appCtx = context.applicationContext
            val intent = Intent(appCtx, AutoSyncKeepAliveService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    appCtx.startForegroundService(intent)
                } else {
                    appCtx.startService(intent)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to start AutoSyncKeepAliveService: ${e.message}")
            }
            MediaChangeWakeJobService.schedule(appCtx)
        }

        /**
         * Called by OS wakeups ([MediaChangeWakeJobService] and [KeepAliveAlarmReceiver])
         * to keep the `:53318` server socket healthy, announce on Wi-Fi, and re-arm the
         * next Wi-Fi heartbeat.
         */
        fun wakeAndAnnounce(context: Context) {
            val appCtx = context.applicationContext
            val inst = activeInstance
            if (inst == null || !isRunning) {
                startServiceCompat(appCtx)
                return
            }
            inst.onOsWakePulse()
        }

        fun approvePendingClient(context: Context): Boolean {
            val cid = pendingClientId ?: return false
            val alias = pendingClientAlias ?: "Windows PC"
            val token = pendingClientToken ?: return false

            deniedClientIds.remove(cid)
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val map = parseTrustedClients(prefs.getString(KEY_TRUSTED_CLIENTS, "{}") ?: "{}").toMutableMap()
            map[cid] = Pair(alias, token)
            prefs.edit().putString(KEY_TRUSTED_CLIENTS, encodeTrustedClients(map)).apply()

            clearPendingPairing(context)
            activeInstance?.refreshNotification()
            return true
        }

        fun rejectPendingClient(context: Context) {
            val cid = pendingClientId
            if (cid != null) {
                deniedClientIds.add(cid)
            }
            clearPendingPairing(context)
        }

        private fun clearPendingPairing(context: Context) {
            pendingClientId = null
            pendingClientAlias = null
            pendingClientToken = null
            pendingClientIp = null
            try {
                val nm = context.applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.cancel(PAIRING_NOTIFICATION_ID)
            } catch (_: Exception) {
            }
        }

        fun getStatusSnapshot(context: Context): Map<String, Any?> {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val trusted = parseTrustedClients(prefs.getString(KEY_TRUSTED_CLIENTS, "{}") ?: "{}")
            val pendingMap: Map<String, Any?>? = if (pendingClientId != null && pendingClientToken != null) {
                mapOf(
                    "clientId" to pendingClientId,
                    "alias" to (pendingClientAlias ?: "Windows PC"),
                    "token" to pendingClientToken,
                    "remoteIp" to (pendingClientIp ?: ""),
                )
            } else {
                null
            }
            val trustedPeerFallback = trusted.values.firstOrNull()?.first
            val pcConnected = isPcCurrentlyConnected()
            return mapOf(
                "running" to isRunning,
                "wifiConnected" to wifiConnected,
                "wifiSsid" to currentWifiSsid,
                "pcConnected" to pcConnected,
                "connectedPeerAlias" to (if (pcConnected) (lastConnectedPeerAlias ?: lastPeerAlias ?: trustedPeerFallback) else null),
                "hasPhotoPermission" to DcimMediaHelper.hasPhotoPermission(context),
                "trustedClientCount" to trusted.size,
                "totalSyncedCount" to totalSyncedCount.get(),
                "lastPeerAlias" to (lastPeerAlias ?: trustedPeerFallback),
                "lastSyncedAtMillis" to lastSyncedAtMillis.get(),
                "lastFileName" to lastFileName,
                "pendingPairing" to pendingMap,
            )
        }

        private fun parseTrustedClients(raw: String): Map<String, Pair<String, String>> {
            val result = mutableMapOf<String, Pair<String, String>>()
            try {
                val obj = JSONObject(raw)
                val keys = obj.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val entry = obj.optJSONObject(key) ?: continue
                    val alias = entry.optString("alias", "PC")
                    val token = entry.optString("token", "")
                    if (token.isNotEmpty()) {
                        result[key] = Pair(alias, token)
                    }
                }
            } catch (_: Exception) {
            }
            return result
        }

        private fun encodeTrustedClients(map: Map<String, Pair<String, String>>): String {
            val root = JSONObject()
            for ((clientId, pair) in map) {
                val entry = JSONObject()
                entry.put("alias", pair.first)
                entry.put("token", pair.second)
                root.put(clientId, entry)
            }
            return root.toString()
        }
    }

    private val runningFlag = AtomicBoolean(false)
    private val workerPool = Executors.newCachedThreadPool()
    private val scheduler: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor()
    private var serverSocket: ServerSocket? = null
    private var currentBoundPort: Int = -1
    private var acceptThread: Thread? = null

    private var lanNetworkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile
    private var wifiNetwork: Network? = null
    @Volatile
    private var ethernetNetwork: Network? = null

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var announceFuture: ScheduledFuture<*>? = null

    private val mediaIndex = ConcurrentHashMap<String, DcimMediaItem>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        ensureNotificationChannels()
        startForegroundWithNotification()
        isRunning = true
        runningFlag.set(true)
        registerLanNetworkMonitor()
        startOrRestartHttpServer()
        MediaChangeWakeJobService.schedule(applicationContext)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForegroundWithNotification()
        if (!runningFlag.get()) {
            runningFlag.set(true)
        }
        startOrRestartHttpServer()
        triggerAnnounceBurst()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        // Re-schedule service start if user swipes the app from recents while keep-alive is enabled.
        if (isEnabled(this)) {
            try {
                val restartIntent = Intent(applicationContext, AutoSyncKeepAliveService::class.java)
                val pi = PendingIntent.getService(
                    applicationContext,
                    1001,
                    restartIntent,
                    PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE,
                )
                val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                am?.set(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + 1500L, pi)
            } catch (_: Exception) {
            }
        }
    }

    override fun onDestroy() {
        isRunning = false
        runningFlag.set(false)
        if (activeInstance === this) {
            activeInstance = null
        }
        stopAnnounceHeartbeat()
        KeepAliveAlarmReceiver.cancel(applicationContext)
        releaseWifiLocks()
        unregisterLanNetworkMonitor()
        closeServerSocket()
        workerPool.shutdownNow()
        scheduler.shutdownNow()
        super.onDestroy()
    }

    private fun onConfigUpdated() {
        startOrRestartHttpServer()
        refreshNotification()
        triggerAnnounceBurst()
    }

    // -------------------------------------------------------------------------
    // Notification
    // -------------------------------------------------------------------------

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val mainChannel = NotificationChannel(
            CHANNEL_ID,
            "自动照片与视频同步保活",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "保持局域网照片与视频自动同步服务在锁屏与后台持续运行"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        nm.createNotificationChannel(mainChannel)

        val pairingChannel = NotificationChannel(
            PAIRING_CHANNEL_ID,
            "新电脑配对请求",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "有新电脑请求配对自动同步时提示"
        }
        nm.createNotificationChannel(pairingChannel)
    }

    private fun buildForegroundNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val count = totalSyncedCount.get()
        val peer = lastConnectedPeerAlias ?: lastPeerAlias
        val pcOnline = isPcCurrentlyConnected()
        val contentText = when {
            !wifiConnected -> "Waiting for Wi-Fi (low-power standby)"
            pcOnline && !peer.isNullOrEmpty() && count > 0 -> "Connected to $peer · Synced $count items"
            pcOnline && !peer.isNullOrEmpty() -> "Connected to $peer · Auto-sync active"
            count > 0 && !peer.isNullOrEmpty() -> "Wi-Fi online · Synced $count items to $peer"
            else -> "Wi-Fi online · Waiting for PC to connect"
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setContentTitle("LanDrop · Auto-Sync Active")
            .setContentText(contentText)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentIntent(pi)
            .setOngoing(true)
            .setOnlyAlertOnce(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }

        return builder.build()
    }

    private fun startForegroundWithNotification() {
        val notification = buildForegroundNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "startForeground failed: ${e.message}")
        }
    }

    fun refreshNotification() {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            nm.notify(NOTIFICATION_ID, buildForegroundNotification())
        } catch (_: Exception) {
        }
    }

    private fun showPairingNotification(pcAlias: String) {
        try {
            val launchIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pi = PendingIntent.getActivity(
                this,
                1,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, PAIRING_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val notif = builder
                .setContentTitle("Allow \"$pcAlias\" to auto-sync photos?")
                .setContentText("Tap to open LanDrop and choose \"Always Allow\" once for automatic sync")
                .setSmallIcon(R.mipmap.ic_launcher_monochrome)
                .setContentIntent(pi)
                .setAutoCancel(true)
                .build()
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.notify(PAIRING_NOTIFICATION_ID, notif)
        } catch (_: Exception) {
        }
    }

    // -------------------------------------------------------------------------
    // Smart Wi-Fi-Aware Locks, Clash-Bypass Binding & UDP Multicast Heartbeat
    // -------------------------------------------------------------------------

    private fun registerLanNetworkMonitor() {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()

        val callback = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            object : ConnectivityManager.NetworkCallback(FLAG_INCLUDE_LOCATION_INFO) {
                override fun onAvailable(network: Network) {
                    handleNetworkCaps(cm, network, cm.getNetworkCapabilities(network))
                }

                override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                    handleNetworkCaps(cm, network, networkCapabilities)
                }

                override fun onLost(network: Network) {
                    handleNetworkLost(network)
                }
            }
        } else {
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    handleNetworkCaps(cm, network, cm.getNetworkCapabilities(network))
                }

                override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                    handleNetworkCaps(cm, network, networkCapabilities)
                }

                override fun onLost(network: Network) {
                    handleNetworkLost(network)
                }
            }
        }

        try {
            cm.registerNetworkCallback(request, callback)
            lanNetworkCallback = callback
        } catch (e: Exception) {
            Log.w(TAG, "registerNetworkCallback failed: ${e.message}")
        }
    }

    private fun handleNetworkCaps(cm: ConnectivityManager, network: Network, caps: NetworkCapabilities?) {
        if (caps == null) return
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
            val prev = wifiNetwork
            wifiNetwork = network
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val info = caps.transportInfo as? WifiInfo
                val ssid = cleanSsid(info?.ssid)
                if (ssid != null) {
                    currentWifiSsid = ssid
                }
            }
            if (currentWifiSsid == null) {
                refreshWifiSsidLegacy()
            }
            if (prev != network) {
                onLanStateChanged()
            }
        } else if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) {
            val prev = ethernetNetwork
            ethernetNetwork = network
            if (prev != network) {
                onLanStateChanged()
            }
        }
    }

    private fun handleNetworkLost(network: Network) {
        var changed = false
        if (wifiNetwork == network) {
            wifiNetwork = null
            currentWifiSsid = null
            changed = true
        }
        if (ethernetNetwork == network) {
            ethernetNetwork = null
            changed = true
        }
        if (changed) {
            onLanStateChanged()
        }
    }

    @Suppress("DEPRECATION")
    private fun refreshWifiSsidLegacy() {
        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
            val ssid = cleanSsid(wm.connectionInfo?.ssid)
            if (ssid != null) {
                currentWifiSsid = ssid
            }
        } catch (_: Exception) {
        }
    }

    private fun unregisterLanNetworkMonitor() {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        lanNetworkCallback?.let { cb ->
            try {
                cm.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
        lanNetworkCallback = null
        wifiNetwork = null
        ethernetNetwork = null
        wifiConnected = false
        try {
            cm.bindProcessToNetwork(null)
        } catch (_: Exception) {
        }
    }

    private fun onOsWakePulse() {
        startOrRestartHttpServer()
        if (wifiConnected) {
            acquireWifiLocks()
            val lan = wifiNetwork ?: ethernetNetwork
            if (lan != null) {
                bindProcessToLan(lan)
            }
            triggerAnnounceBurst()
            KeepAliveAlarmReceiver.scheduleNext(applicationContext)
        } else {
            KeepAliveAlarmReceiver.cancel(applicationContext)
        }
        refreshNotification()
    }

    private fun onLanStateChanged() {
        val candidate = wifiNetwork ?: ethernetNetwork
        wifiConnected = candidate != null

        if (candidate != null) {
            startOrRestartHttpServer()
            acquireWifiLocks()
            bindProcessToLan(candidate)
            startAnnounceHeartbeat()
            triggerAnnounceBurst()
            KeepAliveAlarmReceiver.scheduleNext(applicationContext)
        } else {
            stopAnnounceHeartbeat()
            KeepAliveAlarmReceiver.cancel(applicationContext)
            releaseWifiLocks()
            bindProcessToLan(null)
        }
        refreshNotification()
    }

    private fun bindProcessToLan(network: Network?) {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        scheduler.execute {
            try {
                if (network != null && canBindToNetwork(network)) {
                    cm.bindProcessToNetwork(network)
                } else {
                    cm.bindProcessToNetwork(null)
                }
            } catch (_: Exception) {
                try {
                    cm.bindProcessToNetwork(null)
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun canBindToNetwork(network: Network): Boolean {
        return try {
            DatagramSocket().use { socket ->
                network.bindSocket(socket)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun acquireWifiLocks() {
        try {
            val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
            if (pm != null && wakeLock == null) {
                val wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "LocalSend:AutoSyncWifiWake")
                wl.setReferenceCounted(false)
                wl.acquire()
                wakeLock = wl
            }
        } catch (_: Exception) {
        }

        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            if (wm != null) {
                if (wifiLock == null) {
                    val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                    } else {
                        WifiManager.WIFI_MODE_FULL_HIGH_PERF
                    }
                    val lock = wm.createWifiLock(mode, "LocalSend:AutoSyncWifiLock")
                    lock.setReferenceCounted(false)
                    lock.acquire()
                    wifiLock = lock
                }
                if (multicastLock == null) {
                    val mLock = wm.createMulticastLock("LocalSend:AutoSyncMulticast")
                    mLock.setReferenceCounted(false)
                    mLock.acquire()
                    multicastLock = mLock
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseWifiLocks() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        } finally {
            wakeLock = null
        }
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        } finally {
            wifiLock = null
        }
        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        } finally {
            multicastLock = null
        }
    }

    private fun startAnnounceHeartbeat() {
        if (announceFuture != null && !announceFuture!!.isCancelled) return
        announceFuture = scheduler.scheduleWithFixedDelay(
            { sendLocalSendMulticastAnnounce() },
            5L,
            25L,
            TimeUnit.SECONDS,
        )
    }

    private fun stopAnnounceHeartbeat() {
        announceFuture?.cancel(false)
        announceFuture = null
    }

    private fun triggerAnnounceBurst() {
        if (!wifiConnected) return
        for (delaySec in longArrayOf(0L, 2L, 5L)) {
            try {
                scheduler.schedule({ sendLocalSendMulticastAnnounce() }, delaySec, TimeUnit.SECONDS)
            } catch (_: Exception) {
            }
        }
    }

    private fun sendLocalSendMulticastAnnounce() {
        if (!wifiConnected) return
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val phoneId = prefs.getString(KEY_PHONE_ID, "") ?: ""
        if (phoneId.isEmpty()) return

        val alias = prefs.getString(KEY_ALIAS, Build.MODEL ?: "Android") ?: "Android"
        val rawBasePort = prefs.getInt(KEY_BASE_PORT, 47831)
        val basePort = if (rawBasePort == 53317) 47831 else rawBasePort
        val deviceModel = prefs.getString(KEY_DEVICE_MODEL, Build.BRAND ?: "Android") ?: "Android"
        val group = prefs.getString(KEY_MULTICAST_GROUP, "224.0.0.167") ?: "224.0.0.167"

        val payload = JSONObject().apply {
            put("alias", alias)
            put("version", "2.1")
            put("deviceModel", deviceModel)
            put("deviceType", "mobile")
            put("fingerprint", phoneId)
            put("port", basePort)
            put("protocol", "https")
            put("download", false)
            put("announce", false)
        }.toString().toByteArray(Charsets.UTF_8)

        val lanNetwork = wifiNetwork ?: ethernetNetwork
        try {
            DatagramSocket().use { socket ->
                if (lanNetwork != null) {
                    try {
                        lanNetwork.bindSocket(socket)
                    } catch (_: Exception) {
                    }
                }
                val addr = InetAddress.getByName(group)
                val packet = DatagramPacket(payload, payload.size, addr, basePort)
                socket.send(packet)
            }
        } catch (_: Exception) {
        }
    }

    // -------------------------------------------------------------------------
    // Native HTTP/1.1 Auto-Sync Server on :53318
    // -------------------------------------------------------------------------

    @Synchronized
    private fun startOrRestartHttpServer() {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val rawDesiredPort = prefs.getInt(KEY_SYNC_PORT, 47832)
        val desiredPort = if (rawDesiredPort == 53318) 47832 else rawDesiredPort
        if (serverSocket != null && !serverSocket!!.isClosed && currentBoundPort == desiredPort) {
            return
        }
        closeServerSocket()

        try {
            val ss = ServerSocket().apply {
                reuseAddress = true
                bind(InetSocketAddress("0.0.0.0", desiredPort))
            }
            serverSocket = ss
            currentBoundPort = desiredPort
            Log.i(TAG, "Native AutoSyncKeepAlive HTTP server listening on :$desiredPort")

            val thread = Thread({
                while (runningFlag.get() && !ss.isClosed) {
                    try {
                        val client = ss.accept()
                        workerPool.execute { handleClientSocket(client) }
                    } catch (_: Exception) {
                        if (!runningFlag.get() || ss.isClosed) break
                    }
                }
            }, "AutoSyncAccept-$desiredPort")
            thread.isDaemon = true
            thread.start()
            acceptThread = thread
        } catch (e: Exception) {
            Log.e(TAG, "Failed to bind native AutoSync server on :$desiredPort: ${e.message}")
        }
    }

    @Synchronized
    private fun closeServerSocket() {
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        }
        serverSocket = null
        currentBoundPort = -1
    }

    private fun handleClientSocket(socket: Socket) {
        try {
            socket.soTimeout = 15000
            val input = BufferedInputStream(socket.getInputStream(), 8192)
            val output = BufferedOutputStream(socket.getOutputStream(), 65536)

            // Peek first byte: if a legacy client attempts TLS (ClientHello 0x16),
            // close immediately so the client cleanly falls back to plain HTTP.
            input.mark(1)
            val firstByte = input.read()
            if (firstByte == -1 || firstByte == 0x16) {
                return
            }
            input.reset()

            val requestLine = readHttpLine(input) ?: return
            val parts = requestLine.split(' ')
            if (parts.size < 2) return
            val rawTarget = parts[1]

            val headers = mutableMapOf<String, String>()
            while (true) {
                val line = readHttpLine(input) ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    val name = line.substring(0, colon).trim().lowercase(Locale.ROOT)
                    val value = line.substring(colon + 1).trim()
                    headers[name] = value
                }
            }

            val qIdx = rawTarget.indexOf('?')
            val path = if (qIdx >= 0) rawTarget.substring(0, qIdx) else rawTarget
            val queryString = if (qIdx >= 0) rawTarget.substring(qIdx + 1) else ""
            val queryParams = parseQuery(queryString)

            val clientId = headers[HEADER_CLIENT_ID] ?: ""
            val rawAlias = headers[HEADER_CLIENT_ALIAS]
            val clientAlias = if (!rawAlias.isNullOrEmpty()) {
                try {
                    URLDecoder.decode(rawAlias, "UTF-8")
                } catch (_: Exception) {
                    rawAlias
                }
            } else {
                "Windows PC"
            }
            val token = headers[HEADER_SYNC_TOKEN] ?: ""

            val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val phoneAlias = prefs.getString(KEY_ALIAS, Build.MODEL ?: "Android") ?: "Android"
            val phoneId = prefs.getString(KEY_PHONE_ID, "") ?: ""
            val trustedClients = parseTrustedClients(prefs.getString(KEY_TRUSTED_CLIENTS, "{}") ?: "{}")
            val isAuthorized = clientId.isNotEmpty() && token.isNotEmpty() && trustedClients[clientId]?.second == token

            when (path) {
                "/api/auto-sync/status" -> {
                    if (clientId.isEmpty() || token.isEmpty()) {
                        writeTextResponse(output, 400, "Bad Request", "Missing sync headers")
                        return
                    }
                    if (isAuthorized) {
                        val wasConnected = isPcCurrentlyConnected()
                        lastClientHeartbeatMillis.set(System.currentTimeMillis())
                        lastConnectedPeerAlias = clientAlias
                        if (!wasConnected) {
                            refreshNotification()
                        }
                        val hasPerm = DcimMediaHelper.hasPhotoPermission(this)
                        val body = JSONObject().apply {
                            put("status", "authorized")
                            put("phoneId", phoneId)
                            put("alias", phoneAlias)
                            put("hasPermission", hasPerm)
                        }.toString()
                        writeJsonResponse(output, 200, "OK", body)
                        return
                    }
                    if (deniedClientIds.contains(clientId)) {
                        writeJsonResponse(output, 403, "Forbidden", """{"status":"denied"}""")
                        return
                    }
                    val remoteIp = socket.inetAddress?.hostAddress ?: ""
                    if (pendingClientId != clientId) {
                        pendingClientId = clientId
                        pendingClientAlias = clientAlias
                        pendingClientToken = token
                        pendingClientIp = remoteIp
                        showPairingNotification(clientAlias)
                    }
                    val body = JSONObject().apply {
                        put("status", "pending_approval")
                        put("phoneId", phoneId)
                        put("alias", phoneAlias)
                    }.toString()
                    writeJsonResponse(output, 202, "Accepted", body)
                }

                "/api/auto-sync/photos" -> {
                    if (!isAuthorized) {
                        writeTextResponse(output, 403, "Forbidden", "Unauthorized")
                        return
                    }
                    lastClientHeartbeatMillis.set(System.currentTimeMillis())
                    lastConnectedPeerAlias = clientAlias
                    val sinceMillis = queryParams["since"]?.toLongOrNull() ?: 0L
                    val includeVideos = queryParams["videos"] != "0"
                    val items = DcimMediaHelper.listCameraMedia(this, sinceMillis, includeVideos)
                    for (item in items) {
                        mediaIndex[item.id] = item
                    }
                    if (mediaIndex.size > 2000) {
                        val toDrop = mediaIndex.keys.take(mediaIndex.size - 1500)
                        for (k in toDrop) {
                            mediaIndex.remove(k)
                        }
                    }

                    val arr = JSONArray()
                    for (item in items) {
                        arr.put(
                            JSONObject().apply {
                                put("id", item.id)
                                put("fileName", item.fileName)
                                put("size", item.size)
                                put("modifiedMillis", item.modifiedMillis)
                                put("isVideo", item.isVideo)
                            }
                        )
                    }
                    val root = JSONObject().apply { put("photos", arr) }.toString()
                    writeJsonResponse(output, 200, "OK", root)
                }

                "/api/auto-sync/file" -> {
                    if (!isAuthorized) {
                        writeTextResponse(output, 403, "Forbidden", "Unauthorized")
                        return
                    }
                    val id = queryParams["id"] ?: ""
                    val cached = mediaIndex[id]
                    var streamed = false

                    val filePath = cached?.path
                    if (!filePath.isNullOrEmpty()) {
                        val file = File(filePath)
                        if (file.exists() && file.canRead()) {
                            try {
                                val length = file.length()
                                FileInputStream(file).use { fis ->
                                    writeStreamResponse(output, fis, length)
                                }
                                streamed = true
                            } catch (_: Exception) {
                            }
                        }
                    }

                    if (!streamed) {
                        val targetUri: Uri? = if (cached != null) Uri.parse(cached.uri) else DcimMediaHelper.resolveUriById(id)
                        if (targetUri == null) {
                            writeTextResponse(output, 404, "Not Found", "Media not found")
                            return
                        }
                        try {
                            val afd = contentResolver.openAssetFileDescriptor(targetUri, "r")
                            if (afd != null) {
                                afd.use { descriptor ->
                                    val length = descriptor.length
                                    descriptor.createInputStream().use { cis ->
                                        writeStreamResponse(output, cis, if (length >= 0) length else null)
                                    }
                                }
                                streamed = true
                            } else {
                                contentResolver.openInputStream(targetUri)?.use { cis ->
                                    writeStreamResponse(output, cis, null)
                                    streamed = true
                                }
                            }
                        } catch (_: Exception) {
                        }
                    }

                    if (!streamed) {
                        writeTextResponse(output, 404, "Not Found", "Unable to open media stream")
                        return
                    }

                    totalSyncedCount.incrementAndGet()
                    lastPeerAlias = clientAlias
                    lastConnectedPeerAlias = clientAlias
                    lastClientHeartbeatMillis.set(System.currentTimeMillis())
                    lastSyncedAtMillis.set(System.currentTimeMillis())
                    lastFileName = cached?.fileName ?: id
                    refreshNotification()
                }

                else -> {
                    writeTextResponse(output, 404, "Not Found", "Not Found")
                }
            }
        } catch (_: Exception) {
        } finally {
            try {
                socket.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun readHttpLine(input: InputStream): String? {
        val baos = ByteArrayOutputStream(128)
        var prev = -1
        while (true) {
            val b = input.read()
            if (b == -1) {
                return if (baos.size() == 0) null else baos.toString("UTF-8")
            }
            if (b == '\n'.code) {
                val bytes = baos.toByteArray()
                val len = if (prev == '\r'.code && bytes.isNotEmpty()) bytes.size - 1 else bytes.size
                return String(bytes, 0, len, Charsets.UTF_8)
            }
            baos.write(b)
            prev = b
            if (baos.size() > 8192) return null
        }
    }

    private fun parseQuery(query: String): Map<String, String> {
        if (query.isEmpty()) return emptyMap()
        val map = mutableMapOf<String, String>()
        for (pair in query.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            val k = if (eq >= 0) pair.substring(0, eq) else pair
            val v = if (eq >= 0) pair.substring(eq + 1) else ""
            try {
                map[URLDecoder.decode(k, "UTF-8")] = URLDecoder.decode(v, "UTF-8")
            } catch (_: Exception) {
                map[k] = v
            }
        }
        return map
    }

    private fun writeJsonResponse(output: OutputStream, status: Int, reason: String, json: String) {
        val bytes = json.toByteArray(Charsets.UTF_8)
        val header = "HTTP/1.1 $status $reason\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: ${bytes.size}\r\n" +
            "Connection: close\r\n\r\n"
        output.write(header.toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
    }

    private fun writeTextResponse(output: OutputStream, status: Int, reason: String, text: String) {
        val bytes = text.toByteArray(Charsets.UTF_8)
        val header = "HTTP/1.1 $status $reason\r\n" +
            "Content-Type: text/plain; charset=utf-8\r\n" +
            "Content-Length: ${bytes.size}\r\n" +
            "Connection: close\r\n\r\n"
        output.write(header.toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
    }

    private fun writeStreamResponse(output: OutputStream, stream: InputStream, contentLength: Long?) {
        val sb = StringBuilder()
        sb.append("HTTP/1.1 200 OK\r\n")
        sb.append("Content-Type: application/octet-stream\r\n")
        if (contentLength != null && contentLength >= 0) {
            sb.append("Content-Length: ").append(contentLength).append("\r\n")
        }
        sb.append("Connection: close\r\n\r\n")
        output.write(sb.toString().toByteArray(Charsets.US_ASCII))

        val buf = ByteArray(65536)
        while (true) {
            val read = stream.read(buf)
            if (read <= 0) break
            output.write(buf, 0, read)
        }
        output.flush()
    }
}
