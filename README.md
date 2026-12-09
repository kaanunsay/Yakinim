# 📱 Yakınım

Aile içi uzaktan telefon desteği. **Dedenin Android telefonu (Yaşlı modu)**, akrabanın
**tarayıcıdan (Web — iPhone Safari/Chrome) veya Android'den (Akraba modu)** canlı
izlenir ve dokunma/kaydırma/klavye komutlarıyla kontrol edilir.

Bu sürüm genel bir ürün değil; sabit bir aile (1 yaşlı Android cihaz + 1 akraba) için
sağlamlaştırılmıştır.

## Mimari (kısa)

| Parça | Ne yapar |
| :--- | :--- |
| Firebase Anonymous Auth | Her cihaza kalıcı bir `uid` verir |
| RTDB `aileler/{kod}` | Tek aile odası: `uyeler`, `roller`, `davet`, `yasli`, `akraba`, `istek`, `webrtc`, `gecmis` |
| `database.rules.json` | Odayı yalnızca üyeleri okuyup yazabilir; her rolde tek kişi, oda dolunca kod işe yaramaz |
| Cloud Function `yasliyiUyandir` | Akraba "Bağlan"a basınca yaşlıya yüksek öncelikli FCM `wake_up` gönderir |
| Android `WakeUpReceiver` | Uygulama kapalı olsa bile uygulamayı öne getirir; ekran paylaşımı otomatik başlar |
| Cloud Function `turnSunuculari` | Oda üyelerine Cloudflare TURN bilgisi verir (mobil veri ↔ Wi‑Fi bağlantısı için) |
| WebRTC | Ekran görüntüsü (video) + kontrol komutları (DataChannel) |

## 1. Firebase Console ayarları (bir kez)

1. **Authentication → Sign-in method → Anonymous**: Etkinleştir.
2. Projeyi **Blaze** planına geçir (Cloud Functions için gerekli; bu kullanımda maliyet pratikte sıfır).
3. **Cloudflare TURN** (ücretsiz katman yeterli): Cloudflare Dashboard → Realtime → TURN Server
   → yeni anahtar oluştur. `Turn Token ID` ve `API Token` değerlerini not et.

## 2. Sunucu tarafını yayınla

```bash
npm install -g firebase-tools
firebase login
```

```bash
cd functions && npm install && cd ..
```

```bash
firebase functions:secrets:set CF_TURN_KEY_ID
```

```bash
firebase functions:secrets:set CF_TURN_API_TOKEN
```

```bash
firebase deploy --only database,functions
```

> TURN yapılandırılmazsa uygulama yine çalışır (yalnızca STUN); ancak farklı ağlarda
> görüntü gelmeme ihtimali artar.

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
- **Bildirim izni**: ver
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
