# Yakınım — Proje Teknik Spesifikasyonu ve Mimari Kuralları

## 1. Proje Özeti
**Yakınım**, yaşlı bireylerin (Host / Yaşlı Modu) mobil cihazlarına, önceden yetkilendirilmiş aile bireylerinin (Client / Yakın Modu) uzaktan bağlanarak ekranı görmesini ve cihaza dokunma/kaydırma komutları göndererek telefonu tam kontrol etmesini sağlayan Flutter tabanlı bir uzaktan erişim ve destek uygulamasıdır.

## 2. Temel Kullanıcı Akışı (Zero-Friction Reconnect)
1. **İlk Eşleştirme (Tek Seferlik):**
   - Yaşlı cihazında üretilen benzersiz eşleştirme kodu veya QR kod ile Yakın cihazı eşleşir.
   - Firebase Realtime Database üzerinde `pairings/{elderId}/{relativeId}` altında kalıcı güven ilişkisi (trusted token) oluşturulur.
   - Yaşlı cihazında gerekli tüm Android sistem izinleri (`AccessibilityService`, `MediaProjection`, `SYSTEM_ALERT_WINDOW`, `IGNORE_BATTERY_OPTIMIZATIONS`) kurulum sihirbazı ile bir kez alınır.
2. **Sonraki Bağlantılar (Onaysız / Tek Tıkla Bağlantı):**
   - İlk eşleşme tamamlandıktan sonra Yakın, kendi uygulamasından yaşlının profiline tıkladığında **yaşlının tekrar kod söylemesine veya ekranda onay vermesine gerek kalmadan** bağlantı başlar.
   - Firebase Realtime Database üzerinden yaşlı cihazındaki arka plan servisine (Foreground Service + FCM Wake-up) bağlantı sinyali gönderilir.
   - Yaşlı cihazı otomatik olarak WebRTC oturumunu başlatır, ekran görüntüsünü (MediaProjection) aktarır ve gelen dokunma koordinatlarını (AccessibilityService `dispatchGesture`) uygular.

## 3. Teknoloji Yığını ve Mimari Standartlar
- **Framework:** Flutter (Dart), State Management: **Riverpod**
- **Signaling & Auth:** Firebase Authentication + Firebase Realtime Database
- **Medya & Kontrol Aktarımı:** WebRTC (`flutter_webrtc`) — Video track üzerinden ekran akışı, DataChannel üzerinden düşük gecikmeli dokunma/jest koordinatları (`tap`, `swipe`, `back`, `home`).
- **Native Android Katmanı (Kotlin):**
  - `AccessibilityService`: Gelen X/Y normalize koordinatlarını ekran çözünürlüğüne oranlayıp `GestureDescription` ile fiziksel dokunuş olarak simüle eder.
  - `ForegroundService`: Uygulama kapalıyken bile bağlantıyı dinler; kalıcı bildirim gösterir ("Yakınım Koruma Aktif").
  - `MediaProjection`: Android 14+ uyumlu ekran yakalama yöneticisi.

## 4. Kodlama Kuralları (Ajan İçin Zorunlu)
- Mevcut klasör yapısını ve Riverpod provider mimarisini bozma.
- Android `AndroidManifest.xml` ve Kotlin native tarafında yapılan her değişiklikte `flutter build apk --debug` çalıştırarak derleme hatası olmadığını doğrula.
- Güvenlik: Eşleşmemiş hiçbir `uid` signaling odasına veya DataChannel'a yazma/okuma yapamamalı (Firebase Security Rules uyumlu veri modeli kullan).
