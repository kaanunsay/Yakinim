package com.example.flutter_application_1

import android.app.Activity
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * MainActivity — Flutter ile Android native arasındaki köprü
 *
 * Yönetilen MethodChannel'lar:
 * - remote_control: Accessibility Service komutları + durum kontrolü
 * - media_projection: Ekran paylaşımı izni akışı
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val REMOTE_CONTROL_CHANNEL = "yakinim/remote_control"
        private const val MEDIA_PROJECTION_CHANNEL = "yakinim/media_projection"
        private const val MEDIA_PROJECTION_REQUEST_CODE = 1001
    }

    private var mediaProjectionResultChannel: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ── Uzaktan Kontrol Kanalı ─────────────────────────────────────────────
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
                else -> result.notImplemented()
            }
        }

        // ── MediaProjection Kanalı ─────────────────────────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_PROJECTION_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                // Ekran kaydı izni iste (sistem dialog'u gösterir)
                "requestScreenCapture" -> {
                    mediaProjectionResultChannel = result
                    val projectionManager =
                        getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                    val intent = projectionManager.createScreenCaptureIntent()
                    startActivityForResult(intent, MEDIA_PROJECTION_REQUEST_CODE)
                    // Sonuç onActivityResult'ta gelecek
                }
                "startScreenCaptureService" -> {
                    val serviceIntent = Intent(this, ScreenCaptureService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(serviceIntent)
                    } else {
                        startService(serviceIntent)
                    }
                    result.success(true)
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
        // 123 request code'u flutter_webrtc kütüphanesinin içindeki MediaProjection istek kodudur.
        if ((requestCode == MEDIA_PROJECTION_REQUEST_CODE || requestCode == 123) && resultCode == Activity.RESULT_OK && data != null) {
            try {
                val serviceIntent = Intent(this, ScreenCaptureService::class.java)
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
