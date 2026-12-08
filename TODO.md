# TODO — Yakınım Geliştirme ve Doğrulama Listesi

## Proje Özeti ve Mimari Analiz
**Yakınım**, yaşlı bireylerin (Host / Yaşlı Modu) mobil cihazlarına, önceden yetkilendirilmiş aile bireylerinin (Client / Yakın Modu) tekrar kod veya ekran onayı gerektirmeden (`Zero-Friction Reconnect`) uzaktan bağlanıp ekranı canlı görmesini (`MediaProjection` + `flutter_webrtc`) ve dokunma/kaydırma/klavye komutlarıyla telefonu tam kontrol etmesini (`AccessibilityService` + `RTCDataChannel`) sağlayan Flutter (Riverpod + Firebase Realtime Database) tabanlı bir sistemdir.

### Tamamlanmış Temel Altyapı
- [x] Firebase Realtime Database `pairings/{elderId}/{relativeId}` kalıcı güven ilişkisi (`trustedToken`) ve `database.rules.json` güvenlik kuralları
- [x] Android `RemoteControlService.kt` (`AccessibilityService`) üzerinden normalize koordinatlarla `tap`, `double_tap`, `long_tap`, `swipe`, `scroll`, `key`, `text` simülasyonu ve `MediaProjection` onay penceresini otomatik onaylama
- [x] Android `ScreenCaptureService.kt` ("Yakınım Koruma Aktif" kalıcı Foreground Service) ve `BootReceiver.kt` (cihaz açılışında otomatik koruma başlatma)
- [x] Yaşlı ekranında tek seferlik Kurulum Sihirbazı (`AccessibilityService`, `SYSTEM_ALERT_WINDOW`, `IGNORE_BATTERY_OPTIMIZATIONS`, `Koruma Servisi`)
- [x] WebRTC `SD / HD` görüntü kalitesi seçimi, `ping / pong` RTT gecikme ölçümü ve çoklu yaşlı/yakın eşleştirme desteği

---

## Sırayla Yapılacak Yeni Geliştirme Maddeleri

- [x] **Madde 1: MediaProjection Token Önbellekleme (Gerçek Zero-Friction İzin Yönetimi)**
  - `MainActivity.kt` ve `RemoteControlService.kt` içinde ilk kez alınan `MediaProjection` izin sonucunu ve otomatik onaylama durumunu iyileştir; `RemoteControlService.kt` içinde farklı Android üreticilerinin (Samsung One UI, Xiaomi MIUI/HyperOS, Huawei EMUI, Pixel) "Ekran kaydı/paylaşımı başlatılsın mı?" ve "Tek bir uygulama / Tüm ekran" seçim pencerelerini otomatik seçip onaylayan gelişmiş düğüm tarayıcısını (`tryAutoConfirmProjectionDialog`) güçlendir.
  - Doğrulama: `flutter analyze` ve `flutter test`.

- [x] **Madde 2: WebRTC ICE Restart & Bağlantı Kopmalarında Otomatik Kurtarma (Auto-Recovery)**
  - `webrtc_service.dart` içinde P2P bağlantısı `RTCPeerConnectionStateDisconnected` veya `RTCPeerConnectionStateFailed` durumuna düştüğünde oturumu hemen sonlandırmak yerine kısa süreli yeniden bağlanma (auto-reconnect / signaling yenileme) mekanizması ekle ve bağlantı sağlığını izle.
  - Doğrulama: `flutter analyze` ve `flutter test`.

- [x] **Madde 3: Uzaktan Kontrol Ekranında (Yakın Modu) Hızlı Kaydırma Tuşları & Yaşlı Cihaz Bilgisi**
  - `remote_control_screen.dart` içine ekran üzerinde manuel sürüklemeye ek olarak tek dokunuşla sayfayı yukarı/aşağı/sağa/sola kaydıran (`scroll`) hızlı yön butonları ve üst barda bağlanılan yaşlının ismini + pil seviyesini gösteren bilgi rozeti ekle.
  - Doğrulama: `flutter analyze` ve `flutter test`.

- [x] **Madde 4: Yaşlı ve Yakın Ekranları İçin Kapsamlı Widget & Birim Testleri (`flutter test`)**
  - `test/yakinim_unit_test.dart` içine hızlı kaydırma (`scroll`) komut formatı, `YasliAnaSayfa` ve `AkrabaAnaSayfa` Riverpod provider state testleri ile model sınır durumu (edge-case) testlerini ekle.
  - Doğrulama: `flutter analyze`, `flutter test` ve `flutter build apk --debug`.

- [x] **Madde 5: Gerçek Cihaz Sağlamlaştırma (SessionId, HD Bitrate, Güvenli Otomatik Onay, ICE Restart & RTDB Birleştirme)**
  - `FirebaseService.database` (`europe-west1`) tüm servislerde tek noktadan kullanıldı; `eslesmeKoduKayitliMi` tam JSON liste doğrulamasına çekildi; `database.rules.json` içinde `istek` için `trustedToken` kuralı sıkılaştırıldı.
  - `RemoteControlService.kt` içinde MediaProjection otomatik onayına zaman sınırlı `armAutoConfirm` + ekran paylaşımı diyalog anahtar kelime doğrulaması + Android 14+ `"Tek bir uygulama"` → `"Tüm ekran"` açılır menü akışı eklendi; `MainActivity.kt` içine arka plandan öne getirme (`bringToFront`) ve `EXTRA_WAKE_UP` desteği eklendi.
  - `webrtc_service.dart` içinde bayat offer yarışını önleyen `sessionId` doğrulaması (`offerGecerliMi`), HD answer bitrate düzeltmesi (800 kbps), stream kalite değişikliğinde otomatik yenileme ve istemci/sunucu ICE Restart + otomatik kurtarma eklendi.
  - `remote_control_screen.dart` üst barına canlı yaşlı ismi + pil rozeti, araç çubuğuna 4 yönlü hızlı kaydırma (`Yukarı/Aşağı/Sola/Sağa`), gerçek `KontrolModu.kaydirma` davranışı ve `akraba_ana_sayfa.dart` içine bağlantı geçmişi eklendi.
  - Doğrulama: `flutter analyze`, `flutter test` ve `flutter build apk --debug`.
