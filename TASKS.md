# TASKS — Yakınım Geliştirme ve Tamamlama Planı

## Mevcut Codebase Analizi (Nerede Kalındı?)
Mevcut kod tabanı incelendiğinde aşağıdaki durum tespit edilmiştir:
1. **Kimlik Doğrulama & Eşleştirme (`auth_service.dart`, `firebase_service.dart`, `kullanici_model.dart`):**
   - Şu anki yapıda `firebase_auth` kullanılmamakta, rastgele `yasli_timestamp` / `akraba_timestamp` ID'leri üretilmektedir.
   - PRD'de belirtilen `pairings/{elderId}/{relativeId}` altında kalıcı güven ilişkisi (`trustedToken`), yaşlı ve yakın profillerinin eşleşmesi ve Firebase Security Rules uyumlu veri modeli (`database.rules.json`) eksiktir.
2. **Android Native Katmanı (`AndroidManifest.xml`, `MainActivity.kt`, `RemoteControlService.kt`, `ScreenCaptureService.kt`):**
   - `RemoteControlService.kt` içinde `AccessibilityService` ile `tap`, `long_tap`, `swipe`, `scroll`, `key` (`back`, `home`, `recents`, `notifications`) ve MediaProjection dialog otomatik onaylama (`tryAutoConfirmProjectionDialog`) mevcuttur; ancak metin yazma (`text` / klavye girdisi) desteği ve durum bildirimi iyileştirmeleri eksiktir.
   - `AndroidManifest.xml` içinde PRD'de zorunlu kılınan `SYSTEM_ALERT_WINDOW`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, `FOREGROUND_SERVICE_SPECIAL_USE` / arka plan koruma servisi izinleri ve yapılandırmaları eksiktir.
   - `ScreenCaptureService.kt` sadece ekran paylaşımı anında çalışmaktadır; uygulama arka plandayken bile bağlantıyı canlı tutan **"Yakınım Koruma Aktif"** kalıcı bildirimli Foreground Service ve `MainActivity.kt` üzerinden pil optimizasyonu (`IGNORE_BATTERY_OPTIMIZATIONS`) ile üstte gösterim (`SYSTEM_ALERT_WINDOW`) izin kontrol/isteme köprüleri (`MethodChannel`) eksiktir.
3. **WebRTC Signaling, MediaProjection & DataChannel (`webrtc_service.dart`):**
   - WebRTC P2P ekran paylaşımı ve DataChannel üzerinden komut gönderimi temel düzeyde kodlanmıştır; ancak `trustedToken` / `relativeId` doğrulaması, bağlantı koptuğunda otomatik yeniden bağlanma (Zero-Friction Reconnect), yerel Foreground Koruma Servisi tetiklemesi ve klavye metin gönderimi entegrasyonu eksiktir.
4. **Riverpod UI Katmanı (`yasli_ana_sayfa.dart`, `akraba_ana_sayfa.dart`, `remote_control_screen.dart`):**
   - **Yaşlı Ekranı:** Sadece `AccessibilityService` kontrolü vardır; PRD'de istenen **Kurulum Sihirbazı (Permission Setup Wizard)** (`AccessibilityService`, `SYSTEM_ALERT_WINDOW`, `IGNORE_BATTERY_OPTIMIZATIONS`, `MediaProjection` ve Kalıcı Koruma Servisi durumu) eksiktir. Ayrıca yaşlı cihazının kendi eşleştirme bilgisini/kodunu göstermesi ve eşleşen yakınları yönetmesi iyileştirilmelidir.
   - **Yakın (Akraba) Ekranı:** Eşleşen yaşlı profillerinin listelenmesi, tek tıkla onaysız doğrudan bağlantı (`Zero-Friction Reconnect`) ve yeni yaşlı/yakın eşleştirme akışı Riverpod provider mimarisi korunarak güçlendirilmelidir.
   - **Uzaktan Kontrol Ekranı (`RemoteControlScreen`):** `KontrolModu.klavye` enum'da tanımlanmış ancak UI ve işlev olarak bağlanmamıştır. Bağlantı durumu, gecikme/kalite göstergeleri ve klavye metin gönderimi tamamlanmalıdır.

---

## Adım Adım Görev Listesi (Sırayla Kodlanacak Modüller)

- [x] **Modül 1: Firebase Trusted Pairing & Güvenlik Katmanı**
  - `app_constants.dart`, `kullanici_model.dart`, `auth_service.dart` ve `firebase_service.dart` dosyalarını PRD'deki `pairings/{elderId}/{relativeId}` kalıcı güven ilişkisi (`trustedToken`) mimarisine uyumlu hale getir (mevcut `kullanicilar/$kod` yapısıyla geriye dönük uyumluluğu koruyarak).
  - Hem Yaşlı cihazda üretilen kodla Yakın'ın eşleşmesini hem de Yakın'ın ürettiği kodla Yaşlı'nın eşleşmesini (çift yönlü Zero-Friction İlk Eşleştirme) destekle.
  - Proje dizinine Firebase Security Rules uyumlu `database.rules.json` dosyasını ekle (eşleşmemiş hiçbir `uid` / `trustedToken` signaling odasına veya komut kanalına erişemesin).
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

