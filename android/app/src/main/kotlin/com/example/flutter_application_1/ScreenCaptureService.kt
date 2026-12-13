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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import com.google.firebase.database.DataSnapshot
import com.google.firebase.database.DatabaseError
import com.google.firebase.database.DatabaseReference
import com.google.firebase.database.FirebaseDatabase
import com.google.firebase.database.ValueEventListener
import org.json.JSONArray

/**
 * ScreenCaptureService — Yakınım Kalıcı Koruma ve Ekran Yakalama Foreground Servisi
 *
 * PRD 3:
 * - Uygulama arka plandayken bile bağlantıyı canlı tutar; kalıcı bildirim gösterir ("Yakınım Koruma Aktif").
 * - Android 14+ uyumlu: koruma için specialUse, ekran paylaşımında mediaProjection|specialUse.
 *
 * Cloud Function / FCM kullanılmaz. Bu servis Realtime Database'deki
 * `aileler/{kod}/istek` düğümünü NATIVE olarak dinler; böylece Flutter motoru
 * (uygulama arayüzü) kapalı olsa bile akrabanın bağlantı isteği alınır. İstek
 * gelince MainActivity öne getirilir, Flutter açılır ve ekran paylaşımı başlar.
 */
class ScreenCaptureService : Service() {

    companion object {
        private const val CHANNEL_ID = "screen_capture_channel"
        private const val NOTIFICATION_ID = 1002
        const val EXTRA_MODE = "mode"
        const val MODE_PROTECTION = "protection"
        const val MODE_PROJECTION = "projection"

        private const val TAG = "YakinimKoruma"
        private const val DB_URL =
            "https://yakinim-2d372-default-rtdb.europe-west1.firebasedatabase.app"
        private const val ISTEK_CHANNEL_ID = "baglanti_istegi_channel"
        private const val ISTEK_NOTIFICATION_ID = 1003
        private const val ISTEK_GECERLILIK_MS = 90_000L
        private const val YENIDEN_KUR_GECIKME_MS = 15_000L
        private const val SAGLIK_KONTROL_MS = 10 * 60 * 1000L

        @Volatile
        var isRunning: Boolean = false
            private set
    }

    private var wakeLock: PowerManager.WakeLock? = null

    // Aktif bir ekran paylaşımı varken gelen "protection" çağrısı FGS tipini
    // yalnızca koruma tipine düşürüp projeksiyonu kesmesin diye tutulur.
    private var projeksiyonAktif = false
    private val handler = Handler(Looper.getMainLooper())
    private var database: FirebaseDatabase? = null
    private val dinleyiciler = mutableMapOf<String, Pair<DatabaseReference, ValueEventListener>>()
    private var offsetRef: DatabaseReference? = null
    private var offsetListener: ValueEventListener? = null
    @Volatile
    private var sunucuSaatFarki = 0L
    private val islenenOturumlar = LinkedHashSet<String>()

