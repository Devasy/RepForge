package com.devasy.repforge

import android.Manifest
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

class MainActivity : FlutterFragmentActivity() {
    private var permissionResult: MethodChannel.Result? = null
    private var localNetworkResult: MethodChannel.Result? = null
    private var disconnectPairing: (() -> Unit)? = null

    private companion object {
        const val LOCAL_NETWORK_PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
        const val LOCAL_NETWORK_REQUEST = 9043
    }


    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "repforge/rest_alert")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT < 33 ||
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(RestAlertReceiver.notificationsAllowed(this))
                        } else if (permissionResult != null) {
                            result.error("permission_pending", "A notification permission request is pending", null)
                        } else {
                            permissionResult = result
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9041)
                        }
                    }
                    "schedule" -> {
                        val deadline = call.argument<Number>("deadlineMillis")?.toLong()
                        if (deadline == null) {
                            result.error("invalid_deadline", "A rest deadline is required", null)
                        } else {
                            RestAlertReceiver.schedule(
                                this, deadline,
                                call.argument<Boolean>("sound") == true,
                                call.argument<Boolean>("vibration") == true
                            )
                            result.success(null)
                        }
                    }
                    "cancel" -> {
                        RestAlertReceiver.cancel(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        val pairing = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "repforge/mcp_pairing")
        val disconnect = { pairing.invokeMethod("disconnect", null) }
        disconnectPairing = disconnect
        McpPairingService.onDisconnect = disconnect
        pairing.setMethodCallHandler { call, result ->
                if (call.method == "startBackground") {
                    result.success(McpPairingService.start(this))
                } else if (call.method == "stopBackground") {
                    McpPairingService.stop(this)
                    result.success(null)
                } else if (call.method == "showPending") {
                    McpPairingService.showPending(this, (call.arguments as? Number)?.toInt() ?: 0)
                    result.success(null)
                } else if (call.method == "setKeepScreenOn") {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) {
                        window.addFlags(flag)
                    } else {
                        window.clearFlags(flag)
                    }
                    result.success(null)
                } else if (call.method != "requestLanAddress") {
                    result.notImplemented()
                } else if (
                    Build.VERSION.SDK_INT < 37 ||
                    applicationInfo.targetSdkVersion < 37 ||
                    checkSelfPermission(LOCAL_NETWORK_PERMISSION) == PackageManager.PERMISSION_GRANTED
                ) {
                    respondWithLanAddress(result)
                } else if (localNetworkResult != null) {
                    result.error("permission_pending", "A local network request is pending", null)
                } else {
                    localNetworkResult = result
                    requestPermissions(arrayOf(LOCAL_NETWORK_PERMISSION), LOCAL_NETWORK_REQUEST)
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The pairing server lives in this engine, so the service must not outlive it.
        if (McpPairingService.onDisconnect === disconnectPairing) {
            McpPairingService.onDisconnect = null
            McpPairingService.stop(this)
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Suppress("DEPRECATION")
    private fun respondWithLanAddress(result: MethodChannel.Result) {
        val manager = getSystemService(ConnectivityManager::class.java)
        if (manager == null) {
            result.success(null)
            return
        }
        val preferred = manager.activeNetwork
        val networks = (listOfNotNull(preferred) + manager.allNetworks).distinct()
        val address = networks.asSequence()
            .filter { network ->
                val capabilities = manager.getNetworkCapabilities(network)
                capabilities != null &&
                    !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                    (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
            }
            .flatMap { network ->
                manager.getLinkProperties(network)?.linkAddresses.orEmpty().asSequence()
            }
            .map { it.address }
            .filterIsInstance<Inet4Address>()
            .firstOrNull { it.isSiteLocalAddress || it.isLinkLocalAddress }
        result.success(address?.hostAddress)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 9041) {
            permissionResult?.success(
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED &&
                    RestAlertReceiver.notificationsAllowed(this)
            )
            permissionResult = null
        }
        if (requestCode == LOCAL_NETWORK_REQUEST) {
            val result = localNetworkResult ?: return
            localNetworkResult = null
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
                respondWithLanAddress(result)
            } else {
                result.error("permission_denied", "Local network access is required to pair", null)
            }
        }
    }
}
