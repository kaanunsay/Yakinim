package com.example.flutter_application_1

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/**
 * BootReceiver — Yaşlı cihazı yeniden başlatıldığında veya uygulama güncellendiğinde
 * "Yakınım Koruma Aktif" foreground servisini otomatik olarak başlatır.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == "android.intent.action.QUICKBOOT_POWERON"
        ) {
            try {
                // Flutter SharedPreferences dosyasında yaşlı rolü kayıtlı mı kontrol et
                val prefs = context.getSharedPreferences(
                    "FlutterSharedPreferences",
                    Context.MODE_PRIVATE
                )
                val rol = prefs.getString("flutter.kullanici_rol", null)
                if (rol == "yasli") {
                    val serviceIntent = Intent(context, ScreenCaptureService::class.java).apply {
                        putExtra(ScreenCaptureService.EXTRA_MODE, ScreenCaptureService.MODE_PROTECTION)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(serviceIntent)
                    } else {
                        context.startService(serviceIntent)
                    }
                    Log.i("BootReceiver", "✅ Cihaz açılışında Yakınım Koruma Servisi başlatıldı")
                }
            } catch (e: Exception) {
                Log.w("BootReceiver", "⚠️ Açılışta servis başlatılamadı: ${e.message}")
            }
        }
    }
}
