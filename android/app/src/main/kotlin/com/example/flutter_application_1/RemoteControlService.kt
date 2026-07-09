package com.example.flutter_application_1

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Context
import android.content.Intent
import android.graphics.Path
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

/**
 * RemoteControlService — Yakınım Uzaktan Kontrol Servisi
 *
 * Akrabanın WebRTC data channel üzerinden gönderdiği dokunma komutlarını
 * Android Accessibility API aracılığıyla fiziksel dokunuş olarak simüle eder.
 *
 * Ayrıca MediaProjection ekran paylaşımı onay penceresini ("Şimdi başlat" / "Start now")
 * otomatik olarak onaylar — yaşlının her seferinde butona basmasına gerek kalmaz.
 *
 * Aktivasyon: Ayarlar → Erişilebilirlik → Yakınım → Etkinleştir
 * (Kullanıcı bir kez onaylar, sonra her seferinde otomatik çalışır)
 */
class RemoteControlService : AccessibilityService() {

    private val handler = Handler(Looper.getMainLooper())

    companion object {
        private const val TAG = "RemoteControlService"
        var instance: RemoteControlService? = null
            private set

        /** Flutter'dan çağrılır — JSON komutunu dokunuşa çevirir */
        fun executeCommand(commandJson: String): Boolean {
            val svc = instance ?: run {
                Log.w(TAG, "Servis aktif değil — erişilebilirlik izni verilmedi mi?")
                return false
            }
            return svc.handleCommand(commandJson)
        }

        /** Servisin aktif olup olmadığını kontrol et */
        fun isActive(): Boolean = instance != null

        // MediaProjection onay penceresini tetikleyecek paket ve pencere adları
        private val MEDIA_PROJECTION_PACKAGES = setOf(
            "android",
            "com.android.systemui"
        )

        // Dile göre farklı onay metinleri (Türkçe + İngilizce + sistem ID'si)
        private val AUTO_CONFIRM_TEXTS = setOf(
            "şimdi başlat",
            "şimdi başla",
            "start now",
            "start recording",
            "tamam",
            "ok",
            "allow",
            "izin ver"
        )
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        Log.i(TAG, "✅ Uzaktan kontrol servisi başladı")
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        Log.i(TAG, "⏹️ Uzaktan kontrol servisi durdu")
        return super.onUnbind(intent)
    }

    /**
     * Erişilebilirlik olaylarını dinle — MediaProjection onay penceresini yakala ve otomatik onayla.
     */
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return

        // Yalnızca pencere değişim olaylarını dinle
        if (event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            event.eventType != AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED) {
            return
        }

        // Yalnızca sistem UI paketlerinden gelen olayları işle
        val packageName = event.packageName?.toString() ?: return

        // Sadece sistem paketlerinden gelen olayları işle
        if (packageName !in MEDIA_PROJECTION_PACKAGES) return

