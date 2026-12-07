package com.v2connect.v2connect

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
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
                    result.success(detectShareIPv4())
                }
                else -> result.notImplemented()
            }
        }

        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIncomingIntent(intent)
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

    private fun detectShareIPv4(): String {
        var hotspotIp: String? = null
        var wlanIp: String? = null
        var fallbackIp: String? = null

        // 1. Inspect network interfaces (catches Android Hotspot ap0/swlan0/wlan1/rndis0)
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces()
            while (ifaces != null && ifaces.hasMoreElements()) {
                val nif = ifaces.nextElement()
                if (!nif.isUp || nif.isLoopback) continue
                val name = nif.name.lowercase()
                if (name.startsWith("tun") || name.startsWith("dummy")) continue
                val addrs = nif.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (ip.startsWith("10.200.200.") || ip.startsWith("169.254.")) continue
                        if (name.startsWith("ap") || name.startsWith("swlan") ||
                            name.startsWith("rndis") || name.startsWith("usb") ||
                            ip.startsWith("192.168.43.") || ip.startsWith("192.168.49.") ||
                            ip.startsWith("192.168.137.")
                        ) {
                            hotspotIp = ip
                        } else if (name.startsWith("wlan")) {
                            wlanIp = ip
                        } else if (fallbackIp == null) {
                            fallbackIp = ip
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }

        if (!hotspotIp.isNullOrEmpty()) return hotspotIp

        // 2. Fallback via ConnectivityManager LinkProperties (works on Android 11-15 SELinux)
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            for (net in cm.allNetworks) {
                val lp = cm.getLinkProperties(net) ?: continue
                for (la in lp.linkAddresses) {
                    val addr = la.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (ip.startsWith("10.200.200.") || ip.startsWith("169.254.")) continue
                        if (wlanIp == null) wlanIp = ip
                    }
                }
            }
        } catch (_: Exception) {
        }

        return wlanIp ?: fallbackIp ?: "192.168.43.1"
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
