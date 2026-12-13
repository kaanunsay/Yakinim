import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/kullanici_model.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/firebase_service.dart';
import '../../../core/services/webrtc_service.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/guvenli.dart';
import '../../auth/screens/giris_ekrani.dart';

// ─── Providers ─────────────────────────────────────────────────────────────────

/// Yaşlı cihazındaki tüm akraba kodları listesi (SharedPreferences'tan)
final eslesmeKodlariListesiProvider = FutureProvider<List<String>>((ref) {
  return AuthService.eslesmeKodlariniAl();
});

/// Akraba isimlerini Firebase'den çek (kodlar değişince yeniden çek)
final akrabaIsimleriProvider = FutureProvider<List<String>>((ref) async {
  final kodlar = await ref.watch(eslesmeKodlariListesiProvider.future);
  if (kodlar.isEmpty) return [];

  final isimler = <String>[];
  for (final kod in kodlar) {
    try {
      final snap = await FirebaseService.database
          .ref('${AppConstants.kullanicilarPath}/$kod/akraba/isim')
          .get();
      if (snap.exists && snap.value != null) {
        isimler.add(snap.value.toString());
      }
    } catch (_) {}
  }
  return isimler;
});

/// Kod -> Akraba İsmi eşlemesi (yetki kaldırma / yönetim için)
final akrabaHaritasiProvider =
    FutureProvider<Map<String, String>>((ref) async {
  final kodlar = await ref.watch(eslesmeKodlariListesiProvider.future);
  final harita = <String, String>{};
  for (final kod in kodlar) {
    try {
      final snap = await FirebaseService.database
          .ref('${AppConstants.kullanicilarPath}/$kod/akraba/isim')
          .get();
      if (snap.exists && snap.value != null) {
        harita[kod] = snap.value.toString();
      }
    } catch (_) {}
  }
  return harita;
});

/// Son bağlantı geçmişi (Audit Log)
final baglantiGecmisiProvider =
    FutureProvider<List<BaglantiGecmisiModel>>((ref) async {
  final kodlar = await ref.watch(eslesmeKodlariListesiProvider.future);
  if (kodlar.isEmpty) return [];
  return FirebaseService.baglantiGecmisiAl(kodlar);
});

/// Sabit aile kullanımında yaşlı cihazı tek akrabayla çalışır; bölüm gizlidir.
const bool _yeniAkrabaEkleGoster = false;

// ─── Ana Sayfa ─────────────────────────────────────────────────────────────────

class YasliAnaSayfa extends ConsumerStatefulWidget {
  const YasliAnaSayfa({super.key});

  @override
  ConsumerState<YasliAnaSayfa> createState() => _YasliAnaSayfaState();
}

