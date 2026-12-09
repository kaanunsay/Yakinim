package com.example.flutter_application_1

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.util.Log

/**
 * FCM "wake_up" data mesajını native olarak yakalar.
 *
 * Akraba "Bağlan"a bastığında Cloud Function yaşlının telefonuna yüksek öncelikli
 * bir data mesajı gönderir. Uygulama kapalı (son uygulamalardan kaydırılmış) veya
 * telefon yeni açılmış olsa bile bu alıcı çalışır:
 *  1. "Yakınım Koruma Aktif" servisini başlatır
 *  2. MainActivity'yi öne getirir → Flutter açılır, bekleyen isteği görür ve
 *     ekran paylaşımını otomatik başlatır.
 *
 * Arka plandan Activity başlatmak için "Diğer uygulamaların üzerinde göster"
 * (SYSTEM_ALERT_WINDOW) izni gereklidir; kurulum sihirbazı bu izni zaten ister.
 *
 * Flutter'ın firebase_messaging alıcısı da aynı yayını almaya devam eder;
 * bu alıcı ona engel olmaz.
 */
class WakeUpReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        try {
            val extras = intent?.extras ?: return
            if (extras.getString("type") != "wake_up") return

            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE
            )
            if (prefs.getString("flutter.kullanici_rol", null) != "yasli") return

            Log.i(TAG, "📨 Wake-up alındı (kod: ${extras.getString("kod")})")

            // 1. Koruma servisini başlat (yüksek öncelikli FCM, FGS başlatma iznini geçici olarak verir)
            try {
                val serviceIntent = Intent(context, ScreenCaptureService::class.java).apply {
                    putExtra(ScreenCaptureService.EXTRA_MODE, ScreenCaptureService.MODE_PROTECTION)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(serviceIntent)
                } else {
                    context.startService(serviceIntent)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Koruma servisi başlatılamadı: ${e.message}")
            }

            // 2. Uygulamayı öne getir
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                !Settings.canDrawOverlays(context)
            ) {
                Log.w(TAG, "Overlay izni yok; arka plandan açılış engellenebilir")
            }
            val activityIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(MainActivity.EXTRA_WAKE_UP, true)
            }
            context.startActivity(activityIntent)
        } catch (e: Exception) {
            Log.w(TAG, "Wake-up işlenemedi: ${e.message}")
        }
    }

    companion object {
        private const val TAG = "WakeUpReceiver"
    }
}