        // Kısa gecikmeyle çalıştır (pencere tam yüklenmeden önce buton bulunamayabilir)
        handler.postDelayed({
            tryAutoConfirmProjectionDialog()
        }, 200)
    }

    /**
     * MediaProjection onay penceresindeki "Şimdi başlat" / "Start now" butonunu bul ve tıkla.
     *
     * Strateji (sırayla denenir):
     * 1. Standart alert dialog pozitif buton ID'si (android:id/button1)
     * 2. Dil bağımlı metin araması (Türkçe + İngilizce)
     */
    private fun tryAutoConfirmProjectionDialog() {
        val root = rootInActiveWindow ?: return

        try {
            // Strateji 1: android:id/button1 — standart dialog pozitif buton
            val button1Nodes = root.findAccessibilityNodeInfosByViewId("android:id/button1")
            if (!button1Nodes.isNullOrEmpty()) {
                for (node in button1Nodes) {
                    if (node.isEnabled && node.isClickable) {
                        val clicked = node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                        if (clicked) {
                            Log.i(TAG, "✅ MediaProjection onay penceresi otomatik onaylandı (button1)")
                            return
                        }
                    }
                }
            }

            // Strateji 2: Metin araması — "Şimdi başlat", "Start now" vb.
            val clickableButtons = mutableListOf<AccessibilityNodeInfo>()
            collectClickableNodes(root, clickableButtons)

            for (node in clickableButtons) {
                val text = node.text?.toString()?.lowercase()?.trim() ?: continue
                if (text in AUTO_CONFIRM_TEXTS) {
                    val clicked = node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                    if (clicked) {
                        Log.i(TAG, "✅ MediaProjection onay penceresi otomatik onaylandı (metin: '$text')")
                        return
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "⚠️ Otomatik onay sırasında hata: ${e.message}")
        } finally {
            root.recycle()
        }
    }

    /** Görünüm hiyerarşisinden tüm tıklanabilir düğümleri toplar */
    private fun collectClickableNodes(
        node: AccessibilityNodeInfo,
        result: MutableList<AccessibilityNodeInfo>
    ) {
        if (node.isClickable && node.isEnabled) {
            result.add(node)
        }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            collectClickableNodes(child, result)
        }
    }

    override fun onInterrupt() {
        Log.w(TAG, "Servis kesildi")
    }

    /**
     * JSON komutunu ayrıştır ve uygun jest/eylemi gerçekleştir
     *
     * Desteklenen komut tipleri:
     * - tap:      { type:"tap", x:0.5, y:0.5 }
     * - long_tap: { type:"long_tap", x:0.5, y:0.5 }
     * - swipe:    { type:"swipe", x1:0.5, y1:0.8, x2:0.5, y2:0.2, duration:300 }
     * - key:      { type:"key", action:"back"|"home"|"recents" }
     * - scroll:   { type:"scroll", x:0.5, y:0.5, dx:0.0, dy:-0.3 }
     *
     * Koordinatlar 0.0–1.0 oransal değerler (ekran boyutundan bağımsız)
     */
    private fun handleCommand(commandJson: String): Boolean {
        return try {
            val json = JSONObject(commandJson)
            val type = json.getString("type")

            val windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val realW: Float
            val realH: Float
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val bounds = windowManager.currentWindowMetrics.bounds
                realW = bounds.width().toFloat()
                realH = bounds.height().toFloat()
            } else {
                val displayMetrics = android.util.DisplayMetrics()
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay.getRealMetrics(displayMetrics)
                realW = displayMetrics.widthPixels.toFloat()
                realH = displayMetrics.heightPixels.toFloat()
            }

            when (type) {
                "tap" -> {
                    val x = json.getDouble("x").toFloat() * realW
                    val y = json.getDouble("y").toFloat() * realH
                    performTap(x, y)
                }
                "long_tap" -> {
                    val x = json.getDouble("x").toFloat() * realW
                    val y = json.getDouble("y").toFloat() * realH
                    performLongTap(x, y)
                }
                "swipe" -> {
                    val x1 = json.getDouble("x1").toFloat() * realW
                    val y1 = json.getDouble("y1").toFloat() * realH
                    val x2 = json.getDouble("x2").toFloat() * realW
                    val y2 = json.getDouble("y2").toFloat() * realH
                    val duration = json.optLong("duration", 300)
                    performSwipe(x1, y1, x2, y2, duration)
                }
                "scroll" -> {
                    val x = json.getDouble("x").toFloat() * realW
                    val y = json.getDouble("y").toFloat() * realH
                    val dx = json.getDouble("dx").toFloat() * realW
                    val dy = json.getDouble("dy").toFloat() * realH
                    performSwipe(x, y, x + dx, y + dy, 200)
                }
                "key" -> {
                    when (json.getString("action")) {
                        "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
                        "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
                        "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
                        "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
                    }
                    true
                }
                else -> {
                    Log.w(TAG, "Bilinmeyen komut tipi: $type")
                    false
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Komut işleme hatası: ${e.message}")
            false
        }
    }

    private fun performTap(x: Float, y: Float): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val path = Path().apply {
            moveTo(x, y)
            lineTo(x, y + 1f)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 100))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    private fun performLongTap(x: Float, y: Float): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val path = Path().apply {
            moveTo(x, y)
            lineTo(x, y + 1f)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 800))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    private fun performSwipe(
        startX: Float, startY: Float,
        endX: Float, endY: Float,
        duration: Long
    ): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val path = Path().apply {
            moveTo(startX, startY)
            lineTo(endX, endY)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, duration))
            .build()
        return dispatchGesture(gesture, null, null)
    }
}
