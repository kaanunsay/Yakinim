import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yakinim/core/constants/app_constants.dart';
import 'package:yakinim/core/models/kullanici_model.dart';
import 'package:yakinim/core/services/auth_service.dart';
import 'package:yakinim/core/services/firebase_service.dart';
import 'package:yakinim/core/services/webrtc_service.dart';
import 'package:yakinim/core/utils/guvenli.dart';
import 'package:yakinim/features/akraba/screens/akraba_ana_sayfa.dart';
import 'package:yakinim/features/auth/screens/giris_ekrani.dart';
import 'package:yakinim/features/yasli/screens/yasli_ana_sayfa.dart';

void main() {
  group('Yakınım — Modeller ve Yardımcı Birim Testleri', () {
    test('KullaniciModel toMap ve fromMap serileştirmesi doğru çalışır', () {
      final model = KullaniciModel(
        id: 'yasli_1001',
        isim: 'Ayşe Teyze',
        rol: 'yasli',
        eslesmeKodu: '654321',
        trustedToken: 'token_abc_1234567890',
        pilSeviyesi: 84,
        sarjOluyor: true,
        cevrimici: true,
        sonGorulme: 1700000000000,
      );

      final map = model.toMap();
      final geriYuklenen = KullaniciModel.fromMap(map);

      expect(geriYuklenen.id, 'yasli_1001');
      expect(geriYuklenen.isim, 'Ayşe Teyze');
      expect(geriYuklenen.rol, 'yasli');
      expect(geriYuklenen.eslesmeKodu, '654321');
      expect(geriYuklenen.trustedToken, 'token_abc_1234567890');
      expect(geriYuklenen.pilSeviyesi, 84);
      expect(geriYuklenen.sarjOluyor, true);
      expect(geriYuklenen.cevrimici, true);
      expect(geriYuklenen.sonGorulme, 1700000000000);
    });

    test('KullaniciModel eksik/boş alanlarda güvenli varsayılanlarla parse edilir', () {
      final parsed = KullaniciModel.fromMap({
        'pilSeviyesi': 42.0,
        'sarjOluyor': false,
      });

      expect(parsed.id, '');
      expect(parsed.isim, '');
      expect(parsed.rol, '');
      expect(parsed.eslesmeKodu, '');
      expect(parsed.trustedToken, isNull);
      expect(parsed.pilSeviyesi, 42);
      expect(parsed.sarjOluyor, false);
      expect(parsed.cevrimici, false);
      expect(parsed.sonGorulme, isNull);
    });

    test('IslemKilidi çift dokunmada işlemi yalnızca bir kez çalıştırır', () async {
      final kilit = IslemKilidi(bekleme: const Duration(milliseconds: 50));
      var sayac = 0;
      Future<void> islem() async {
        sayac++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final sonuclar = await Future.wait([
        kilit.calistir(islem),
        kilit.calistir(islem),
        kilit.calistir(islem),
      ]);
      expect(sayac, 1);
      expect(sonuclar.where((s) => s).length, 1);

      // Bekleme süresi dolmadan gelen çağrı da yok sayılır
      expect(await kilit.calistir(islem), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(await kilit.calistir(islem), isTrue);
      expect(sayac, 2);
    });

    test('Guvenli.dene hata ve zaman aşımında varsayılan döner', () async {
      expect(
        await Guvenli.dene<int>('test', () async => throw Exception('x'),
            varsayilan: 7),
        7,
      );
      expect(
        await Guvenli.dene<int>(
          'test',
          () => Future<int>.delayed(const Duration(seconds: 1), () => 1),
          varsayilan: 9,
          zamanAsimi: const Duration(milliseconds: 10),
        ),
        9,
      );
    });

    test('BaglantiGecmisiModel serileştirmesi ve varsayılanları doğru çalışır', () {
      final log = BaglantiGecmisiModel(
        relativeName: 'Kaan',
        pairingCode: '123456',
        timestamp: 1715000000000,
      );

      final parsed = BaglantiGecmisiModel.fromMap(log.toMap());
      expect(parsed.relativeName, 'Kaan');
      expect(parsed.pairingCode, '123456');
      expect(parsed.timestamp, 1715000000000);

      final fallback = BaglantiGecmisiModel.fromMap({});
      expect(fallback.relativeName, 'Yakınınız');
      expect(fallback.pairingCode, '');
    });

    test('AuthService kodUret 6 haneli sayısal kod üretir', () {
      for (var i = 0; i < 50; i++) {
        final kod = AuthService.kodUret();
        expect(kod.length, 6);
        expect(int.tryParse(kod), isNotNull);
      }
    });

    test('FirebaseService.eslesmeKoduKayitliMi tam liste eşleşmesi yapar (kısmi eşleşmeyi reddeder)', () {
      const jsonKodlar = '["123456","789012"]';

      expect(
        FirebaseService.eslesmeKoduKayitliMi(
          eslesmeKodu: '123456',
          kayitliKodlarJson: jsonKodlar,
          tekKod: null,
        ),
        isTrue,
      );
      expect(
        FirebaseService.eslesmeKoduKayitliMi(
          eslesmeKodu: '2345',
          kayitliKodlarJson: jsonKodlar,
          tekKod: null,
        ),
        isFalse,
      );
      expect(
        FirebaseService.eslesmeKoduKayitliMi(
          eslesmeKodu: '999999',
          kayitliKodlarJson: jsonKodlar,
          tekKod: '999999',
        ),
        isTrue,
      );
    });
  });

  group('Yakınım — WebRTC Signaling, Koordinat & Kontrol Birim Testleri', () {
    test('WebRtcService.sdpBitrateSindir SD ve HD bitrate sınırlarını doğru ekler', () {
      const ornekSdp = 'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'c=IN IP4 0.0.0.0\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
          'c=IN IP4 0.0.0.0\r\n'
          'a=rtpmap:96 VP8/90000';

      final sdSonuc = WebRtcService.sdpBitrateSindir(ornekSdp, 300);
      expect(sdSonuc.contains('b=AS:300'), isTrue);
      expect(sdSonuc.contains('b=TIAS:300000'), isTrue);

      final hdSonuc = WebRtcService.sdpBitrateSindir(ornekSdp, 800);
      expect(hdSonuc.contains('b=AS:800'), isTrue);
      expect(hdSonuc.contains('b=TIAS:800000'), isTrue);
    });

    test('WebRtcService.offerGecerliMi bayat offerları sessionId ile reddeder', () {
      final tazeRoot = {
        'sessionId': 'sess_100',
        'zaman': 1700000010000,
        'offer': {'type': 'offer', 'sdp': 'v=0...'},
      };

      expect(
        WebRtcService.offerGecerliMi(tazeRoot, beklenenSessionId: 'sess_100'),
        isTrue,
      );
      expect(
        WebRtcService.offerGecerliMi(tazeRoot, beklenenSessionId: 'sess_200'),
        isFalse,
      );
      expect(
        WebRtcService.offerGecerliMi({'offer': null}, beklenenSessionId: 'sess_100'),
        isFalse,
      );

      // Geriye dönük uyumluluk: sessionId yoksa zaman damgası 30 sn içinde ise kabul edilir
      final eskiFormatTaze = {
        'zaman': 1700000000000,
        'offer': {'type': 'offer', 'sdp': 'v=0...'},
      };
      expect(
        WebRtcService.offerGecerliMi(
          eskiFormatTaze,
          beklenenSessionId: 'sess_300',
          simdiMs: 1700000005000,
        ),
        isTrue,
      );
      expect(
        WebRtcService.offerGecerliMi(
          eskiFormatTaze,
          beklenenSessionId: 'sess_300',
          simdiMs: 1700000090000,
        ),
        isFalse,
      );
    });

    test('WebRtcService.normalizeVideoCoordinate letterbox, pillarbox ve sıfır boyutu doğru oranlar', () {
      // Tam eşleşen oran (480x864 ekran ve 480x864 video) -> Tam orta nokta (0.5, 0.5)
      final merkez = WebRtcService.normalizeVideoCoordinate(
        localPosition: const Offset(240, 432),
        widgetSize: const Size(480, 864),
        videoWidth: 480,
        videoHeight: 864,
      );
      expect(merkez.dx, closeTo(0.5, 0.001));
      expect(merkez.dy, closeTo(0.5, 0.001));

      // Pillarbox (geniş widget: 1000x864, video: 480x864) -> Sol siyah boşluk 0.0'a sabitlenmeli
      final solKenar = WebRtcService.normalizeVideoCoordinate(
        localPosition: const Offset(10, 432),
        widgetSize: const Size(1000, 864),
        videoWidth: 480,
        videoHeight: 864,
      );
      expect(solKenar.dx, 0.0);
      expect(solKenar.dy, closeTo(0.5, 0.001));

      // Letterbox (uzun widget: 480x1200, video: 480x864) -> Üst siyah boşluk 0.0'a sabitlenmeli
      final ustKenar = WebRtcService.normalizeVideoCoordinate(
        localPosition: const Offset(240, 10),
        widgetSize: const Size(480, 1200),
        videoWidth: 480,
        videoHeight: 864,
      );
      expect(ustKenar.dx, closeTo(0.5, 0.001));
      expect(ustKenar.dy, 0.0);

      // Sıfır boyutlu widget -> güvenli merkez (0.5, 0.5)
      final sifir = WebRtcService.normalizeVideoCoordinate(
        localPosition: const Offset(10, 10),
        widgetSize: Size.zero,
        videoWidth: 480,
        videoHeight: 864,
      );
      expect(sifir, const Offset(0.5, 0.5));
    });

    test('WebRtcService.turnAyarlariniCoz RTDB verisini iceServers biçimine çevirir', () {
      final ok = WebRtcService.turnAyarlariniCoz({
        'username': 'kullanici',
        'credential': 'sifre',
        'urls': ['turn:global.relay.metered.ca:80', 'turns:global.relay.metered.ca:443?transport=tcp'],
      });
      expect(ok, isNotNull);
      expect(ok!.single['username'], 'kullanici');
      expect((ok.single['urls'] as List).length, 2);

      // RTDB, 0..n anahtarlı listeleri Map olarak da döndürebilir
      final map = WebRtcService.turnAyarlariniCoz({
        'username': 'u',
        'credential': 'c',
        'urls': {'0': 'turn:a:80', '1': 'stun:ignored:3478'},
      });
      expect((map!.single['urls'] as List), ['turn:a:80']);

      expect(WebRtcService.turnAyarlariniCoz(null), isNull);
      expect(WebRtcService.turnAyarlariniCoz({'username': 'u'}), isNull);
      expect(WebRtcService.turnAyarlariniCoz({'username': 'u', 'credential': 'c', 'urls': []}), isNull);
    });

    test('WebRtcService.hizliKaydirmaKomutuOlustur 4 yön ve sınırlandırmayı doğru üretir', () {
      final yukari = WebRtcService.hizliKaydirmaKomutuOlustur(dx: 0.0, dy: -0.35);
      expect(yukari['type'], 'scroll');
      expect(yukari['x'], 0.5);
      expect(yukari['y'], 0.5);
      expect(yukari['dx'], 0.0);
      expect(yukari['dy'], -0.35);
      expect(yukari['ts'], isA<int>());

      final sola = WebRtcService.hizliKaydirmaKomutuOlustur(dx: -0.35, dy: 0.0);
      expect(sola['dx'], -0.35);
      expect(sola['dy'], 0.0);

      final sinirli = WebRtcService.hizliKaydirmaKomutuOlustur(
        dx: 5.0,
        dy: -4.0,
        merkezX: 1.5,
        merkezY: -0.2,
      );
      expect(sinirli['dx'], 1.0);
      expect(sinirli['dy'], -1.0);
      expect(sinirli['x'], 1.0);
      expect(sinirli['y'], 0.0);
    });

    test('Çoklu eşleşme kodu ve aktif kod seçimi SharedPreferences ile doğru çalışır', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefKullaniciId: 'akraba_test',
        AppConstants.prefKullaniciRol: 'akraba',
        AppConstants.prefKullaniciIsim: 'Kaan',
        AppConstants.prefEslesmeKodu: '111111',
      });

      await AuthService.aktifEslesmeKodunuSec('222222');
      final kodlar = await AuthService.eslesmeKodlariniAl();
      expect(kodlar, containsAll(['111111', '222222']));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.prefEslesmeKodu), '222222');
    });

    test('girisKontrol eski veri modelinden kalan kaydı temizler (yeniden eşleştirme)', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefKullaniciId: 'yasli_eski',
        AppConstants.prefKullaniciRol: 'yasli',
        AppConstants.prefEslesmeKodu: '123456',
      });

      final kontrol = await AuthService.girisKontrol();
      expect(kontrol, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.prefKullaniciRol), isNull);
    });
  });

  group('Yakınım — Riverpod UI Widget Testleri', () {
    testWidgets('GirisEkrani rol seçim kartlarını ve form geçişini doğru gösterir', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: GirisEkrani(),
          ),
        ),
      );

      expect(find.text('Yakınım'), findsOneWidget);
      expect(find.text('Yardıma İhtiyacım Var'), findsOneWidget);
      expect(find.text('Yardım Edeceğim'), findsOneWidget);

      await tester.tap(find.text('Yardım Edeceğim'));
      await tester.pumpAndSettle();

      expect(find.text('Yardım Eden (Yakın Modu)'), findsOneWidget);
      expect(find.text('Devam Et'), findsOneWidget);
    });

    testWidgets('AkrabaAnaSayfa bağlı yaşlı varken profil, pil, çoklu seçici ve geçmişi gösterir', (tester) async {
      final yasli = KullaniciModel(
        id: 'yasli_1',
        isim: 'Ayşe Teyze',
        rol: 'yasli',
        eslesmeKodu: '111111',
        pilSeviyesi: 82,
        sarjOluyor: true,
        cevrimici: true,
      );
      final gecmis = [
        BaglantiGecmisiModel(
          relativeName: 'Kaan',
          pairingCode: '111111',
          timestamp: DateTime(2026, 5, 10, 14, 30).millisecondsSinceEpoch,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kullaniciIsmiProvider.overrideWith((ref) async => 'Kaan'),
            eslesmeKoduProvider.overrideWith((ref) async => '111111'),
            akrabaYasliKodlariProvider.overrideWith((ref) async => ['111111', '222222']),
            yasliVarMiProvider.overrideWith((ref) => Stream.value(true)),
            bagliYasliModelProvider.overrideWith((ref) => Stream.value(yasli)),
            akrabaBaglantiGecmisiProvider.overrideWith((ref) async => gecmis),
          ],
          child: const MaterialApp(
            home: AkrabaAnaSayfa(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kaan'), findsWidgets);
      expect(find.text('Cihaz: 111111'), findsOneWidget);
      expect(find.text('Cihaz: 222222'), findsOneWidget);
      expect(find.text('Ayşe Teyze Bağlı'), findsOneWidget);
      expect(find.text('%82'), findsOneWidget);
      expect(find.text('Ekranı Gör / Bağlan'), findsOneWidget);
      expect(find.text('Son Bağlantılar'), findsOneWidget);
    });

    testWidgets('AkrabaAnaSayfa bağlı yaşlı yokken eşleştirme ekranını gösterir', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kullaniciIsmiProvider.overrideWith((ref) async => 'Kaan'),
            eslesmeKoduProvider.overrideWith((ref) async => '654321'),
            akrabaYasliKodlariProvider.overrideWith((ref) async => ['654321']),
            yasliVarMiProvider.overrideWith((ref) => Stream.value(false)),
            bagliYasliModelProvider.overrideWith((ref) => Stream.value(null)),
            akrabaBaglantiGecmisiProvider.overrideWith((ref) async => []),
          ],
          child: const MaterialApp(
            home: AkrabaAnaSayfa(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bağlı yakınınız yok'), findsOneWidget);
      expect(find.text('654321'), findsOneWidget);
      expect(find.text('Kodu Paylaş'), findsOneWidget);
      expect(find.text('Eşleş'), findsOneWidget);
    });

    testWidgets('YasliAnaSayfa kurulum sihirbazı, koruma kartı ve bağlantı geçmişini gösterir', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final gecmis = [
        BaglantiGecmisiModel(
          relativeName: 'Kaan',
          pairingCode: '123456',
          timestamp: DateTime(2026, 5, 10, 15, 0).millisecondsSinceEpoch,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eslesmeKodlariListesiProvider.overrideWith((ref) async => []),
            akrabaIsimleriProvider.overrideWith((ref) async => ['Kaan']),
            akrabaHaritasiProvider.overrideWith((ref) async => {'123456': 'Kaan'}),
            baglantiGecmisiProvider.overrideWith((ref) async => gecmis),
          ],
          child: const MaterialApp(
            home: YasliAnaSayfa(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tek Seferlik Kurulum Sihirbazı'), findsOneWidget);
      expect(find.text('Bu cihaz korunmaktadır'), findsOneWidget);
      expect(find.text('Kaan'), findsWidgets);
      expect(find.text('Son Uzaktan Destek Bağlantıları'), findsOneWidget);
    });
  });
}
