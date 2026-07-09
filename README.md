📱 Yakınım
Yakınım, yaşlı ve engelli bireylerin dijital dünyada kaybolmadan yardım alabilmesini sağlayan bir mobil uygulamadır. Tek bir butona basarak yakınlarını çağırabilir, yakınları ise uzaktan ekranı görerek veya kontrol ederek yardım edebilir.

🎯 Ne İşe Yarar?
Düşünün: Yaşlı bir aile üyeniz telefonda bir uygulamayı kullanamıyor, bir formu dolduramıyor ya da bir ayarı bulamıyor. Normalde ya yanına gitmek ya da telefonda uzun uzun anlatmak gerekiyor.
Yakınım ile:

Yaşlı kişi tek bir butona basar
Yakını anında haberdar olur
Yakını, yaşlının ekranını canlı olarak görür
Ekranda lazer işaretçi ile "şu butona bas" diyebilir
Android cihazlarda ise tamamen uzaktan kontrol edebilir


👥 Kimler İçin?
KullanıcıRolüYaşlı / İhtiyaç sahibiTek butonla yardım çağırırAkraba / BakıcıEkranı görür, yönlendirir veya kontrol eder

📲 Nasıl Çalışır?
İlk Kurulum (Bir Kerelik)

Akraba uygulamayı kurar, "Yardım Edeceğim" seçer, ismini girer
Uygulama 6 haneli bir eşleşme kodu üretir
Akraba bu kodu yaşlıya verir
Yaşlı uygulamayı kurar, "Yardıma İhtiyacım Var" seçer, kodu girer
İki cihaz eşleşir — bir daha kod girmek gerekmez

Günlük Kullanım
Yaşlı butona basar
       ↓
Akraba haberdar olur
       ↓
Akraba "Ekranı Gör" der
       ↓
Yaşlının ekranı canlı görünür
       ↓
Akraba lazerle yönlendirir veya kontrol eder
       ↓
Sorun çözülür, akraba "Tamam" der

🖥️ Ekranlar
Yaşlı Ekranı

Koyu arka plan, büyük yazılar
Ortada dev kırmızı buton: "NADİR'İ ÇAĞIR"
Butona basınca renk değişir: "BEKLİYORUM..."
Başka hiçbir karmaşıklık yok

Akraba Ekranı

"Merhaba, [İsim]" karşılama
Yaşlı bağlı değilse: "Bağlı yakınınız yok" uyarısı
Yaşlı bağlıysa: Durum kartı (yeşil = güvende, kırmızı = yardım bekliyor)
"Ekranı Gör" butonu → canlı ekran paylaşımı başlar
Sorun çözülünce "Sıfırla" butonu


🔧 Teknik Altyapı
TeknolojiKullanım AmacıFlutteriOS ve Android için tek kod tabanıFirebase Realtime DBAnlık çağrı durumuCobrowse.ioEkran paylaşımı + lazer + uzaktan kontrolRiverpodUygulama state yönetimiSharedPreferencesCihazda oturum saklamaFCMPush bildirim (yakında)

🗺️ Yapılacaklar (Yol Haritası)
✅ Tamamlananlar

 Temel uygulama yapısı
 Firebase bağlantısı
 Giriş ekranı — rol seçimi ve eşleşme kodu
 Yaşlı ekranı tasarımı
 Akraba ekranı tasarımı
 Cobrowse iOS native entegrasyonu
 Ekran paylaşımı ve lazer işaretçi
 Dinamik isim gösterimi

Devam Edenler

 Firebase çağrı sistemini eşleşme koduna bağla (birden fazla aile desteği)
 Android Cobrowse tam uzaktan kontrol (AccessibilityService)
 Push bildirim — Apple Developer hesabı alınınca (FCM)

Gelecek Özellikler

 Çoklu akraba desteği (birden fazla kişiye çağrı)
 Çağrı geçmişi
 Sesli / görüntülü arama
 Konum paylaşımı
 App Store / Play Store yayını


🔒 Gizlilik ve Güvenlik
Ekran paylaşımı hassas bir özelliktir. Bu nedenle:

Bağlantı yalnızca yaşlının onayladığı kişiyle kurulur
Eşleşme kodu bir kez girilir, sonra otomatik bağlantı yapılmaz
Firebase yapılandırma dosyaları Git'e yüklenmez
Cobrowse bağlantısı şifrelidir
İleride: oturum başlamadan önce yaşlıya bildirim gösterilecek


💰 Maliyet
DönemMaliyetGeliştirme ve testÜcretsizYayın sonrası~$70-80/ay + $99/yıl Apple
1
🚀 Kurulum (Geliştiriciler İçin)
bash# Repoyu klonla
git clone https://github.com/kaanunsay/Yakinim.git
cd Yakinim

# Bağımlılıkları yükle
flutter pub get

# iOS için
cd ios && pod install && cd ..

# Çalıştır
flutter run

⚠️ GoogleService-Info.plist (iOS) ve google-services.json (Android) dosyaları güvenlik nedeniyle repoya dahil edilmemiştir. Firebase Console'dan indirip ilgili klasörlere eklemeniz gerekir.


📬 İletişim
Geliştirici: Kaan Unsay
GitHub: @kaanunsay