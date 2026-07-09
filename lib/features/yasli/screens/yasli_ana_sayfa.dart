import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/firebase_service.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/webrtc_service.dart';
import '../../akraba/screens/akraba_ana_sayfa.dart' show eslesmeKoduProvider;
import '../../auth/screens/giris_ekrani.dart';

final eslesmeKodlariListesiProvider = FutureProvider<List<String>>((ref) {
  return AuthService.eslesmeKodlariniAl();
});

final cagriDurumuProvider = StreamProvider<bool>((ref) {
  final kodlarAsync = ref.watch(eslesmeKodlariListesiProvider);
  final kodlar = kodlarAsync.valueOrNull ?? [];
  if (kodlar.isEmpty) {
    final kodAsync = ref.watch(eslesmeKoduProvider);
    final kod = kodAsync.valueOrNull ?? '';
    if (kod.isNotEmpty) {
      return FirebaseService.cagriDurumuDinle(kod);
    }
    return Stream.value(false);
  }
  return FirebaseService.cagriDurumuDinleCoklu(kodlar);
});

final akrabaIsmiProvider = FutureProvider<String>((ref) {
  return FirebaseService.akrabaIsmiAl();
});

class YasliAnaSayfa extends ConsumerStatefulWidget {
  const YasliAnaSayfa({super.key});

  @override
  ConsumerState<YasliAnaSayfa> createState() => _YasliAnaSayfaState();
}

class _YasliAnaSayfaState extends ConsumerState<YasliAnaSayfa> {
  bool _islemDevamEdiyor = false;
  bool _erisislebilirlikAktif = false;
  StreamSubscription<WebRtcDurum>? _durumSub;

  // Çoklu akraba
  List<String> _akrabaKodlari = [];

  // "Yeni Akraba Ekle" UI
  final _yeniKodController = TextEditingController();
  bool _yeniAkrabaEkleniyor = false;
  String? _yeniAkrabaHata;

  @override
  void initState() {
    super.initState();
    _erisislebilirlikDurumKontrol();
    _durumSub = WebRtcService.durumStream.listen((durum) {
      if (mounted) setState(() {});
    });
    _akrabaKodlariniYukleVeDinle();
  }

  @override
  void dispose() {
    _durumSub?.cancel();
    _yeniKodController.dispose();
    super.dispose();
  }

  Future<void> _erisislebilirlikDurumKontrol() async {
    final aktif = await WebRtcService.erisislebilirlikAktifMi();
    if (mounted) setState(() => _erisislebilirlikAktif = aktif);
  }

  Future<void> _akrabaKodlariniYukleVeDinle() async {
    final kodlar = await AuthService.eslesmeKodlariniAl();
    if (mounted) setState(() => _akrabaKodlari = kodlar);
    // Firebase'den gelen bağlantı isteklerini dinle (arka planda)
    await WebRtcService.istekleriniDinlemeBaslat(kodlar);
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
      await _akrabaKodlariniYukleVeDinle();
    } else {
      setState(() =>
          _yeniAkrabaHata = 'Kod bulunamadı. Akrabanızın kodunu kontrol edin.');
    }