class _YasliAnaSayfaState extends ConsumerState<YasliAnaSayfa>
    with WidgetsBindingObserver {
  bool _erisislebilirlikAktif = false;
  bool _overlayAktif = false;
  bool _pilOptimizasyonuDevreDisi = false;
  bool _korumaServisiAktif = false;
  WebRtcDurum _webrtcDurum = WebRtcService.durum;
  List<String> _akrabaKodlari = [];

  // "Yeni Akraba Ekle" UI
  final _yeniKodController = TextEditingController();
  bool _yeniAkrabaEkleniyor = false;
  String? _yeniAkrabaHata;
  Timer? _telemetriTimer;
  StreamSubscription<WebRtcDurum>? _durumSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Guvenli.arkaPlanda('bildirim izni', _bildirimIzniIste);
    Guvenli.arkaPlanda('yasli init', _akrabaKodlariniYukleVeDinle);
    _durumSub = WebRtcService.durumStream.listen((yeniDurum) {
      if (mounted) {
        setState(() => _webrtcDurum = yeniDurum);
      }
    });
    _telemetriTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => Guvenli.arkaPlanda('telemetri', _telemetriGonder),
    );
  }

  @override
  void dispose() {
    _durumSub?.cancel();
    _telemetriTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _yeniKodController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Öne gelince: izinleri, Firebase bağlantısını, dinleyicileri ve
      // ekrandaki bilgileri kullanıcıya hissettirmeden tazele.
      Guvenli.arkaPlanda('yasli resumed', _oneGelinceToparla);
    }
  }

  /// Android 13+: "Koruma Aktif" ve "Yakınınız bağlanıyor" bildirimleri için izin.
  Future<void> _bildirimIzniIste() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final durum = await Permission.notification.status;
    if (!durum.isGranted) await Permission.notification.request();
  }

  Future<void> _oneGelinceToparla() async {
    FirebaseService.database.goOnline();
    await _tumIzinleriKontrolEt();
    await _akrabaKodlariniYukleVeDinle();
    if (!mounted) return;
    ref.invalidate(akrabaIsimleriProvider);
    ref.invalidate(akrabaHaritasiProvider);
    ref.invalidate(baglantiGecmisiProvider);
  }

  Future<void> _tumIzinleriKontrolEt() async {
    final eris = await WebRtcService.erisislebilirlikAktifMi();
    final overlay = await WebRtcService.overlayIzniAktifMi();
    final pil = await WebRtcService.pilOptimizasyonuDevreDisiMi();
    final koruma = await WebRtcService.korumaServisiAktifMi();
    if (mounted) {
      setState(() {
        _erisislebilirlikAktif = eris;
        _overlayAktif = overlay;
        _pilOptimizasyonuDevreDisi = pil;
        _korumaServisiAktif = koruma;
      });
    }
  }

  Future<void> _akrabaKodlariniYukleVeDinle() async {
    final kodlar = await AuthService.eslesmeKodlariniAl();
    if (mounted) setState(() => _akrabaKodlari = kodlar);
    // Akraba bağlantı isteklerini arka planda pasif dinle + Foreground Servisini başlat
    await WebRtcService.istekleriniDinlemeBaslat(kodlar);
    // Çevrimiçi durumu Firebase bağlantısı her kurulduğunda otomatik yenilenir
    FirebaseService.yasliVarlikTakibiBaslat(kodlar);
    for (final kod in kodlar) {
      await AuthService.eksikseDavetiTazele(kod);
    }
    await _tumIzinleriKontrolEt();
    await _telemetriGonder();
  }

  Future<void> _telemetriGonder() async {
    if (_akrabaKodlari.isEmpty) return;
    final durum = await WebRtcService.cihazDurumuAl();
    final pil = (durum['batteryLevel'] is int)
        ? durum['batteryLevel'] as int
        : 100;
    final sarj = durum['isCharging'] == true;
    await FirebaseService.yasliTelemetriGuncelle(
      eslesmeKodlari: _akrabaKodlari,
      pilSeviyesi: pil,
      sarjOluyor: sarj,
    );
  }

  Future<void> _yeniAkrabaEkle() async {
    final kod = _yeniKodController.text.trim();
    if (kod.isEmpty) return;

    setState(() {
      _yeniAkrabaEkleniyor = true;
      _yeniAkrabaHata = null;
    });

    final basarili = await AuthService.yasliYeniAkrabaEkle(kod);

    if (!mounted) return;

    if (basarili) {
      _yeniKodController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Yeni akraba başarıyla eklendi!'),
          backgroundColor: Color(0xFF4CAF50),
        ),
      );
      ref.invalidate(eslesmeKodlariListesiProvider);
      ref.invalidate(akrabaIsimleriProvider);
      ref.invalidate(akrabaHaritasiProvider);
      await _akrabaKodlariniYukleVeDinle();
    } else {
      setState(() =>
          _yeniAkrabaHata = 'Kod bulunamadı. Akrabanızın kodunu kontrol edin.');
    }

    setState(() => _yeniAkrabaEkleniyor = false);
  }

  final _durdurKilidi = IslemKilidi(bekleme: const Duration(seconds: 2));

  Future<void> _aktifPaylasimiDurdur() async {
    await _durdurKilidi.calistir(_aktifPaylasimiDurdurIc);
  }

  Future<void> _aktifPaylasimiDurdurIc() async {
    HapticFeedback.heavyImpact();
    await Guvenli.dene<void>(
      'paylasimiDurdur',
      WebRtcService.paylasimiDurdur,
      varsayilan: null,
      zamanAsimi: const Duration(seconds: 20),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Canlı ekran paylaşımı durduruldu.'),
          backgroundColor: Color(0xFFE53935),
        ),
      );
    }
  }

  Future<void> _erisislebilirlikAc() async {
    await WebRtcService.erisislebilirlikAyarlariAc();
    await Future.delayed(const Duration(seconds: 2));
    await _tumIzinleriKontrolEt();
  }

  Future<void> _overlayIzniAc() async {
    await WebRtcService.overlayIzniIste();
    await Future.delayed(const Duration(seconds: 2));
    await _tumIzinleriKontrolEt();
  }

  Future<void> _pilOptimizasyonuAc() async {
    await WebRtcService.pilOptimizasyonuIzniIste();
    await Future.delayed(const Duration(seconds: 2));
    await _tumIzinleriKontrolEt();
  }

  Future<void> _korumaServisiEtkinlestir() async {
    await WebRtcService.korumaServisiBaslat();
    await _tumIzinleriKontrolEt();
  }

  Future<void> _cikisYap(BuildContext context) async {
    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF16213E),
        title: const Text('Çıkış Yap',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: const Text(
          'Çıkış yaparsanız tekrar kod girmeniz gerekebilir.',
          style: TextStyle(color: Color(0xFF888899), fontSize: 16),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('İptal',
                style: TextStyle(color: Color(0xFF888899))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Çıkış Yap',
                style: TextStyle(color: Color(0xFFE53935))),
          ),
        ],
      ),
    );

    if (onay == true) {
      await WebRtcService.ekranPaylasiminiTamamenDurdur();
      await FirebaseService.yasliVarlikTakibiDurdur();
      await AuthService.cikis();
      // Yerel veri silindi: önbellekteki eski kodlar yeni eşleşmede sorgulanmasın
      ref.invalidate(eslesmeKodlariListesiProvider);
      ref.invalidate(akrabaIsimleriProvider);
      ref.invalidate(akrabaHaritasiProvider);
      ref.invalidate(baglantiGecmisiProvider);
      if (context.mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const GirisEkrani()),
          (route) => false,
        );
      }
    }
  }

  bool get _tumIzinlerTamam =>
      _erisislebilirlikAktif &&
      _overlayAktif &&
      _pilOptimizasyonuDevreDisi &&
      _korumaServisiAktif;

  bool get _canliDestekAktif =>
      _webrtcDurum == WebRtcDurum.bagli ||
      _webrtcDurum == WebRtcDurum.ekranPaylasiliyor;

  @override
  Widget build(BuildContext context) {
    final akrabaIsimleriAsync = ref.watch(akrabaIsimleriProvider);
    final akrabaIsimleri = akrabaIsimleriAsync.valueOrNull ?? [];
    final akrabaHaritasiAsync = ref.watch(akrabaHaritasiProvider);
    final akrabaHaritasi = akrabaHaritasiAsync.valueOrNull ?? {};
    final gecmisAsync = ref.watch(baglantiGecmisiProvider);
    final gecmisListesi = gecmisAsync.valueOrNull ?? [];
    final birincilKod = _akrabaKodlari.isNotEmpty ? _akrabaKodlari.first : '';

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  const SizedBox(height: 56),

                  // ── Canlı Uzaktan Destek Uyarısı & Durdurma Butonu ────────
                  if (_canliDestekAktif) ...[
                    _CanliDestekAktifKarti(
                      onDurdur: _aktifPaylasimiDurdur,
                    ),
                    const SizedBox(height: 20),
                  ],

                  // ── PRD 2.1: Tek Seferlik Kurulum Sihirbazı (Sistem İzinleri) ──
                  if (!_tumIzinlerTamam) ...[
                    _KurulumSihirbaziKarti(
                      erisislebilirlikAktif: _erisislebilirlikAktif,
                      overlayAktif: _overlayAktif,
                      pilOptimizasyonuDevreDisi: _pilOptimizasyonuDevreDisi,
                      korumaServisiAktif: _korumaServisiAktif,
                      onErisislebilirlikAc: _erisislebilirlikAc,
                      onOverlayAc: _overlayIzniAc,
                      onPilAc: _pilOptimizasyonuAc,
                      onKorumaBaslat: _korumaServisiEtkinlestir,
                    ),
                    const SizedBox(height: 24),
                  ],

                  // ── Pasif Koruma Bilgi Bloku ─────────────────────────────
                  _KorumaBloku(
                    akrabaIsimleri: akrabaIsimleri,
                    akrabaHaritasi: akrabaHaritasi,
                    cihazKodu: birincilKod,
                    korumaAktif: _korumaServisiAktif,
                    // Sabit aile kullanımı: tek akraba, yetki kaldırma kapalı
                    onAkrabaSil: null,
                  ),

                  const SizedBox(height: 28),

                  // ── Yeni Akraba Ekle (sabit aile kullanımında gizli) ───────
                  if (_yeniAkrabaEkleGoster) _YeniAkrabaEkleBolumu(
                    controller: _yeniKodController,
                    ekleniyor: _yeniAkrabaEkleniyor,
                    hata: _yeniAkrabaHata,
                    akrabaKodlari: _akrabaKodlari,
                    onEkle: _yeniAkrabaEkle,
                  ),

                  if (gecmisListesi.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _BaglantiGecmisiBolumu(gecmis: gecmisListesi),
                  ],

                  const SizedBox(height: 32),
                ],
              ),
            ),

            // Çıkış butonu
            Positioned(
              top: 12,
              right: 12,
              child: IconButton(
                icon: const Icon(Icons.logout_rounded,
                    color: Color(0xFF444466), size: 28),
                tooltip: 'Çıkış Yap',
                onPressed: () => _cikisYap(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Canlı Uzaktan Destek Kartı ───────────────────────────────────────────────

class _CanliDestekAktifKarti extends StatelessWidget {
  final VoidCallback onDurdur;
  const _CanliDestekAktifKarti({required this.onDurdur});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF4CAF50).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFF4CAF50).withValues(alpha: 0.6),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.cast_connected_rounded,
              color: Color(0xFF4CAF50), size: 32),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Canlı Destek Aktif',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Yakınınız şu anda ekranınızı görüntülüyor ve size yardımcı oluyor.',
                  style: TextStyle(color: Color(0xFFBBDDCC), fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE53935),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: onDurdur,
            child: const Text(
              'Durdur',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Kurulum Sihirbazı Kartı (PRD 2.1) ─────────────────────────────────────────

class _KurulumSihirbaziKarti extends StatelessWidget {
  final bool erisislebilirlikAktif;
  final bool overlayAktif;
  final bool pilOptimizasyonuDevreDisi;
  final bool korumaServisiAktif;
  final VoidCallback onErisislebilirlikAc;
  final VoidCallback onOverlayAc;
  final VoidCallback onPilAc;
  final VoidCallback onKorumaBaslat;

  const _KurulumSihirbaziKarti({
    required this.erisislebilirlikAktif,
    required this.overlayAktif,
    required this.pilOptimizasyonuDevreDisi,
    required this.korumaServisiAktif,
    required this.onErisislebilirlikAc,
    required this.onOverlayAc,
    required this.onPilAc,
    required this.onKorumaBaslat,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: const Color(0xFFFF6F00).withValues(alpha: 0.45),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_fix_high_rounded,
                  color: Color(0xFFFF6F00), size: 24),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Tek Seferlik Kurulum Sihirbazı',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Yakınınızın onay gerektirmeden tek tıkla bağlanabilmesi için aşağıdaki izinleri bir kez etkinleştirin.',
            style: TextStyle(color: Color(0xFF8899BB), fontSize: 13),
          ),
          const SizedBox(height: 16),
          _IzinSatiri(
            baslik: 'Erişilebilirlik (Uzaktan Dokunma)',
            aciklama: 'AccessibilityService jest simülasyonu',
            aktif: erisislebilirlikAktif,
            onTap: onErisislebilirlikAc,
          ),
          const SizedBox(height: 10),
          _IzinSatiri(
            baslik: 'Üstte Gösterim İzni',
            aciklama: 'SYSTEM_ALERT_WINDOW arka plan başlatma',
            aktif: overlayAktif,
            onTap: onOverlayAc,
          ),
          const SizedBox(height: 10),
          _IzinSatiri(
            baslik: 'Pil Optimizasyonunu Yoksay',
            aciklama: 'Uygulama kapalıyken bağlantıyı korur',
            aktif: pilOptimizasyonuDevreDisi,
            onTap: onPilAc,
          ),
          const SizedBox(height: 10),
          _IzinSatiri(
            baslik: 'Yakınım Koruma Aktif Servisi',
            aciklama: 'Kalıcı arka plan dinleme servisi',
            aktif: korumaServisiAktif,
            onTap: onKorumaBaslat,
          ),
        ],
      ),
    );
  }
}