    private val yenidenKur = Runnable { istekDinleyicileriniKur(zorla = true) }
    private val saglikKontrolu = object : Runnable {
        override fun run() {
            try {
                acquireWakeLock() // 24 saatlik süre dolmasın
                database?.goOnline() // Doze sonrası takılı kalmış bağlantıyı canlandır
                istekDinleyicileriniKur(zorla = false)
            } catch (e: Exception) {
                Log.w(TAG, "Sağlık kontrolü hatası: ${e.message}")
            }
            handler.postDelayed(this, SAGLIK_KONTROL_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createNotificationChannel()
        acquireWakeLock()
        handler.postDelayed(saglikKontrolu, SAGLIK_KONTROL_MS)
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
                // Sistem foreground'a izin vermezse servis yarım kalmasın; açılış alıcısı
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

        acquireWakeLock()
        // Servis yeniden başlatılsa (intent == null) bile dinleyiciler kurulur
        istekDinleyicileriniKur(zorla = false)

        return START_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        handler.removeCallbacksAndMessages(null)
        dinleyicileriKaldir()
        releaseWakeLock()
        super.onDestroy()
    }

    // ─── Realtime Database istek dinleyicisi (FCM yerine) ───────────────────────

    private fun kayitliKodlar(): List<String> {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (prefs.getString("flutter.kullanici_rol", null) != "yasli") return emptyList()
        val kodlar = mutableListOf<String>()
        try {
            val json = prefs.getString("flutter.eslesme_kodlari", null)
            if (!json.isNullOrEmpty()) {
                val dizi = JSONArray(json)
                for (i in 0 until dizi.length()) kodlar.add(dizi.getString(i))
            }
        } catch (e: Exception) {
            Log.w(TAG, "Kod listesi okunamadı: ${e.message}")
        }
        val tek = prefs.getString("flutter.eslesme_kodu", null)
        if (!tek.isNullOrEmpty() && !kodlar.contains(tek)) kodlar.add(tek)
        return kodlar.filter { it.length == 6 }
    }

    /**
     * `aileler/{kod}/istek` düğümlerini dinler. Aynı kod kümesi için tekrar
     * çağrılması güvenlidir ([zorla] false ise bir şey yapmaz).
     */
    private fun istekDinleyicileriniKur(zorla: Boolean) {
        try {
            handler.removeCallbacks(yenidenKur)
            val kodlar = kayitliKodlar()
            if (kodlar.isEmpty()) {
                dinleyicileriKaldir()
                return
            }
            if (!zorla && kodlar.toSet() == dinleyiciler.keys) return

            dinleyicileriKaldir()
            val db = database ?: FirebaseDatabase.getInstance(DB_URL).also { database = it }

            val farkRef = db.getReference(".info/serverTimeOffset")
            val farkListener = object : ValueEventListener {
                override fun onDataChange(snapshot: DataSnapshot) {
                    sunucuSaatFarki = (snapshot.value as? Number)?.toLong() ?: 0L
                }
                override fun onCancelled(error: DatabaseError) {}
            }
            farkRef.addValueEventListener(farkListener)
            offsetRef = farkRef
            offsetListener = farkListener

            for (kod in kodlar) {
                val ref = db.getReference("aileler/$kod/istek")
                val listener = object : ValueEventListener {
                    override fun onDataChange(snapshot: DataSnapshot) {
                        istegiDegerlendir(kod, snapshot)
                    }

                    override fun onCancelled(error: DatabaseError) {
                        // Ör. oturum henüz geri yüklenmedi: kısa süre sonra yeniden dene
                        Log.w(TAG, "İstek dinleyicisi iptal ($kod): ${error.message}")
                        handler.removeCallbacks(yenidenKur)
                        handler.postDelayed(yenidenKur, YENIDEN_KUR_GECIKME_MS)
                    }
                }
                ref.addValueEventListener(listener)
                dinleyiciler[kod] = Pair(ref, listener)
            }
            Log.i(TAG, "✅ ${kodlar.size} oda dinleniyor")
        } catch (e: Exception) {
            Log.w(TAG, "Dinleyici kurulamadı: ${e.message}")
            handler.removeCallbacks(yenidenKur)
            handler.postDelayed(yenidenKur, YENIDEN_KUR_GECIKME_MS)
        }
    }

    private fun dinleyicileriKaldir() {
        try {
            for ((_, cift) in dinleyiciler) cift.first.removeEventListener(cift.second)
            val fr = offsetRef
            val fl = offsetListener
            if (fr != null && fl != null) fr.removeEventListener(fl)
        } catch (e: Exception) {
            Log.w(TAG, "Dinleyici kaldırılamadı: ${e.message}")
        }
        dinleyiciler.clear()
        offsetRef = null
        offsetListener = null
    }

    private fun istegiDegerlendir(kod: String, snapshot: DataSnapshot) {
        try {
            if ((snapshot.child("durum").value as? String) != "baglan") return
            val oturum = snapshot.child("sessionId").value as? String ?: return

            val zaman = (snapshot.child("zaman").value as? Number)?.toLong() ?: 0L
            val simdi = System.currentTimeMillis() + sunucuSaatFarki
            if (zaman > 0 && simdi - zaman > ISTEK_GECERLILIK_MS) return // bayat istek

            if (!islenenOturumlar.add(oturum)) return // aynı oturum için tek uyandırma
            while (islenenOturumlar.size > 20) {
                islenenOturumlar.remove(islenenOturumlar.first())
            }

            Log.i(TAG, "📩 Bağlantı isteği alındı ($kod) → uygulama öne getiriliyor")
            uygulamayiOneGetir()
        } catch (e: Exception) {
            Log.w(TAG, "İstek değerlendirilemedi: ${e.message}")
        }
    }

    /**
     * Uygulamayı öne getirir. "Diğer uygulamaların üzerinde göster" izni varsa
     * arka plandan doğrudan açılır; ayrıca tam ekran bildirimle yedeklenir.
     */
    private fun uygulamayiOneGetir() {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_WAKE_UP, true)
        }
        try {
            startActivity(intent)
        } catch (e: Exception) {
            Log.w(TAG, "Activity doğrudan açılamadı: ${e.message}")
        }

        try {
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pending = PendingIntent.getActivity(this, 1, intent, pendingFlags)
            val bildirim = NotificationCompat.Builder(this, ISTEK_CHANNEL_ID)
                .setContentTitle("Yakınınız bağlanıyor")
                .setContentText("Yardım için ekranınız paylaşılacak. Açmak için dokunun.")
                .setSmallIcon(android.R.drawable.ic_menu_share)
                .setContentIntent(pending)
                .setFullScreenIntent(pending, true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setAutoCancel(true)
                .setTimeoutAfter(60_000L)
                .build()
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(ISTEK_NOTIFICATION_ID, bildirim)
        } catch (e: Exception) {
            Log.w(TAG, "Bağlantı bildirimi gösterilemedi: ${e.message}")
        }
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
            "Yakınlarınızın bağlantı isteği bekleniyor."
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

            val istekKanali = NotificationChannel(
                ISTEK_CHANNEL_ID,
                "Yakınım Bağlantı İsteği",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Yakınınız size yardım etmek için bağlanırken gösterilir"
            }
            manager.createNotificationChannel(istekKanali)
        }
    }
}
