# 📱 Yakınım

**Yakınım**, yaşlı bireylerin (Host / Yaşlı Modu) Android telefonlarına, önceden yetkilendirilmiş aile bireylerinin (Client / Yakın Modu) daha sonra tekrar kod veya ekran onayı gerektirmeden (**Zero-Friction Reconnect**) uzaktan bağlanarak ekranı canlı görmesini ve dokunma/kaydırma/klavye komutlarıyla telefonu tam kontrol etmesini sağlayan Flutter tabanlı bir uzaktan destek platformudur.

## 🎯 Temel Özellikler

- **Tek Seferlik Eşleştirme ve Kurulum:** 6 haneli çift yönlü eşleşme kodu ile `pairings/{elderId}/{relativeId}` altında kalıcı güven ilişkisi (`trustedToken`) kurulur. Yaşlı cihazında `AccessibilityService`, `SYSTEM_ALERT_WINDOW`, `IGNORE_BATTERY_OPTIMIZATIONS` ve kalıcı koruma servisi kurulum sihirbazı ile bir kez etkinleştirilir.
- **Onaysız / Tek Tıkla Bağlantı (Zero-Friction Reconnect):** İlk eşleşme sonrası yakın, kendi uygulamasından yaşlının profiline tıkladığında yaşlının tekrar kod vermesine veya onay basmasına gerek kalmadan WebRTC ekran akışı ve uzaktan kontrol başlar.
- **Düşük Gecikmeli WebRTC + Tam Uzaktan Kontrol:**
  - `flutter_webrtc` ile P2P ekran akışı (`SD` 480x864 @ 300kbps / `HD` 720x1280 @ 800kbps), canlı `ping/pong` RTT (`ms`) ölçümü, oturum (`sessionId`) doğrulaması ve kopmalarda ICE Restart + otomatik yeniden bağlanma.
  - `RTCDataChannel` + Android `AccessibilityService` (`RemoteControlService.kt`) ile normalize koordinatlarla `tap`, `double_tap`, `long_tap`, `swipe`, 4 yönlü hızlı `scroll`, `text` (uzaktan klavye) ve sistem tuşları (`back`, `home`, `recents`, `notifications`, `quick_settings`, `volume_up`, `volume_down`, `lock_screen`).
- **Arka Plan Dayanıklılığı & Şeffaflık:** `"Yakınım Koruma Aktif"` kalıcı Foreground Service (`ScreenCaptureService.kt`), cihaz açılışında otomatik başlatma (`BootReceiver.kt`), canlı pil/çevrimiçi telemetrisi, bağlantı geçmişi (Audit Log) ve yaşlı ekranında anlık **"Durdur"** güvenlik butonu.
- **Çoklu Eşleştirme:** Bir yaşlı birden fazla yakınla eşleşebilir ve yetkilerini yönetebilir; bir yakın birden fazla yaşlı profilini (Anne, Baba vb.) ekleyip tek ekrandan yönetebilir.

## 🏗️ Teknoloji Yığını

| Katman | Teknoloji |
| :--- | :--- |
| **Uygulama & State** | Flutter (Dart), `flutter_riverpod` |
| **Signaling & Telemetri** | Firebase Realtime Database (`europe-west1`), `database.rules.json`, FCM |
| **Medya & Kontrol** | WebRTC (`flutter_webrtc`) — Video Track + `RTCDataChannel` |
| **Android Native (Kotlin)** | `AccessibilityService`, `MediaProjection`, `ForegroundService`, `BootReceiver` |
| **Yerel Depolama** | `shared_preferences` |

## 🚀 Geliştirici Kurulumu

```bash
cd Yakinim
flutter pub get

# Statik analiz ve testler
flutter analyze
flutter test

# Android debug APK derleme
flutter build apk --debug
```

> ⚠️ `android/app/google-services.json` ve `ios/Runner/GoogleService-Info.plist` dosyaları güvenlik nedeniyle repoya dahil edilmez; Firebase Console'dan indirip ilgili dizinlere yerleştirmeniz gerekir. Firebase Realtime Database güvenlik kuralları için `database.rules.json` dosyasını Firebase Console'a yükleyin.