class _IzinSatiri extends StatelessWidget {
  final String baslik;
  final String aciklama;
  final bool aktif;
  final VoidCallback onTap;

  const _IzinSatiri({
    required this.baslik,
    required this.aciklama,
    required this.aktif,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final renk = aktif ? const Color(0xFF4CAF50) : const Color(0xFFFF6F00);
    return InkWell(
      onTap: aktif ? null : onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: renk.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: renk.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(
              aktif
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: renk,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    baslik,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    aciklama,
                    style: const TextStyle(
                      color: Color(0xFF8899BB),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (!aktif)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFF6F00),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'İzin Ver',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─── Pasif Koruma Bloku ────────────────────────────────────────────────────────

class _KorumaBloku extends StatelessWidget {
  final List<String> akrabaIsimleri;
  final Map<String, String> akrabaHaritasi;
  final String cihazKodu;
  final bool korumaAktif;
  final void Function(String kod, String isim)? onAkrabaSil;

  const _KorumaBloku({
    required this.akrabaIsimleri,
    required this.akrabaHaritasi,
    required this.cihazKodu,
    required this.korumaAktif,
    this.onAkrabaSil,
  });

  @override
  Widget build(BuildContext context) {
    final isimMetni = akrabaIsimleri.isEmpty
        ? null
        : akrabaIsimleri.join(' ve ');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(
            color: const Color(0xFF4A90D9).withValues(alpha: 0.3), width: 1.5),
      ),
      child: Column(
        children: [
          // Kalkan ikonu
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF4A90D9).withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.shield_rounded,
              color: Color(0xFF4A90D9),
              size: 64,
            ),
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: (korumaAktif
                      ? const Color(0xFF4CAF50)
                      : const Color(0xFF4A90D9))
                  .withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              korumaAktif ? '● Yakınım Koruma Aktif' : '● Koruma Hazır',
              style: TextStyle(
                color: korumaAktif
                    ? const Color(0xFF4CAF50)
                    : const Color(0xFF4A90D9),
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 16),

          const Text(
            'Bu cihaz korunmaktadır',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),

          if (isimMetni != null) ...[
            Text(
              '$isimMetni tarafından uzaktan desteklenecek şekilde korunmaktadır.',
              style: const TextStyle(
                fontSize: 16,
                color: Color(0xFF8899BB),
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: akrabaHaritasi.entries.isNotEmpty
                  ? akrabaHaritasi.entries
                      .map(
                        (e) => _AkrabaBadge(
                          isim: e.value,
                          onSil: onAkrabaSil != null
                              ? () => onAkrabaSil!(e.key, e.value)
                              : null,
                        ),
                      )
                      .toList()
                  : akrabaIsimleri
                      .map((isim) => _AkrabaBadge(isim: isim))
                      .toList(),
            ),
          ] else
            Text(
              'Aşağıdaki eşleştirme kodunu yakınınızla paylaşın veya yakınınızın 6 haneli kodunu girin.',
              style: TextStyle(
                fontSize: 15,
                color: Colors.white.withValues(alpha: 0.5),
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),

          if (cihazKodu.isNotEmpty) ...[
            const SizedBox(height: 22),
            GestureDetector(
              onTap: () {
                Clipboard.setData(ClipboardData(text: cihazKodu));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Eşleştirme kodu panoya kopyalandı'),
                    duration: Duration(seconds: 2),
                  ),
                );
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: Colors.white.withValues(alpha: 0.12)),
                ),
                child: Column(
                  children: [
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Cihaz Eşleştirme Kodu',
                          style: TextStyle(
                            color: Color(0xFF8899BB),
                            fontSize: 12,
                          ),
                        ),
                        SizedBox(width: 6),
                        Icon(Icons.copy_rounded,
                            color: Color(0xFF8899BB), size: 13),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      cihazKodu,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 6,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AkrabaBadge extends StatelessWidget {
  final String isim;
  final VoidCallback? onSil;
  const _AkrabaBadge({required this.isim, this.onSil});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF4A90D9).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: const Color(0xFF4A90D9).withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.verified_user_rounded,
              color: Color(0xFF4A90D9), size: 16),
          const SizedBox(width: 6),
          Text(
            isim,
            style: const TextStyle(
              color: Color(0xFF4A90D9),
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          if (onSil != null) ...[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: onSil,
              child: const Icon(
                Icons.close_rounded,
                color: Color(0xFF8899BB),
                size: 16,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Yeni Akraba Ekle Bölümü ───────────────────────────────────────────────────

class _YeniAkrabaEkleBolumu extends StatelessWidget {
  final TextEditingController controller;
  final bool ekleniyor;
  final String? hata;
  final List<String> akrabaKodlari;
  final VoidCallback onEkle;

  const _YeniAkrabaEkleBolumu({
    required this.controller,
    required this.ekleniyor,
    required this.hata,
    required this.akrabaKodlari,
    required this.onEkle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.group_add_rounded,
                  color: Color(0xFF4A90D9), size: 20),
              const SizedBox(width: 8),
              const Text(
                'Yeni Akraba Ekle',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF4A90D9).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${akrabaKodlari.length} eşleşme',
                  style: const TextStyle(
                      color: Color(0xFF4A90D9),
                      fontSize: 12,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      letterSpacing: 4,
                      fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    hintText: '000000',
                    hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.2),
                        letterSpacing: 4),
                    counterText: '',
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.15)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.15)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          const BorderSide(color: Color(0xFF4A90D9)),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                    errorText: hata,
                    errorStyle: const TextStyle(
                        color: Color(0xFFE53935), fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4A90D9),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: ekleniyor ? null : onEkle,
                  child: ekleniyor
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        )
                      : const Icon(Icons.add_rounded,
                          color: Colors.white, size: 24),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Bağlantı Geçmişi (Audit Log) Bölümü ──────────────────────────────────────

class _BaglantiGecmisiBolumu extends StatelessWidget {
  final List<BaglantiGecmisiModel> gecmis;
  const _BaglantiGecmisiBolumu({required this.gecmis});

  String _zamanFormatla(int ts) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    final gun = dt.day.toString().padLeft(2, '0');
    final ay = dt.month.toString().padLeft(2, '0');
    final saat = dt.hour.toString().padLeft(2, '0');
    final dk = dt.minute.toString().padLeft(2, '0');
    return '$gun.$ay.${dt.year} $saat:$dk';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.history_rounded, color: Color(0xFF4A90D9), size: 20),
              SizedBox(width: 8),
              Text(
                'Son Uzaktan Destek Bağlantıları',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final item in gecmis)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    item.relativeName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    _zamanFormatla(item.timestamp),
                    style: const TextStyle(
                      color: Color(0xFF8899BB),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
