package com.example.flutter_application_1

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * MainActivity — Flutter ile Android native arasındaki köprü
 *
 * Yönetilen MethodChannel'lar:
 * - remote_control: Accessibility Service komutları + durum kontrolü + sistem izinleri (Overlay, Pil Optimizasyonu)
 * - media_projection: Ekran paylaşımı izni akışı + Kalıcı Koruma Foreground Service yönetimi + Arka plandan uyandırma
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val REMOTE_CONTROL_CHANNEL = "yakinim/remote_control"
        private const val MEDIA_PROJECTION_CHANNEL = "yakinim/media_projection"
        private const val MEDIA_PROJECTION_REQUEST_CODE = 1001
        const val EXTRA_WAKE_UP = "yakinim_wake_up"

        @Volatile
        var lastProjectionGrantedAt: Long = 0L
            private set
    }

    private var mediaProjectionResultChannel: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleWakeUpFlags(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleWakeUpFlags(intent)
    }

    private fun handleWakeUpFlags(intent: Intent?) {
        if (intent?.getBooleanExtra(EXTRA_WAKE_UP, false) == true) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ── Uzaktan Kontrol & Sistem İzinleri Kanalı ───────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            REMOTE_CONTROL_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                // Accessibility Service aktif mi?
                "isAccessibilityEnabled" -> {
                    result.success(RemoteControlService.isActive())
                }
                // Kullanıcıyı Erişilebilirlik ayarlarına yönlendir
                "openAccessibilitySettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    result.success(null)
                }
                // SYSTEM_ALERT_WINDOW (Üstte Gösterim) izni var mı?
                "isOverlayPermissionGranted" -> {
                    val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        Settings.canDrawOverlays(this)
                    } else {
                        true
                    }
                    result.success(granted)
                }
                // SYSTEM_ALERT_WINDOW ayarlarını aç
                "requestOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(intent)
                    }
                    result.success(null)
                }
                // IGNORE_BATTERY_OPTIMIZATIONS izni var mı?
                "isBatteryOptimizationIgnored" -> {
                    val ignored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        pm.isIgnoringBatteryOptimizations(packageName)
                    } else {
                        true
                    }
                    result.success(ignored)
                }
                // Pil optimizasyonunu devre dışı bırakma penceresini aç
                "requestIgnoreBatteryOptimization" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            val intent = Intent(
                                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                Uri.parse("package:$packageName")
                            )
                            startActivity(intent)
                        } catch (_: Exception) {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                        }
                    }
                    result.success(null)
                }
                // JSON komutunu servise ilet
                "executeCommand" -> {
                    val commandJson = call.argument<String>("command") ?: ""
                    val success = RemoteControlService.executeCommand(commandJson)
                    result.success(success)
                }
                // Ekran boyutlarını al (koordinat ölçekleme için)
                "getScreenSize" -> {
                    val metrics = resources.displayMetrics
                    result.success(mapOf(
                        "width" to metrics.widthPixels,
                        "height" to metrics.heightPixels,
                        "density" to metrics.density
                    ))
                }
                // Pil seviyesi ve şarj durumunu al (telemetri için)
                "getDeviceStatus" -> {
                    val batteryIntent = registerReceiver(
                        null,
                        IntentFilter(Intent.ACTION_BATTERY_CHANGED)
                    )
                    val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                    val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
                    val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
                    val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
                            status == BatteryManager.BATTERY_STATUS_FULL
                    val batteryPct = if (level >= 0 && scale > 0) (level * 100) / scale else 100
                    result.success(mapOf(
                        "batteryLevel" to batteryPct,
                        "isCharging" to isCharging,
                        "accessibilityEnabled" to RemoteControlService.isActive(),
                        "protectionRunning" to ScreenCaptureService.isRunning,
                        "hasProjectionConsent" to (lastProjectionGrantedAt > 0L)
                    ))
                }
                else -> result.notImplemented()
            }
        }

        // ── MediaProjection & Koruma Foreground Servisi Kanalı ─────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_PROJECTION_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                // Ekran kaydı izni iste (sistem dialog'u gösterir)
                "requestScreenCapture" -> {
                    mediaProjectionResultChannel = result
                    RemoteControlService.armAutoConfirm(15_000L)
                    val projectionManager =
                        getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                    val intent = projectionManager.createScreenCaptureIntent()
                    startActivityForResult(intent, MEDIA_PROJECTION_REQUEST_CODE)
                }
                // MediaProjection diyalogu açılmadan hemen önce güvenli otomatik onayı kur
                "armProjectionAutoConfirm" -> {
                    val durationMs = (call.argument<Number>("durationMs")?.toLong()) ?: 15_000L
                    RemoteControlService.armAutoConfirm(durationMs)
                    result.success(true)
                }
                // Arka plandayken gelen bağlantıda uygulamayı öne getir (MediaProjection için)
                "bringToFront" -> {
                    try {
                        val wakeIntent = Intent(this, MainActivity::class.java).apply {
                            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP
                            putExtra(EXTRA_WAKE_UP, true)
                        }
                        startActivity(wakeIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        android.util.Log.w("MainActivity", "bringToFront hatası: ${e.message}")
                        result.success(false)
                    }
                }
                // "Yakınım Koruma Aktif" kalıcı foreground servisini başlat
                "startProtectionService" -> {
                    val serviceIntent = Intent(this, ScreenCaptureService::class.java).apply {
                        putExtra(ScreenCaptureService.EXTRA_MODE, ScreenCaptureService.MODE_PROTECTION)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(serviceIntent)
                    } else {
                        startService(serviceIntent)
                    }
                    result.success(true)
                }
                "isProtectionServiceRunning" -> {
                    result.success(ScreenCaptureService.isRunning)
                }
                "startScreenCaptureService" -> {
                    val serviceIntent = Intent(this, ScreenCaptureService::class.java).apply {
                        putExtra(ScreenCaptureService.EXTRA_MODE, ScreenCaptureService.MODE_PROJECTION)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(serviceIntent)
                    } else {
                        startService(serviceIntent)
                    }
                    result.success(true)
                }
                // Hareketsiz ekranda yeni bağlanan akrabaya kare gitmesi için yeniden çizim
                "ekraniTazele" -> {
                    result.success(RemoteControlService.ekraniTazele())
                }
                "stopScreenCaptureService" -> {
                    val serviceIntent = Intent(this, ScreenCaptureService::class.java)
                    stopService(serviceIntent)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // Android 14+: Ekran paylaşımı izni onaylandığında, flutter_webrtc devreye girmeden
        // önce FGS'yi başlatıyoruz. Bu kısa pencerede sistem mediaProjection iznini tanıyor.
        if ((requestCode == MEDIA_PROJECTION_REQUEST_CODE || requestCode == 123) && resultCode == Activity.RESULT_OK && data != null) {
            lastProjectionGrantedAt = System.currentTimeMillis()
            RemoteControlService.disarmAutoConfirm()
            try {
                val serviceIntent = Intent(this, ScreenCaptureService::class.java).apply {
                    putExtra(ScreenCaptureService.EXTRA_MODE, ScreenCaptureService.MODE_PROJECTION)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(serviceIntent)
                } else {
                    startService(serviceIntent)
                }
            } catch (e: Exception) {
                android.util.Log.w("MainActivity", "FGS başlatılamadı: ${e.message}")
            }
        }

        // flutter_webrtc ve diğer plugin'lerin sonucu işlemesine izin ver
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == MEDIA_PROJECTION_REQUEST_CODE) {
            if (resultCode == Activity.RESULT_OK && data != null) {
                mediaProjectionResultChannel?.success(mapOf(
                    "resultCode" to resultCode,
                    "granted" to true,
                ))
            } else {
                mediaProjectionResultChannel?.success(mapOf(
                    "resultCode" to resultCode,
                    "granted" to false,
                ))
            }
            mediaProjectionResultChannel = null
        }
    }
}
