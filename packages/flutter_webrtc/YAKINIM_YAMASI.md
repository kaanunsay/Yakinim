# flutter_webrtc 1.5.2 — Yakınım yaması

Bu klasör pub.dev'deki `flutter_webrtc` 1.5.2 paketinin kopyasıdır (`example/`
hariç). Ana `pubspec.yaml` içinde `dependency_overrides` ile buradan kullanılır.
Daha önce yama yalnızca `~/.pub-cache` içindeydi ve `flutter pub cache repair`
veya başka bir makinede derleme ile sessizce kayboluyordu.

## Değişiklik (tek dosya)

`android/src/main/java/com/cloudwebrtc/webrtc/GetUserMediaImpl.java`,
`getDisplayMedia` → ekran yakalayıcı oluşturulduktan sonra:

1. Android 14+ (API 34) üzerinde, yakalama başlamadan önce uygulamanın
   `ScreenCaptureService`'ini `mode=projection` ile foreground olarak başlatır.
   Android 14, MediaProjection için `FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION`
   tipinde çalışan bir servis ister. İzin sonucu flutter_webrtc'nin kendi
   Fragment'ına geldiği için bunu uygulama kodundan (MainActivity) yapmak mümkün değil.
2. Servis sınıf adı `MainActivity`'nin Kotlin paketinden türetilir
   (`<paket>.ScreenCaptureService`).
3. `startCapture` ana thread'de 500 ms geciktirilir; servis foreground olmadan
   yakalama başlarsa SecurityException oluşur.

## Paketi güncellerken

Yeni sürümü buraya kopyala, yukarıdaki değişikliği `YAKINIM YAMASI`
yorumunu arayarak yeniden uygula, emülatörde (API 34) ekran paylaşımını test et.
Upstream bu sorunu çözerse yama ve `dependency_overrides` kaldırılabilir.
