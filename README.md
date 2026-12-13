# 📱 Yakınım

Aile içi uzaktan telefon desteği. **Dedenin Android telefonu (Yaşlı modu)**, akrabanın
**tarayıcıdan (Web — iPhone Safari/Chrome) veya Android'den (Akraba modu)** canlı
izlenir ve dokunma/kaydırma/klavye komutlarıyla kontrol edilir.

Bu sürüm genel bir ürün değil; sabit bir aile (1 yaşlı Android cihaz + 1 akraba) için
sağlamlaştırılmıştır.

## Mimari (kısa)

Her şey Firebase **Spark (ücretsiz) planında** çalışır: Cloud Functions ve FCM yoktur.

| Parça | Ne yapar |
| :--- | :--- |
| Firebase Anonymous Auth | Her cihaza kalıcı bir `uid` verir |
| RTDB `aileler/{kod}` | Tek aile odası: `uyeler`, `roller`, `davet`, `yasli`, `akraba`, `istek`, `webrtc`, `gecmis` |
| `database.rules.json` | Odayı yalnızca üyeleri okuyup yazabilir; her rolde tek kişi, oda dolunca kod işe yaramaz |
| Android `ScreenCaptureService` | Kalıcı "Koruma Aktif" servisi; `aileler/{kod}/istek` düğümünü **native** dinler. Akraba "Bağlan"a basınca uygulamayı (kapalı olsa bile) öne getirir, ekran paylaşımı otomatik başlar |
| `ayarlar/turn` (RTDB) | TURN bilgisi; yalnızca bir aileye üye cihazlar okuyabilir |
| WebRTC | Ekran görüntüsü (video) + kontrol komutları (DataChannel) |

## 1. Firebase Console ayarları (bir kez)

1. **Authentication → Sign-in method → Anonymous**: Etkinleştir.
2. **Realtime Database** açık olmalı (europe-west1). Plan: Spark yeterli.
3. **TURN bilgisi (ücretsiz Metered hesabı)**: metered.ca'da ücretsiz hesap aç, bir TURN
   kimlik bilgisi (username + credential) oluştur. Sonra Firebase Console → Realtime Database →
   kök düğümün yanındaki **⋮ → JSON İçe Aktar** ile aşağıdakini `ayarlar` altına ekle
   (ya da `ayarlar` düğümü oluşturup `turn` alt düğümünü elle gir). Metered panelindeki
   sunucu adresini (`global.relay.metered.ca` yerine size verileni) kullanın:

```json
{
  "turn": {
    "username": "METERED_KULLANICI_ADI",
    "credential": "METERED_SIFRE",
    "urls": [
      "turn:global.relay.metered.ca:80",
      "turn:global.relay.metered.ca:80?transport=tcp",
      "turn:global.relay.metered.ca:443",
      "turns:global.relay.metered.ca:443?transport=tcp"
    ]
  }
}
```

> TURN girilmezse uygulama yine çalışır (STUN); ancak farklı ağlarda (dedenin mobil
> verisi ↔ senin Wi‑Fi'n) görüntü gelmeme ihtimali artar. Bilgiler yalnızca aile
> üyesi cihazlara okunabilir; Console'dan değiştirdiğinde en geç 30 dk içinde etkili olur.

## 2. Kuralları yayınla

```bash
npm install -g firebase-tools
firebase login
```

```bash
firebase deploy --only database
```

## 3. Akraba tarafı (Web) — iPhone için

```bash
flutter build web --release
firebase deploy --only hosting
```

Sonra iPhone'da `https://yakinim-2d372.web.app` adresini **Safari** ile aç ve
**Paylaş → Ana Ekrana Ekle** yap. Uygulamayı hep ana ekrandaki simgeden aç.

> Önemli: Safari, 7 gün ziyaret edilmeyen sitelerin verisini silebilir; ana ekrana
> eklenen uygulama bu kuraldan etkilenmez. Veri silinirse uygulama giriş ekranını
> gösterir; bu durumda yeniden eşleştirme gerekir (aşağıya bak).

## 4. Yaşlı tarafı (Android)

```bash
flutter build apk --release
```

APK'yı dedenin telefonuna kur, uygulamayı aç ve **Yaşlı** rolünü seç. Kurulum
sihirbazındaki tüm adımları tamamla:

- **Erişilebilirlik → Yakınım Uzaktan Yardım**: açık (uzaktan dokunma için)
- **Diğer uygulamaların üzerinde göster**: izin ver (kapalıyken uyandırma için şart)
- **Pil optimizasyonu**: kapalı / kısıtlanmamış
- **Bildirim izni**: ver ("Koruma Aktif" bildirimi hep görünür kalmalı; kapatma)
- Uygulamayı **son uygulamalardan kaydırıp kapatma** (kapatılırsa bazı üreticiler servisi de
  durdurur; Xiaomi/Samsung/Huawei için aşağıdaki "Otomatik başlatma" ayarı şart)
- Samsung ise: *Ayarlar → Pil → Arka plan kullanım sınırları → Uyku moduna alınmayan uygulamalar* → Yakınım ekle.
- Xiaomi/Redmi ise ayrıca: *Ayarlar → Uygulamalar → Yakınım → Diğer izinler →
  "Arka planda çalışırken açılır pencereler"* ve *Otomatik başlatma* açık.

## 5. Eşleştirme (bir kez)

1. Akraba (web) uygulamasında **Akraba** rolünü seç, ismini yaz, kodu boş bırak → 6 haneli kod çıkar.
2. Dedenin telefonunda **Yaşlı** rolünü seç, ismini yaz ve bu kodu gir.
3. Kod 30 dakika geçerlidir; kod ekranda göründüğü sürece kendini yeniler.
4. Oda dolduktan sonra kodu bilen başka biri bağlanamaz.

**Yeniden eşleştirme:** Taraflardan biri uygulamada "Çıkış Yap" yaparsa yeri boşalır ve
karşı tarafın ekranındaki kodla tekrar katılabilir. Bir cihaz çıkış yapmadan silinip
yeniden kurulduysa, yaşlı tarafında "Çıkış Yap" → yeni kayıt ile yeni bir kod oluşturup
akraba tarafında "Yeni Yaşlı Ekle" ile bu kodu girin.

## Geliştirici

```bash
flutter pub get
flutter analyze
flutter test
```

> Eski veri modelinden (pairings/, kullanicilar/) kalan kurulumlar ilk açılışta
> otomatik olarak giriş ekranına döner; bir kez yeniden eşleştirme gerekir.
