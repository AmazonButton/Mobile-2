package com.example.smart_order_button

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.os.CancellationSignal
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val deepLinkChannelName = "smartorder/deep_link"
    private val locationChannelName = "smartorder/location"
    private var deepLinkChannel: MethodChannel? = null
    private var pendingLink: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deepLinkChannelName)
        deepLinkChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialLink") {
                val link = pendingLink ?: intent?.dataString
                pendingLink = null
                result.success(link)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, locationChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "getCurrentLocation") {
                    fetchHighAccuracyLocation(result)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun isMockLocation(location: Location): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            location.isMock
        } else {
            @Suppress("DEPRECATION")
            location.isFromMockProvider
        }
    }

    private fun fetchHighAccuracyLocation(result: MethodChannel.Result) {
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasFine) {
            result.error("PERMISSION_DENIED", "Ứng dụng cần quyền vị trí chính xác (GPS).", null)
            return
        }

        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null || !LocationManagerCompat.isLocationEnabled(lm)) {
            result.error("GPS_DISABLED", "GPS trên thiết bị đang tắt. Vui lòng bật vị trí để tiếp tục.", null)
            return
        }

        val provider = when {
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
            lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
            else -> LocationManager.PASSIVE_PROVIDER
        }

        val cancellationSignal = CancellationSignal()
        val handler = Handler(Looper.getMainLooper())
        var replied = false

        val timeoutRunnable = Runnable {
            if (!replied) {
                cancellationSignal.cancel()
                val fallback = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
                    ?: lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                if (fallback != null) {
                    replied = true
                    result.success(
                        mapOf(
                            "latitude" to fallback.latitude,
                            "longitude" to fallback.longitude,
                            "isMock" to isMockLocation(fallback),
                            "accuracy" to fallback.accuracy.toDouble()
                        )
                    )
                } else {
                    replied = true
                    result.error("LOCATION_TIMEOUT", "Không lấy được tín hiệu GPS. Vui lòng ra nơi thoáng và thử lại.", null)
                }
            }
        }
        handler.postDelayed(timeoutRunnable, 10000L)

        try {
            LocationManagerCompat.getCurrentLocation(
                lm,
                provider,
                cancellationSignal,
                ContextCompat.getMainExecutor(this)
            ) { location ->
                handler.removeCallbacks(timeoutRunnable)
                if (replied) return@getCurrentLocation
                if (location != null) {
                    replied = true
                    result.success(
                        mapOf(
                            "latitude" to location.latitude,
                            "longitude" to location.longitude,
                            "isMock" to isMockLocation(location),
                            "accuracy" to location.accuracy.toDouble()
                        )
                    )
                } else {
                    val fallback = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
                        ?: lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                    if (fallback != null) {
                        replied = true
                        result.success(
                            mapOf(
                                "latitude" to fallback.latitude,
                                "longitude" to fallback.longitude,
                                "isMock" to isMockLocation(fallback),
                                "accuracy" to fallback.accuracy.toDouble()
                            )
                        )
                    } else {
                        replied = true
                        result.error("LOCATION_UNAVAILABLE", "Không xác định được vị trí hiện tại. Vui lòng thử lại.", null)
                    }
                }
            }
        } catch (e: SecurityException) {
            handler.removeCallbacks(timeoutRunnable)
            if (!replied) {
                replied = true
                result.error("PERMISSION_DENIED", "Thiếu quyền truy cập vị trí GPS.", null)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = intent.dataString
        if (!link.isNullOrEmpty()) {
            if (deepLinkChannel != null) {
                deepLinkChannel?.invokeMethod("onDeepLink", link)
            } else {
                pendingLink = link
            }
        }
    }
}
