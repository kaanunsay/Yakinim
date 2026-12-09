package com.example.flutter_application_1

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * ScreenCaptureService — Yakınım Kalıcı Koruma ve Ekran Yakalama Foreground Servisi
 *
 * PRD 3:
 * - Uygulama arka plandayken bile bağlantıyı canlı tutar; kalıcı bildirim gösterir ("Yakınım Koruma Aktif").
 * - Android 14+ uyumlu: koruma için specialUse, ekran paylaşımında mediaProjection|specialUse.
 */
class ScreenCaptureService : Service() {

    companion object {
        private const val TAG = "ScreenCaptureService"
        private const val CHANNEL_ID = "screen_capture_channel"
        private const val NOTIFICATION_ID = 1002
        const val EXTRA_MODE = "mode"
        const val MODE_PROTECTION = "protection"
        const val MODE_PROJECTION = "projection"

        @Volatile
        var isRunning: Boolean = false
            private set
    }

    private var wakeLock: PowerManager.WakeLock? = null

    // Aktif bir ekran paylaşımı varken gelen "protection" çağrısı FGS tipini
    // yalnızca koruma tipine düşürüp projeksiyonu kesmesin diye tutulur.
    private var projeksiyonAktif = false

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createNotificationChannel()
        acquireWakeLock()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        isRunning = true
        // Mod verilmemesi: null intent = START_STICKY yeniden başlatması → koruma.
        // Extra'sız intent = flutter_webrtc getDisplayMedia (izin alındıktan hemen
        // sonra) → projeksiyon. Koruma başlatan tüm çağrılar MODE_PROTECTION'ı açıkça verir.
        val mode = when {
            intent == null -> MODE_PROTECTION
            else -> intent.getStringExtra(EXTRA_MODE) ?: MODE_PROJECTION
        }
        val notification = createNotification(mode)
        Log.i(TAG, "onStartCommand mode=$mode")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // Koruma için specialUse: dataSync'in aksine Android 15'te açılışta
            // başlatılabilir ve günlük 6 saat sınırı yoktur.
            val koruma = ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            if (mode == MODE_PROJECTION || projeksiyonAktif) {
                try {
                    startForeground(
                        NOTIFICATION_ID, notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or koruma
                    )
                    projeksiyonAktif = true
                    Log.i(TAG, "FGS tipi: mediaProjection|specialUse")
                    return START_STICKY
                } catch (e: Exception) {
                    // İzin tokenı yoksa/projeksiyon bittiyse tip reddedilir; koruma olarak devam et
                    projeksiyonAktif = false
                    Log.w(TAG, "mediaProjection FGS reddedildi: ${e.message}")
                }
            }
            try {
                startForeground(NOTIFICATION_ID, notification, koruma)
                Log.i(TAG, "FGS tipi: specialUse")
            } catch (e: Exception) {
                // Sistem foreground'a izin vermezse servis yarım kalmasın; FCM uyandırması
                // veya uygulamanın bir sonraki açılışı servisi yeniden başlatır.
                Log.w(TAG, "Koruma FGS başlatılamadı: ${e.message}")
                isRunning = false
                stopSelf()
                return START_NOT_STICKY
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                startForeground(
                    NOTIFICATION_ID, notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                )
            } catch (e: Exception) {
                Log.w(TAG, "startForeground hatası: ${e.message}")
                startForeground(NOTIFICATION_ID, notification)
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        return START_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "Yakinim::ProtectionWakeLock"
            ).apply {
                setReferenceCounted(false)
                acquire(24 * 60 * 60 * 1000L)
            }
        } catch (_: Exception) {}
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun createNotification(mode: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)

        val title = "Yakınım Koruma Aktif"
        val body = if (mode == MODE_PROJECTION) {
            "Ekranınız şu anda yakınınızla paylaşılıyor ve uzaktan destek aktif."
        } else {
            "Cihazınız yakınlarınızın uzaktan desteğine hazır şekilde korunmaktadır."
        }

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Yakınım Koruma Aktif",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Yakınım arka plan uzaktan erişim ve koruma bildirimi"
            }
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(channel)
        }
    }
}
