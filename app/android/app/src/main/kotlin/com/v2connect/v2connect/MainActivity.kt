package com.v2connect.v2connect

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "v2connect/android"
        private const val REQ_VPN_CONSENT = 9001
        private const val REQ_PICK_VC = 9002
        private const val REQ_NOTIF_PERM = 9003
    }

    private var methodChannel: MethodChannel? = null
    private var pendingVpnResult: MethodChannel.Result? = null
    private var pendingVpnProfile: String = "Tunnel"
    private var pendingVpnHttpPort: Int = 10809
    private var pendingPickResult: MethodChannel.Result? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIF_PERM)
            }
        }
        V2ConnectVpnService.ensureChannels(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        V2ConnectVpnService.onDisconnectRequested = {
            runOnUiThread {
                methodChannel?.invokeMethod("vpnDisconnectFromNotification", null)
            }
        }

        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startVpnService" -> {
                    val profile = call.argument<String>("profileName") ?: "Tunnel"
                    val httpPort = call.argument<Int>("httpPort") ?: 10809
                    val consent = VpnService.prepare(this)
                    if (consent != null) {
                        pendingVpnResult = result
                        pendingVpnProfile = profile
                        pendingVpnHttpPort = httpPort
                        startActivityForResult(consent, REQ_VPN_CONSENT)
                    } else {
                        launchVpnService(profile, httpPort)
                        result.success(true)
                    }
                }
                "stopVpnService" -> {
                    val stop = Intent(this, V2ConnectVpnService::class.java).apply {
                        action = V2ConnectVpnService.ACTION_STOP
                    }
                    startService(stop)
                    result.success(null)
                }
                "showNotification" -> {
                    val title = call.argument<String>("title") ?: "V2connect"
                    val body = call.argument<String>("body") ?: ""
                    V2ConnectVpnService.postEventNotification(this, title, body)
                    result.success(null)
                }
                "updateLiveNotification" -> {
                    val title = call.argument<String>("title") ?: "V2connect"
                    val stats = call.argument<String>("stats") ?: ""
                    val upd = Intent(this, V2ConnectVpnService::class.java).apply {
                        action = V2ConnectVpnService.ACTION_UPDATE_LIVE
                        putExtra(V2ConnectVpnService.EXTRA_PROFILE_NAME, title)
                        putExtra(V2ConnectVpnService.EXTRA_STATS, stats)
                    }
                    startService(upd)
                    result.success(null)
                }
                "pickOpenVCFile" -> {
                    pendingPickResult = result
                    val pick = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                    }
                    startActivityForResult(pick, REQ_PICK_VC)
                }
                "getDeviceIPv4" -> {
                    result.success(detectAccessPointIPv4())
                }
                "getActiveNetworkInfo" -> {
                    result.success(queryActiveNetworkInfo())
                }
                else -> result.notImplemented()
            }
        }

        registerNetworkMonitor()
        handleIncomingIntent(intent)
    }

    override fun onDestroy() {
        unregisterNetworkMonitor()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun registerNetworkMonitor() {
        unregisterNetworkMonitor()
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val req = NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build()
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    notifyNetworkState()
                }
                override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                    notifyNetworkState()
                }
                override fun onLost(network: Network) {
                    notifyNetworkState()
                }
            }
            cm.registerNetworkCallback(req, cb)
            networkCallback = cb
        } catch (_: Exception) {
        }
    }

    private fun unregisterNetworkMonitor() {
        try {
            val cb = networkCallback ?: return
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            cm.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        } finally {
            networkCallback = null
        }
    }

    private fun notifyNetworkState() {
        val info = queryActiveNetworkInfo()
        runOnUiThread {
            methodChannel?.invokeMethod("networkChanged", info)
        }
    }

    private fun queryActiveNetworkInfo(): Map<String, Any> {
        var connected = false
        var typeName = "None"
        var ipAddr = ""

        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            // Pick the active non-VPN Wi-Fi / Mobile Data / Ethernet network
            val candidates = mutableListOf<Network>()
            cm.activeNetwork?.let { candidates.add(it) }
            for (n in cm.allNetworks) {
                if (!candidates.contains(n)) candidates.add(n)
            }

            for (net in candidates) {
                val caps = cm.getNetworkCapabilities(net) ?: continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
                val t = when {
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "Mobile Data"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "Ethernet"
                    else -> continue
                }
                val lp = cm.getLinkProperties(net)
                var ipv4 = ""
                if (lp != null) {
                    for (la in lp.linkAddresses) {
                        val a = la.address
                        if (a is Inet4Address && !a.isLoopbackAddress) {
                            val s = a.hostAddress ?: continue
                            if (!s.startsWith("10.200.200.") && !s.startsWith("169.254.") && s != "0.0.0.0") {
                                ipv4 = s
                                break
                            }
                        }
                    }
                }
                connected = true
                typeName = t
                ipAddr = ipv4
                break
            }
        } catch (_: Exception) {
        }

        return mapOf(
            "connected" to connected,
            "type" to typeName,
            "ip" to ipAddr,
            "apIp" to detectAccessPointIPv4()
        )
    }

    /**
     * Detects the real Access Point / Hotspot / Tethering IPv4 address (just like HTTP Custom),
     * never returning 0.0.0.0 or the cellular carrier IP.
     */
    private fun detectAccessPointIPv4(): String {
        var apIp: String? = null
        var wifiLanIp: String? = null

        // 1. Check real Hotspot / Access Point / USB-tethering interfaces first
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces()
            while (ifaces != null && ifaces.hasMoreElements()) {
                val nif = ifaces.nextElement()
                if (!nif.isUp || nif.isLoopback) continue
                val name = nif.name.lowercase()
                if (name.startsWith("tun") || name.startsWith("dummy") ||
                    name.startsWith("rmnet") || name.startsWith("ccmni") || name.startsWith("v4-rmnet")
                ) {
                    continue
                }
                val addrs = nif.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (ip == "0.0.0.0" || ip.startsWith("10.200.200.") || ip.startsWith("169.254.")) {
                            continue
                        }
                        val isHotspotIface = name.startsWith("ap") ||
                            name.startsWith("swlan") ||
                            name.startsWith("softap") ||
                            name.startsWith("p2p") ||
                            name.startsWith("rndis") ||
                            name.startsWith("usb") ||
                            name.startsWith("bt-pan") ||
                            name == "wlan1" || name == "wlan2"
                        val isHotspotSubnet = ip.startsWith("192.168.43.") ||
                            ip.startsWith("192.168.49.") ||
                            ip.startsWith("192.168.137.") ||
                            ip.startsWith("192.168.225.") ||
                            ip.startsWith("192.168.179.") ||
                            ip.startsWith("172.20.10.")

                        if (isHotspotIface || isHotspotSubnet) {
                            apIp = ip
                        } else if (name.startsWith("wlan") && wifiLanIp == null) {
                            wifiLanIp = ip
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }

        if (!apIp.isNullOrEmpty()) return apIp

        // 2. If connected to a Wi-Fi router (sharing over Wi-Fi), use Wi-Fi LAN IP (never cellular!)
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            for (net in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(net) ?: continue
                if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) continue
                val lp = cm.getLinkProperties(net) ?: continue
                for (la in lp.linkAddresses) {
                    val addr = la.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (ip != "0.0.0.0" && !ip.startsWith("10.200.200.") && !ip.startsWith("169.254.")) {
                            wifiLanIp = ip
                            break
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }

        if (!wifiLanIp.isNullOrEmpty()) return wifiLanIp

        // 3. Default Android Mobile Hotspot Access Point gateway IP
        return "192.168.43.1"
    }

    private fun handleIncomingIntent(intent: Intent?) {
        val uri = intent?.data ?: return
        val cached = copyUriToCache(uri) ?: return
        methodChannel?.invokeMethod("openVCFile", cached)
    }

    private fun launchVpnService(profile: String, httpPort: Int) {
        val svc = Intent(this, V2ConnectVpnService::class.java).apply {
            action = V2ConnectVpnService.ACTION_START
            putExtra(V2ConnectVpnService.EXTRA_PROFILE_NAME, profile)
            putExtra(V2ConnectVpnService.EXTRA_HTTP_PORT, httpPort)
        }
        startForegroundService(svc)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VPN_CONSENT) {
            if (resultCode == Activity.RESULT_OK) {
                launchVpnService(pendingVpnProfile, pendingVpnHttpPort)
                pendingVpnResult?.success(true)
            } else {
                pendingVpnResult?.success(false)
            }
            pendingVpnResult = null
        } else if (requestCode == REQ_PICK_VC) {
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            val path = uri?.let { copyUriToCache(it) }
            pendingPickResult?.success(path)
            pendingPickResult = null
        }
    }

    private fun copyUriToCache(uri: Uri): String? {
        return try {
            val outFile = File(cacheDir, "imported_${System.currentTimeMillis()}.vc")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            outFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }
}