    setState(() => _yeniAkrabaEkleniyor = false);
  }

  @override
  Widget build(BuildContext context) {
    // Çağrı bitti → oturumu kapat
    ref.listen<AsyncValue<bool>>(cagriDurumuProvider, (previous, next) async {
      if (previous is AsyncData<bool> && next is AsyncData<bool>) {
        if (previous.value == true && next.value == false) {
          if (mounted) setState(() => _islemDevamEdiyor = false);
        }
      }
    });

    final cagriDurumu = ref.watch(cagriDurumuProvider);
    final akrabaIsmiAsync = ref.watch(akrabaIsmiProvider);
    final akrabaIsmi = akrabaIsmiAsync.valueOrNull ?? 'Yakınınız';
    final webrtcDurum = WebRtcService.durum;

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: cagriDurumu.when(
                  data: (cagriYapildiMi) => Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(height: 60),
                      _YasliIcerik(
                        cagriYapildiMi: cagriYapildiMi,
                        akrabaIsmi: akrabaIsmi,
                        islemDevamEdiyor: _islemDevamEdiyor,
                        webrtcDurum: webrtcDurum,
                        erisislebilirlikAktif: _erisislebilirlikAktif,
                        onCagriBaslat: _cagriBaslat,
                        onCagriIptal: _cagriIptal,
                        onErisislebilirlikAc: _erisislebilirlikAc,
                      ),
                      const SizedBox(height: 32),
                      // ── Yeni Akraba Ekle Bölümü ──────────────────────────
                      _YeniAkrabaEkleBolumu(
                        controller: _yeniKodController,
                        ekleniyor: _yeniAkrabaEkleniyor,
                        hata: _yeniAkrabaHata,
                        akrabaKodlari: _akrabaKodlari,
                        onEkle: _yeniAkrabaEkle,
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                  loading: () => const CircularProgressIndicator(
                      color: Color(0xFF4A90D9)),
                  error: (e, _) => const _HataMesaji(),
                ),
              ),
            ),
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

  Future<void> _cagriBaslat() async {
    if (_islemDevamEdiyor) return;
    setState(() => _islemDevamEdiyor = true);
    HapticFeedback.heavyImpact();

    final kodlar = _akrabaKodlari.isNotEmpty
        ? _akrabaKodlari
        : [ref.read(eslesmeKoduProvider).valueOrNull ?? ''];

    // Tüm akrabalar için çoklu akraba ekran paylaşımını başlat
    final basarili = await WebRtcService.ekranPaylasimBaslatCoklu(
      eslesmeKodlari: kodlar,
    );

    if (!basarili && mounted) {
      setState(() => _islemDevamEdiyor = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ekran paylaşımı başlatılamadı. İzin verdiğinizden emin olun.'),
          backgroundColor: Color(0xFFE53935),
        ),
      );
      return;
    }

    // TÜM akraba kodlarına çağrı durumu yaz
    await FirebaseService.yardimCagirTumKodlara(kodlar);

    if (mounted) setState(() => _islemDevamEdiyor = false);
  }

  Future<void> _cagriIptal() async {
    HapticFeedback.mediumImpact();
    final kodlar = _akrabaKodlari.isNotEmpty
        ? _akrabaKodlari
        : [ref.read(eslesmeKoduProvider).valueOrNull ?? ''];
    // Tüm akraba bağlantılarını kapat
    for (final kod in kodlar) {
      await WebRtcService.oturumuKapat(
          eslesmeKodu: kod, localStreamDaDurdur: false);
    }
    await WebRtcService.ekranPaylasiminiTamamenDurdur(); // localStream ve servisi kapat
    // Tüm kodlarda durumu sıfırla
    await FirebaseService.sorunCozulduTumKodlara(kodlar);
  }

  Future<void> _erisislebilirlikAc() async {
    await WebRtcService.erisislebilirlikAyarlariAc();
    await Future.delayed(const Duration(seconds: 2));
    await _erisislebilirlikDurumKontrol();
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
      await AuthService.cikis();
      if (context.mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const GirisEkrani()),
          (route) => false,
        );
      }
    }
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
                'Akrabalar',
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
                  '${akrabaKodlari.length} kişi',
                  style: const TextStyle(
                      color: Color(0xFF4A90D9),
                      fontSize: 12,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Kod giriş alanı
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
          if (akrabaKodlari.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Yeni akraba eklemek için yukarıdaki alana\nakrabanızın 6 haneli kodunu girin.',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.4),
                    fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}

// ─── UI Bileşenleri ────────────────────────────────────────────────────────────

class _YasliIcerik extends StatelessWidget {
  final bool cagriYapildiMi;
  final String akrabaIsmi;
  final bool islemDevamEdiyor;
  final WebRtcDurum webrtcDurum;
  final bool erisislebilirlikAktif;
  final VoidCallback onCagriBaslat;
  final VoidCallback onCagriIptal;
  final VoidCallback onErisislebilirlikAc;

  const _YasliIcerik({
    required this.cagriYapildiMi,
    required this.akrabaIsmi,
    required this.islemDevamEdiyor,
    required this.webrtcDurum,
    required this.erisislebilirlikAktif,
    required this.onCagriBaslat,
    required this.onCagriIptal,
    required this.onErisislebilirlikAc,
  });

  @override
  Widget build(BuildContext context) {
    final paylasimAktif = cagriYapildiMi ||
        webrtcDurum == WebRtcDurum.bagli ||
        webrtcDurum == WebRtcDurum.ekranPaylasiliyor;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Erişilebilirlik uyarısı (kontrol için gerekli)
        if (!erisislebilirlikAktif) ...[
          _ErisislebilirlikUyarisi(onAc: onErisislebilirlikAc),
          const SizedBox(height: 24),
        ],

        Text(
          paylasimAktif
              ? '$akrabaIsmi bağlandı!'
              : 'Yardıma mı ihtiyacın var?',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w600,
            color: paylasimAktif
                ? const Color(0xFF4CAF50)
                : const Color(0xFFCCCCDD),
          ),
          textAlign: TextAlign.center,
        ),

        const SizedBox(height: 48),

        // Ana çağrı butonu
        GestureDetector(
          onTap: (paylasimAktif || islemDevamEdiyor) ? null : onCagriBaslat,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: double.infinity,
            height: 220,
            decoration: BoxDecoration(
              color: _butonRengi(),
              borderRadius: BorderRadius.circular(40),
              boxShadow: [
                BoxShadow(
                  color: _butonRengi().withValues(alpha: 0.5),
                  blurRadius: 32,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (islemDevamEdiyor)
                  const CircularProgressIndicator(
                      color: Colors.white, strokeWidth: 3)
                else
                  Icon(
                    paylasimAktif
                        ? Icons.screen_share_rounded
                        : Icons.pan_tool_rounded,
                    color: Colors.white,
                    size: 72,
                  ),
                const SizedBox(height: 16),
                Text(
                  _butonMetni(),
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 1.0,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 40),

        if (paylasimAktif) ...[
          _BaglantiDurumuKarti(durum: webrtcDurum, akrabaIsmi: akrabaIsmi),
          const SizedBox(height: 20),
          TextButton.icon(
            onPressed: onCagriIptal,
            icon: const Icon(Icons.stop_circle_outlined,
                color: Color(0xFF888899), size: 20),
            label: const Text(
              'Paylaşımı Durdur',
              style: TextStyle(fontSize: 18, color: Color(0xFF888899)),
            ),
          ),
        ] else
          Text(
            'Butona bas, $akrabaIsmi ekranını görerek yardım etsin.',
            style: const TextStyle(fontSize: 18, color: Color(0xFF666688)),
            textAlign: TextAlign.center,
          ),
      ],
    );
  }

  Color _butonRengi() {
    if (islemDevamEdiyor) return const Color(0xFF1565C0);
    if (webrtcDurum == WebRtcDurum.bagli || webrtcDurum == WebRtcDurum.ekranPaylasiliyor) {
      return const Color(0xFF2E7D32); // Yeşil
    }
    if (cagriYapildiMi) {
      return const Color(0xFF1A5276); // Bekleme
    }
    return const Color(0xFFE53935); // Kırmızı
  }

  String _butonMetni() {
    if (islemDevamEdiyor) return 'BAĞLANIYOR...';
    if (webrtcDurum == WebRtcDurum.bagli) {
      return 'EKRAN PAYLAŞILIYOR';
    }
    if (webrtcDurum == WebRtcDurum.ekranPaylasiliyor) {
      return 'BAĞLANTI HAZIR';
    }
    if (cagriYapildiMi) {
      return 'BEKLİYORUM...';
    }
    return '${akrabaIsmi.toUpperCase()}\'İ ÇAĞIR';
  }
}

class _ErisislebilirlikUyarisi extends StatelessWidget {
  final VoidCallback onAc;
  const _ErisislebilirlikUyarisi({required this.onAc});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFF6F00).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: const Color(0xFFFF6F00).withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.accessibility_new,
              color: Color(0xFFFF6F00), size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Uzaktan kontrol için izin gerekli',
                  style: TextStyle(
                      color: Color(0xFFFF6F00),
                      fontWeight: FontWeight.bold,
                      fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Akrabanızın size yardım edebilmesi için erişilebilirlik iznini etkinleştirin.',
                  style: TextStyle(color: Color(0xFFCCCCDD), fontSize: 13),
                ),
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: onAc,
                  child: const Text(
                    'Ayarları Aç →',
                    style: TextStyle(
                        color: Color(0xFFFF6F00),
                        fontWeight: FontWeight.bold,
                        fontSize: 14),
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

class _BaglantiDurumuKarti extends StatelessWidget {
  final WebRtcDurum durum;
  final String akrabaIsmi;
  const _BaglantiDurumuKarti(
      {required this.durum, required this.akrabaIsmi});

  @override
  Widget build(BuildContext context) {
    final bagli = durum == WebRtcDurum.bagli;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: BoxDecoration(
        color: (bagli ? const Color(0xFF4CAF50) : const Color(0xFF4A90D9))
            .withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: (bagli ? const Color(0xFF4CAF50) : const Color(0xFF4A90D9))
              .withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            bagli ? Icons.link_rounded : Icons.hourglass_empty_rounded,
            color: bagli ? const Color(0xFF4CAF50) : const Color(0xFF4A90D9),
            size: 22,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              bagli
                  ? '$akrabaIsmi bağlandı — ekranınızı görüyor ve yardım edebilir.'
                  : '$akrabaIsmi\'e haber verildi, bağlanmasını bekliyorum...',
              style: TextStyle(
                fontSize: 17,
                color: bagli
                    ? const Color(0xFF4CAF50)
                    : const Color(0xFF4A90D9),
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

class _HataMesaji extends StatelessWidget {
  const _HataMesaji();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.wifi_off_rounded, size: 72, color: Color(0xFF444466)),
        SizedBox(height: 16),
        Text('İnternet bağlantısı yok',
            style: TextStyle(fontSize: 22, color: Color(0xFF666688)),
            textAlign: TextAlign.center),
        SizedBox(height: 8),
        Text('Bağlantı sağlandığında otomatik güncellenecek.',
            style: TextStyle(fontSize: 16, color: Color(0xFF444466)),
            textAlign: TextAlign.center),
      ],
    );
  }
}
