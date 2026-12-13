package com.example.flutter_application_1

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Path
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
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

        @Volatile
        private var autoConfirmUntilMs: Long = 0L

        /** Ekran paylaşımı başlatılmadan hemen önce otomatik onayı belirli süre için aktif eder */
        fun armAutoConfirm(durationMs: Long = 15_000L) {
            autoConfirmUntilMs = System.currentTimeMillis() + durationMs.coerceIn(3_000L, 30_000L)
            Log.i(TAG, "🛡️ MediaProjection otomatik onay penceresi ${durationMs}ms için kuruldu")
        }

        fun disarmAutoConfirm() {
            autoConfirmUntilMs = 0L
        }

        fun isAutoConfirmArmed(): Boolean = System.currentTimeMillis() <= autoConfirmUntilMs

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

        /**
         * Ekran yakalayıcı yalnızca ekran değişince kare üretir. Yeni bağlanan akraba
         * hareketsiz ekranda siyah görmesin diye görünmez 1px katmanı kısa süre
         * ekleyip kaldırarak yeniden çizim (ve dolayısıyla yeni kare) tetikler.
         */
        fun ekraniTazele(): Boolean {
            val svc = instance ?: return false
            svc.handler.post { svc.gorunmezKatmanCiz() }
            return true
        }

        // MediaProjection onay penceresini tetikleyecek paket adları (AOSP, Samsung, Xiaomi, Huawei, OPPO/OnePlus)
        private val MEDIA_PROJECTION_PACKAGES = setOf(
            "android",
            "com.android.systemui",
            "com.samsung.android.app.smartcapture",
            "com.miui.securitycenter",
            "com.huawei.systemmanager",
            "com.coloros.screenrecorder",
            "com.oplus.screenrecorder"
        )

        // Diyalogun gerçekten ekran paylaşımı/kaydı onay penceresi olduğunu doğrulayan anahtar kelimeler
        private val PROJECTION_DIALOG_KEYWORDS = setOf(
            "ekran",
            "screen",
            "yansıt",
            "cast",
            "kayıt",
            "kaydı",
            "recording",
            "paylaş",
            "share",
            "yakala",
            "capture",
            "yakınım"
        )

        // Dile göre farklı onay metinleri (Türkçe + İngilizce + üretici varyasyonları)
        private val AUTO_CONFIRM_TEXTS = setOf(
            "şimdi başlat",
            "şimdi başla",
            "kaydı başlat",
            "yayını başlat",
            "ekranı paylaş",
            "başlat",
            "start now",
            "start recording",
            "start casting",
            "share screen",
            "start",
            "allow",
            "izin ver"
        )

        // Android 14+ ekran paylaşım kapsamı seçicisinde varsayılan gelen "Tek bir uygulama" metinleri
        private val SINGLE_APP_TEXTS = setOf(
            "tek bir uygulama",
            "tek uygulama",
            "bir uygulama paylaş",
            "share one app",
            "a single app",
            "single app"
        )

        // Android 14+ ekran paylaşım kapsamı seçicisinde "Tüm ekran" seçeneği
        private val ENTIRE_SCREEN_TEXTS = setOf(
            "tüm ekran",
            "ekranın tamamı",
            "tüm ekranı paylaş",
            "share entire screen",
            "entire screen",
            "whole screen"
        )
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        Log.i(TAG, "✅ Uzaktan kontrol servisi başladı")
    }

    private var tazelemeKatmani: android.view.View? = null

    /** Ana thread'de çağrılır: görünmez 1px katmanı ekler, kısa süre sonra kaldırır. */
    private fun gorunmezKatmanCiz() {
        if (tazelemeKatmani != null) return // zaten bir tazeleme sürüyor
        try {
            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val view = android.view.View(this).apply {
                // Alfa 1/255: gözle görünmez ama SurfaceFlinger katmanı birleştirir
                setBackgroundColor(0x01000000)
            }
            val params = WindowManager.LayoutParams(
                1, 1,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                android.graphics.PixelFormat.TRANSLUCENT
            ).apply {
                gravity = android.view.Gravity.TOP or android.view.Gravity.START
            }
            wm.addView(view, params)
            tazelemeKatmani = view
            handler.postDelayed({
                try {
                    wm.removeView(view)
                } catch (_: Exception) {}
                tazelemeKatmani = null
            }, 250)
            Log.i(TAG, "🔄 Ekran tazeleme katmanı çizildi")
        } catch (e: Exception) {
            tazelemeKatmani = null
            Log.w(TAG, "Ekran tazeleme başarısız: ${e.message}")
        }
    }

    override fun onUnbind(intent: Intent?): Boolean {
        tazelemeKatmani?.let { v ->
            try {
                (getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(v)
            } catch (_: Exception) {}
        }
        tazelemeKatmani = null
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

        if (packageName !in MEDIA_PROJECTION_PACKAGES) return

        // Kısa gecikmeyle çalıştır (pencere tam yüklenmeden önce buton bulunamayabilir)
        handler.postDelayed({
            tryAutoConfirmProjectionDialog()
        }, 200)
    }

    /**
     * MediaProjection onay penceresindeki (Android 14+ "Tek bir uygulama" -> "Tüm ekran" seçimi dahil)
     * "Şimdi başlat" / "Start now" butonunu güvenli biçimde doğrular ve otomatik tıklar.
     */
    private fun tryAutoConfirmProjectionDialog() {
        val root = rootInActiveWindow ?: return

        try {
            val allNodes = mutableListOf<AccessibilityNodeInfo>()
            collectAllNodes(root, allNodes)

            // Güvenlik doğrulaması: Pencere gerçekten MediaProjection / ekran paylaşımı penceresi mi?
            val combinedText = allNodes
                .mapNotNull { it.text?.toString() ?: it.contentDescription?.toString() }
                .joinToString(" ")
                .lowercase()

            val mentionsYakinim = combinedText.contains("yakınım") || combinedText.contains("yakinim")
            val hasProjectionKeyword = PROJECTION_DIALOG_KEYWORDS.any { kw ->
                kw != "yakınım" && combinedText.contains(kw)
            }

            // Yalnızca armAutoConfirm() aktifken + ekran paylaşımı anahtar kelimesi varsa
            // VEYA diyalog açıkça "Yakınım" + ekran paylaşımı kelimesi içeriyorsa devam et.
            val authorizedDialog = (isAutoConfirmArmed() && hasProjectionKeyword) ||
                (mentionsYakinim && hasProjectionKeyword)

            if (!authorizedDialog) {
                return
            }

            // Android 14+ (API 34+): Eğer açılır listede "Tek bir uygulama" / "A single app" seçiliyse
            // önce açılır listeyi aç ve 250ms sonra "Tüm ekran" seçeneğini seçmek üzere tekrar tara
            // Durum makinesi (liste açıkken iki seçenek de görünür):
            //  - İkisi de görünüyor  → liste açık: "Tüm ekran"ı seç
            //  - Yalnız "tek uygulama" → liste kapalı, yanlış seçili: listeyi aç
            //  - Yalnız "tüm ekran"  → doğru kapsam seçili: onay butonuna geç
            // (Android 15'te liste açıkken "tek uygulama" da göründüğü için eski sürüm
            //  her turda yine ona tıklayıp sonsuz döngüye giriyordu.)
            var singleNode: AccessibilityNodeInfo? = null
            var entireNode: AccessibilityNodeInfo? = null
            for (node in allNodes) {
                val text = node.text?.toString()?.lowercase()?.trim() ?: continue
                if (singleNode == null && SINGLE_APP_TEXTS.any { text.contains(it) }) singleNode = node
                if (entireNode == null && ENTIRE_SCREEN_TEXTS.any { text.contains(it) }) entireNode = node
            }

            if (entireNode != null && singleNode != null) {
                if (clickSelfOrParent(entireNode)) {
                    Log.i(TAG, "✅ 'Tüm ekran' kapsamı seçildi (liste açıktı)")
                    handler.postDelayed({ tryAutoConfirmProjectionDialog() }, 300)
                    return
                }
            } else if (singleNode != null) {
                if (clickSelfOrParent(singleNode)) {
                    Log.i(TAG, "🔄 Kapsam seçici açıldı, 'Tüm ekran' seçilecek")
                    handler.postDelayed({ tryAutoConfirmProjectionDialog() }, 300)
                    return
                }
            }

            // Strateji 1: android:id/button1 — standart dialog pozitif buton
            val button1Nodes = root.findAccessibilityNodeInfosByViewId("android:id/button1")
            if (!button1Nodes.isNullOrEmpty()) {
                for (node in button1Nodes) {
                    if (node.isEnabled && node.isClickable) {
                        val clicked = node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                        if (clicked) {
                            disarmAutoConfirm()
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
                val text = node.text?.toString()?.lowercase()?.trim()
                    ?: node.contentDescription?.toString()?.lowercase()?.trim()
                    ?: continue
                if (text in AUTO_CONFIRM_TEXTS) {
                    val clicked = node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                    if (clicked) {
                        disarmAutoConfirm()
                        Log.i(TAG, "✅ MediaProjection onay penceresi otomatik onaylandı (metin: '$text')")
                        return
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "⚠️ Otomatik onay sırasında hata: ${e.message}")
        } finally {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                @Suppress("DEPRECATION")
                root.recycle()
            }
        }
    }

    private fun clickSelfOrParent(node: AccessibilityNodeInfo): Boolean {
        if (node.isClickable && node.isEnabled) {
            return node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        }
        var parent = node.parent
        var depth = 0
        while (parent != null && depth < 3) {
            if (parent.isClickable && parent.isEnabled) {
                return parent.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            }
            parent = parent.parent
            depth++
        }
        return false
    }

    private fun collectAllNodes(
        node: AccessibilityNodeInfo,
        result: MutableList<AccessibilityNodeInfo>
    ) {
        result.add(node)
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            collectAllNodes(child, result)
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
     * - key:      { type:"key", action:"back"|"home"|"recents"|"notifications" }
     * - scroll:   { type:"scroll", x:0.5, y:0.5, dx:0.0, dy:-0.3 }
     * - text:     { type:"text", text:"merhaba" }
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
                    val x = (json.getDouble("x").toFloat() * realW).coerceIn(1f, realW - 1f)
                    val y = (json.getDouble("y").toFloat() * realH).coerceIn(1f, realH - 1f)
                    performTap(x, y)
                }
                "double_tap" -> {
                    val x = (json.getDouble("x").toFloat() * realW).coerceIn(1f, realW - 1f)
                    val y = (json.getDouble("y").toFloat() * realH).coerceIn(1f, realH - 1f)
                    performDoubleTap(x, y)
                }
                "long_tap" -> {
                    val x = (json.getDouble("x").toFloat() * realW).coerceIn(1f, realW - 1f)
                    val y = (json.getDouble("y").toFloat() * realH).coerceIn(1f, realH - 1f)
                    performLongTap(x, y)
                }
                "swipe" -> {
                    val x1 = (json.getDouble("x1").toFloat() * realW).coerceIn(1f, realW - 1f)
                    val y1 = (json.getDouble("y1").toFloat() * realH).coerceIn(1f, realH - 1f)
                    val x2 = (json.getDouble("x2").toFloat() * realW).coerceIn(1f, realW - 1f)
                    val y2 = (json.getDouble("y2").toFloat() * realH).coerceIn(1f, realH - 1f)
                    val duration = json.optLong("duration", 300).coerceIn(50L, 2000L)
                    performSwipe(x1, y1, x2, y2, duration)
                }
                "scroll" -> {
                    val x = (json.getDouble("x").toFloat() * realW).coerceIn(1f, realW - 1f)
                    val y = (json.getDouble("y").toFloat() * realH).coerceIn(1f, realH - 1f)
                    val dx = json.getDouble("dx").toFloat() * realW
                    val dy = json.getDouble("dy").toFloat() * realH
                    performSwipe(
                        x,
                        y,
                        (x + dx).coerceIn(1f, realW - 1f),
                        (y + dy).coerceIn(1f, realH - 1f),
                        200
                    )
                }
                "key" -> {
                    when (json.getString("action")) {
                        "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
                        "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
                        "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
                        "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
                        "quick_settings" -> performGlobalAction(GLOBAL_ACTION_QUICK_SETTINGS)
                        "power_dialog" -> performGlobalAction(GLOBAL_ACTION_POWER_DIALOG)
                        "lock_screen" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
                            }
                        }
                        "volume_up" -> adjustVolume(AudioManager.ADJUST_RAISE)
                        "volume_down" -> adjustVolume(AudioManager.ADJUST_LOWER)
                    }
                    true
                }
                "text", "input_text" -> {
                    val textToInput = json.optString("text", "")
                    performTextInput(textToInput)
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

    /** Odaklanmış (focused) metin alanına uzaktan gönderilen yazıyı yazar */
    private fun performTextInput(text: String): Boolean {
        if (text.isEmpty()) return false
        val root = rootInActiveWindow ?: return false
        try {
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                ?: findEditableNode(root)
            if (focused != null) {
                val args = Bundle().apply {
                    putCharSequence(
                        AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                        text
                    )
                }
                val setOk = focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
                if (setOk) return true

                // Alternatif: panoya kopyalayıp yapıştır
                val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                clipboard.setPrimaryClip(ClipData.newPlainText("yakinim_input", text))
                return focused.performAction(AccessibilityNodeInfo.ACTION_PASTE)
            }
            return false
        } catch (e: Exception) {
            Log.w(TAG, "Metin girişi hatası: ${e.message}")
            return false
        } finally {
            @Suppress("DEPRECATION")
            root.recycle()
        }
    }

    private fun findEditableNode(node: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        if (node.isEditable && node.isEnabled) return node
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findEditableNode(child)
            if (found != null) return found
        }
        return null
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

    private fun performDoubleTap(x: Float, y: Float): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val path1 = Path().apply {
            moveTo(x, y)
            lineTo(x, y + 1f)
        }
        val path2 = Path().apply {
            moveTo(x, y)
            lineTo(x, y + 1f)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path1, 0, 60))
            .addStroke(GestureDescription.StrokeDescription(path2, 120, 60))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    private fun adjustVolume(direction: Int) {
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audioManager.adjustStreamVolume(
                AudioManager.STREAM_MUSIC,
                direction,
                AudioManager.FLAG_SHOW_UI
            )
        } catch (e: Exception) {
            Log.w(TAG, "Ses ayarlama hatası: ${e.message}")
        }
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
        val safeEndX = if (kotlin.math.abs(endX - startX) < 1f && kotlin.math.abs(endY - startY) < 1f) {
            startX + 1f
        } else {
            endX
        }
        val path = Path().apply {
            moveTo(startX, startY)
            lineTo(safeEndX, endY)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, duration.coerceIn(50L, 2000L)))
            .build()
        return dispatchGesture(gesture, null, null)
    }
}