- [x] **Modül 2: Android Native Katmanı (Foreground Service, AccessibilityService & İzin Köprüleri)**
  - `AndroidManifest.xml` dosyasına `SYSTEM_ALERT_WINDOW`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` ve Foreground Service izinlerini ekle.
  - `ScreenCaptureService.kt` servisini **"Yakınım Koruma Aktif"** kalıcı bildirimiyle arka planda bağlantıyı dinleyen ve Android 14+ `mediaProjection` destekleyen yapıya kavuştur.
  - `RemoteControlService.kt` içinde normalize X/Y koordinatlarından `GestureDescription` simülasyonunu güçlendir, `input_text` (uzaktan klavye metin girişi) desteğini ekle ve MediaProjection "Şimdi başlat" otomatik onaylayıcısını iyileştir.
  - `MainActivity.kt` içine `isOverlayPermissionGranted`, `requestOverlayPermission`, `isBatteryOptimizationIgnored`, `requestIgnoreBatteryOptimization`, `startProtectionService` MethodChannel metotlarını ekle.
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

- [x] **Modül 3: WebRTC Signaling, MediaProjection & Zero-Friction DataChannel Bağlantısı**
  - `webrtc_service.dart` içinde Native izin ve servis kontrol metotlarını (`overlayIzniAktifMi`, `pilOptimizasyonuDevreDisiMi`, `korumaServisiBaslat` vb.) dışa aç.
  - Bağlantı isteği (`istekleriniDinlemeBaslat`) geldiğinde `trustedToken` kontrolü yap, Foreground Service'i garantiye al ve yaşlı onayı gerektirmeden WebRTC oturumunu başlat.
  - DataChannel üzerinden `tap`, `long_tap`, `swipe`, `scroll`, `key` (`back`, `home`, `recents`, `notifications`) ve `text` komutlarının düşük gecikmeli iletimini ve otomatik yeniden bağlanma (reconnect) dayanıklılığını tamamla.
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

- [x] **Modül 4: Riverpod UI Katmanı (Kurulum Sihirbazı, Tek Tıkla Bağlantı & Tam Uzaktan Kontrol)**
  - `yasli_ana_sayfa.dart`: Yaşlı cihazı için tek seferlik **Kurulum Sihirbazı (İzin Kartları)** (`AccessibilityService`, `SYSTEM_ALERT_WINDOW`, `IGNORE_BATTERY_OPTIMIZATIONS`, `Koruma Servisi Aktif`) ve Yaşlı Eşleştirme Kodu / Eşleşen Yakınlar ekranını Riverpod provider yapısını bozmadan entegre et.
  - `giris_ekrani.dart` & `akraba_ana_sayfa.dart`: İlk eşleştirme akışını ve Yakın ekranında eşleşmiş yaşlı profillerine **Tek Tıkla Onaysız Bağlantı (Zero-Friction Reconnect)** kartlarını tamamla.
  - `remote_control_screen.dart`: Eksik olan `KontrolModu.klavye` (uzaktan metin gönderme) aracını, hızlı kaydırma/dokunma geri bildirimlerini ve bağlantı durum göstergelerini tamamla.
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

---

## İleri Faz: Otonom Sürekli Geliştirme & Sağlamlaştırma (Faz 5 - Faz 9)

- [x] **Modül 5: Cihaz Yeniden Başlatma Dayanıklılığı (BootReceiver) & Canlı Cihaz Telemetrisi (Pil / Çevrimiçi Durum)**
  - Android cihaz yeniden başladığında (`BOOT_COMPLETED`) "Yakınım Koruma Aktif" servisini otomatik başlatan `BootReceiver.kt` bileşenini ve `AndroidManifest.xml` kaydını ekle.
  - `MainActivity.kt` içine pil yüzdesi ve şarj durumunu okuyan `getDeviceStatus` metodunu ekle.
  - `firebase_service.dart` içinde yaşlı cihazının çevrimiçi durumunu (`onDisconnect`), son görülme zamanını ve pil seviyesini gerçek zamanlı yayınlayan heartbeat mekanizmasını kur; Yakın (Akraba) ana ekranında yaşlının çevrimiçi ve pil durumunu canlı göster.
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

- [x] **Modül 6: Gelişmiş Uzaktan Kontrol Yetenekleri (Ses Kontrolü, Hızlı Ayarlar, Çift Dokunma, Görüntü Kalitesi & Otomatik Reconnect)**
  - `RemoteControlService.kt` içine `double_tap`, `quick_settings` (`GLOBAL_ACTION_QUICK_SETTINGS`), `power_dialog` (`GLOBAL_ACTION_POWER_DIALOG`), `lock_screen` (`GLOBAL_ACTION_LOCK_SCREEN`) ve `AudioManager` ile uzaktan ses açma/kısma (`volume_up`, `volume_down`) komutlarını ekle.
  - `webrtc_service.dart` ve `remote_control_screen.dart` içinde P2P bağlantı kopmalarında otomatik yeniden bağlanma (auto-reconnect), video kalite seçimi (Akıcı / HD) ve gelişmiş kontrol araç çubuğunu entegre et.
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

- [x] **Modül 7: Çoklu Yaşlı Profili Yönetimi & Bağlantı Geçmişi (Audit Log)**
  - Yakın (Akraba) uygulamasında birden fazla yaşlı profilini (örn. Anne, Baba, Dede) ekleyip aralarında geçiş yapabilme ve her birine tek tıkla bağlanabilme özelliğini ekle.
  - Bağlantı geçmişini (hangi yakın ne zaman bağlandı, oturum süresi) Firebase üzerinde kaydet ve hem Yaşlı hem Yakın ekranında şeffaf biçimde göster.
  - Doğrulama: `flutter analyze` ve `flutter build apk --debug`.

- [x] **Modül 8: Kapsamlı Birim ve Widget Test Paketi (`flutter test`)**
  - Model serileştirme (`KullaniciModel`, `TrustedPairingModel`), SDP bitrate optimizasyonu, koordinat normalizasyonu ve Riverpod UI akışları için kapsamlı otomatik testler (`test/`) yaz ve `flutter test` ile doğrula.
  - Doğrulama: `flutter test`, `flutter analyze` ve `flutter build apk --debug`.

---

## Faz 9 - Faz 12: `/goal` Kapsamlı Tamamlama, Hata Kontrolleri, UI İyileştirmeleri ve Testler

- [x] **Modül 9: Çoklu Yaşlı Profili Yönetimi (Yakın Ekranı) & Eşleşen Yakınları Yönetme/Silme (Yaşlı Ekranı)**
  - `auth_service.dart` ve `firebase_service.dart` içinde Yakın'ın birden fazla yaşlı kodunu (`prefEslesmeKodlari`) saklamasını, aktif yaşlı profilini değiştirmesini (`aktifYasliKoduSec`), yeni yaşlı eklemesini ve Yaşlı'nın da dilediği bir yakının yetkisini kaldırmasını (`yasliAkrabaSil`) sağla.
  - `akraba_ana_sayfa.dart` içinde birden fazla bağlı yaşlı varsa üstte hızlı profil seçici (Chip listesi) ve "+ Yeni Yaşlı Ekle" diyalogu ile bağlantı geçmişi (Audit Log) görüntülemesini ekle.
  - `yasli_ana_sayfa.dart` içinde eşleşen yakınların yanına güvenli yetki kaldırma (silme) onayı ve kod kopyalama/paylaşma butonları ekle.
  - Doğrulama: `flutter analyze` ve `flutter test`.

- [x] **Modül 10: WebRTC Görüntü Kalitesi Seçimi (SD / HD), Canlı Ping/Gecikme (RTT) Ölçümü ve Otomatik Reconnect**
  - `webrtc_service.dart` içinde `VideoKalitesi` (`akici` 480x864 @ 300kbps, `hd` 720x1280 @ 800kbps) desteği, DataChannel üzerinden `ping`/`pong` mesajlaşması ile gerçek zamanlı gecikme (`pingMsStream`) ölçümü ve P2P kopmalarında otomatik yeniden bağlanma mekanizması ekle.
  - `remote_control_screen.dart` üst barında canlı `ms` gecikme göstergesi, `SD / HD` kalite değiştirme butonu, tam ekran modu ve gelişmiş bağlantı hata/yeniden deneme kontrolleri ekle.
  - Doğrulama: `flutter analyze` ve `flutter test`.

- [x] **Modül 11: FCM Arka Plan Wake-up İyileştirmesi & Yaşlı Cihazında Canlı Destek Durum Göstergesi**
  - `notification_service.dart` içinde arka planda (`onArkaplanMesaj`) gelen `wake_up` / `baglan` sinyallerinde yerel bildirim ve koruma servisi tetiklemesini güçlendir.
  - `yasli_ana_sayfa.dart` içinde şu an aktif bir WebRTC ekran paylaşımı oturumu varsa belirgin bir **"Şu Anda Uzaktan Destek Veriliyor"** canlı kartı ve yaşlının istediği an oturumu tek dokunuşla sonlandırabilmesini sağlayan **"Paylaşımı Durdur"** güvenlik butonu ekle.
  - Doğrulama: `flutter analyze` ve `flutter test`.

- [x] **Modül 12: Genişletilmiş Birim & Widget Testleri (`flutter test`) ve Son APK Doğrulaması**
  - `test/yakinim_unit_test.dart` dosyasına koordinat normalizasyonu (letterbox/pillarbox hesaplaması), çoklu kod yönetimi (SharedPreferences mock), `VideoKalitesi` SDP optimizasyonu, ping/pong mesaj doğrulaması ve `GirisEkrani` widget testlerini ekle.
  - Doğrulama: `flutter test`, `flutter analyze` ve `flutter build apk --debug`.


