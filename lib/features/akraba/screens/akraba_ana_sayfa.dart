import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'remote_control_screen.dart';
import '../../../core/models/kullanici_model.dart';
import '../../../core/services/firebase_service.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/guvenli.dart';
import '../../auth/screens/giris_ekrani.dart';

// ─── Providers ─────────────────────────────────────────────────────────────────

final kullaniciIsmiProvider = FutureProvider<String>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Akraba';
});

final eslesmeKoduProvider = FutureProvider<String>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(AppConstants.prefEslesmeKodu) ?? '';
});

/// Yakının eşleştiği tüm yaşlı kodları listesi
final akrabaYasliKodlariProvider = FutureProvider<List<String>>((ref) {
  return AuthService.eslesmeKodlariniAl();
});

final yasliVarMiProvider = StreamProvider<bool>((ref) {
  final kodAsync = ref.watch(eslesmeKoduProvider);
  final kod = kodAsync.valueOrNull ?? '';
  return FirebaseService.yasliVarMiStream(kod);
});

final bagliYasliModelProvider = StreamProvider<KullaniciModel?>((ref) {
  final kodAsync = ref.watch(eslesmeKoduProvider);
  final kod = kodAsync.valueOrNull ?? '';
  return FirebaseService.bagliYasliModelStream(kod);
});

/// Aktif yaşlı kodu için son bağlantı geçmişi (Audit Log)
final akrabaBaglantiGecmisiProvider =
    FutureProvider<List<BaglantiGecmisiModel>>((ref) async {
  final kod = await ref.watch(eslesmeKoduProvider.future);
  if (kod.isEmpty) return [];
  return FirebaseService.baglantiGecmisiAl([kod]);
});

// ─── Ana Sayfa ─────────────────────────────────────────────────────────────────

class AkrabaAnaSayfa extends ConsumerWidget {
  const AkrabaAnaSayfa({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kullaniciIsmi = ref.watch(kullaniciIsmiProvider);
    final eslesmeKodu = ref.watch(eslesmeKoduProvider);
    final yasliKodlariAsync = ref.watch(akrabaYasliKodlariProvider);
    final isim = kullaniciIsmi.value ?? 'Akraba';
    final kod = eslesmeKodu.value ?? '';
    final yasliKodlari = yasliKodlariAsync.valueOrNull ?? [];

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Üst başlık satırı
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Merhaba,',
                        style: TextStyle(
                          fontSize: 16,
                          color: Colors.white.withValues(alpha: 0.5),
                        ),
                      ),
                      Text(
                        isim,
                        style: const TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.person_add_alt_1_rounded,
                            color: Color(0xFF4A90D9), size: 26),
                        tooltip: 'Yeni Yaşlı Ekle',
                        onPressed: () => _yeniYasliEkleDialog(context, ref),
                      ),
                      IconButton(
                        icon: const Icon(Icons.logout_rounded,
                            color: Color(0xFF444466), size: 28),
                        tooltip: 'Çıkış Yap',
                        onPressed: () => _cikisYap(context, ref),
                      ),
                    ],
                  ),
                ],
              ),

              // Çoklu yaşlı profili seçici (birden fazla kod varsa gösterilir)
              if (yasliKodlari.length > 1) ...[
                const SizedBox(height: 16),
                SizedBox(
                  height: 38,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: yasliKodlari.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (ctx, i) {
                      final k = yasliKodlari[i];
                      final secili = k == kod;
                      return ChoiceChip(
                        label: Text('Cihaz: $k'),
                        selected: secili,
                        selectedColor: const Color(0xFF4A90D9),
                        backgroundColor: const Color(0xFF16213E),
                        labelStyle: TextStyle(
                          color: Colors.white,
                          fontWeight:
                              secili ? FontWeight.bold : FontWeight.normal,
                        ),
                        onSelected: (_) async {
                          await AuthService.aktifEslesmeKodunuSec(k);
                          ref.invalidate(eslesmeKoduProvider);
                          ref.invalidate(yasliVarMiProvider);
                          ref.invalidate(bagliYasliModelProvider);
                          ref.invalidate(akrabaBaglantiGecmisiProvider);
                        },
                      );
                    },
                  ),
                ),
              ],

              const SizedBox(height: 20),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      _AkrabaIcerik(isim: isim, eslesmeKodu: kod),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _yeniYasliEkleDialog(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController();
    String? hata;
    bool esleniyor = false; // çift dokunma koruması

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) => AlertDialog(
          backgroundColor: const Color(0xFF16213E),
          title: const Text(
            'Yeni Yaşlı Cihazı Ekle',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Yaşlı yakınınızın ekranındaki 6 haneli Cihaz Eşleştirme Kodunu girin.',
                style: TextStyle(color: Color(0xFF8899BB), fontSize: 14),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  letterSpacing: 6,
                  fontWeight: FontWeight.bold,
                ),
                decoration: InputDecoration(
                  hintText: '000000',
                  counterText: '',
                  errorText: hata,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.06),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('İptal',
                  style: TextStyle(color: Color(0xFF888899))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4A90D9),
              ),
              onPressed: () async {
                if (esleniyor) return;
                final girilen = ctrl.text.trim();
                if (girilen.length != 6) {
                  setStateDialog(() => hata = '6 haneli kod girin');
                  return;
                }
                esleniyor = true;
                final ok = await AuthService.akrabaYasliKoduIleEsles(girilen);
                esleniyor = false;
                if (ok) {
                  ref.invalidate(eslesmeKoduProvider);
                  ref.invalidate(akrabaYasliKodlariProvider);
                  ref.invalidate(yasliVarMiProvider);
                  ref.invalidate(bagliYasliModelProvider);
                  if (ctx.mounted) Navigator.pop(ctx);
                } else {
                  setStateDialog(
                      () => hata = 'Bu kodla kayıtlı yaşlı cihazı bulunamadı');
                }
              },
              child: const Text('Eşleş',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cikisYap(BuildContext context, WidgetRef ref) async {
    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF16213E),
        title: const Text('Çıkış Yap',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: const Text(
          'Çıkış yaparsanız tekrar kod oluşturmanız gerekebilir.',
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
      await AuthService.cikis();
      // Yerel veri silindi: önbellekteki eski kod/isim yeni oturumda kullanılmasın
      ref.invalidate(kullaniciIsmiProvider);
      ref.invalidate(eslesmeKoduProvider);
      ref.invalidate(akrabaYasliKodlariProvider);
      ref.invalidate(akrabaBaglantiGecmisiProvider);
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

// ─── İçerik ────────────────────────────────────────────────────────────────────

class _AkrabaIcerik extends ConsumerWidget {
  final String isim;
  final String eslesmeKodu;
  const _AkrabaIcerik({required this.isim, required this.eslesmeKodu});

  void _koduPaylasit() {
    if (eslesmeKodu.isEmpty) return;
    Share.share(
      'Yakınım uygulamasında beni bul! Eşleşme kodun: $eslesmeKodu\n\nUygulama: https://github.com/kaanunsay/Yakinim',
      subject: 'Yakınım Eşleşme Kodu',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final yasliVarMi = ref.watch(yasliVarMiProvider);
    final yasliModelAsync = ref.watch(bagliYasliModelProvider);
    final gecmisAsync = ref.watch(akrabaBaglantiGecmisiProvider);
    final yasliModel = yasliModelAsync.valueOrNull;
    final gecmis = gecmisAsync.valueOrNull ?? [];

    return yasliVarMi.when(
      data: (varMi) {
        if (!varMi) {
          return _YasliYokEkrani(
            eslesmeKodu: eslesmeKodu,
            onPaylasit: _koduPaylasit,
            onYasliKoduEslesildi: () {
              ref.invalidate(eslesmeKoduProvider);
              ref.invalidate(akrabaYasliKodlariProvider);
              ref.invalidate(yasliVarMiProvider);
              ref.invalidate(bagliYasliModelProvider);
              ref.invalidate(akrabaBaglantiGecmisiProvider);
            },
          );
        }
        return Column(
          children: [
            _BaglantiKarti(
              eslesmeKodu: eslesmeKodu,
              yasliModel: yasliModel,
              onOturumBitti: () => ref.invalidate(akrabaBaglantiGecmisiProvider),
            ),
            if (gecmis.isNotEmpty) ...[
              const SizedBox(height: 20),
              _AkrabaBaglantiGecmisiKarti(gecmis: gecmis),
            ],
          ],
        );
      },
      loading: () =>
          const Center(child: CircularProgressIndicator(color: Color(0xFF4A90D9))),
      error: (e, _) => const Text('Bağlantı hatası',
          style: TextStyle(color: Colors.white)),
    );
  }
}

// ─── Yaşlı Yok Ekranı ──────────────────────────────────────────────────────────

class _YasliYokEkrani extends StatefulWidget {
  final String eslesmeKodu;
  final VoidCallback onPaylasit;
  final VoidCallback onYasliKoduEslesildi;

  const _YasliYokEkrani({
    required this.eslesmeKodu,
    required this.onPaylasit,
    required this.onYasliKoduEslesildi,
  });

  @override
  State<_YasliYokEkrani> createState() => _YasliYokEkraniState();
}

class _YasliYokEkraniState extends State<_YasliYokEkrani> {
  final _yasliKodCtrl = TextEditingController();
  bool _eslesiyor = false;
  String? _hata;

  Timer? _davetTimer;

  @override
  void initState() {
    super.initState();
    // Yaşlı henüz katılmadı: kod ekranda göründüğü sürece geçerli kalsın.
    _davetiTazele();
    _davetTimer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => _davetiTazele(),
    );
  }

  void _davetiTazele() {
    Guvenli.arkaPlanda(
      'akraba davet',
      () => AuthService.eksikseDavetiTazele(widget.eslesmeKodu),
    );
  }

  @override
  void dispose() {
    _davetTimer?.cancel();
    _yasliKodCtrl.dispose();
    super.dispose();
  }

  Future<void> _yasliKoduIleBaglan() async {
    if (_eslesiyor) return;
    final kod = _yasliKodCtrl.text.trim();
    if (kod.length != 6) {
      setState(() => _hata = 'Lütfen 6 haneli yaşlı cihaz kodunu girin.');
      return;
    }

    setState(() {
      _eslesiyor = true;
      _hata = null;
    });

    final ok = await AuthService.akrabaYasliKoduIleEsles(kod);
    if (!mounted) return;

    if (ok) {
      widget.onYasliKoduEslesildi();
    } else {
      setState(() {
        _hata = 'Bu kodla kayıtlı yaşlı cihazı bulunamadı.';
        _eslesiyor = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(
            color: Colors.white.withValues(alpha: 0.1), width: 1.5),
      ),
      child: Column(
        children: [
          Icon(Icons.person_search_rounded,
              size: 64, color: Colors.white.withValues(alpha: 0.3)),
          const SizedBox(height: 16),
          const Text(
            'Bağlı yakınınız yok',
            style: TextStyle(
                fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 8),
          Text(
            'Yakınınıza aşağıdaki kodu verin veya yaşlı cihazındaki 6 haneli kodu buraya girin.',
            style: TextStyle(
                fontSize: 14, color: Colors.white.withValues(alpha: 0.55)),
            textAlign: TextAlign.center,
          ),
          if (widget.eslesmeKodu.isNotEmpty) ...[
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF4A90D9).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: const Color(0xFF4A90D9).withValues(alpha: 0.4)),
              ),
              child: Text(
                widget.eslesmeKodu,
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF4A90D9),
                  letterSpacing: 6,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4A90D9),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: widget.onPaylasit,
                icon: const Icon(Icons.share_rounded, color: Colors.white),
                label: const Text(
                  'Kodu Paylaş',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: Colors.white),
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _yasliKodCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    letterSpacing: 4,
                    fontWeight: FontWeight.bold,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Yaşlı Kodu (6 hane)',
                    hintStyle: TextStyle(
                      color: Colors.white.withValues(alpha: 0.3),
                      fontSize: 13,
                      letterSpacing: 1,
                    ),
                    counterText: '',
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4CAF50),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _eslesiyor ? null : _yasliKoduIleBaglan,
                  child: _eslesiyor
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        )
                      : const Text(
                          'Eşleş',
                          style: TextStyle(
                              color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                ),
              ),
            ],
          ),
          if (_hata != null) ...[
            const SizedBox(height: 8),
            Text(
              _hata!,
              style: const TextStyle(color: Color(0xFFE53935), fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Bağlantı Kartı (Yaşlı bağlıyken gösterilir — Zero-Friction Reconnect) ────

class _BaglantiKarti extends StatefulWidget {
  final String eslesmeKodu;
  final KullaniciModel? yasliModel;
  final VoidCallback? onOturumBitti;

  const _BaglantiKarti({
    required this.eslesmeKodu,
    required this.yasliModel,
    this.onOturumBitti,
  });

  @override
  State<_BaglantiKarti> createState() => _BaglantiKartiState();
}

class _BaglantiKartiState extends State<_BaglantiKarti> {
  bool _baglaniliyor = false;

  /// Akraba "Ekranı Gör / Bağlan" butonuna basınca:
  /// 1. Firebase'e trusted token ve sessionId içeren bağlantı isteği yaz (yaşlı arka planda dinliyor)
  /// 2. RemoteControlScreen'e git (yaşlı onayı gerekmeden ekran paylaşımı başlar)
  Future<void> _baglan(BuildContext context) async {
    if (_baglaniliyor) return;
    HapticFeedback.mediumImpact();
    setState(() => _baglaniliyor = true);

    try {
      final sessionId =
          await FirebaseService.baglantiIstegiGonder(widget.eslesmeKodu);

      if (!context.mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RemoteControlScreen(
            eslesmeKodu: widget.eslesmeKodu,
            sessionId: sessionId,
            ilkYasliModel: widget.yasliModel,
          ),
        ),
      );

      // Geri dönünce isteği temizle ve bağlantı geçmişini yenile
      await FirebaseService.baglantiIstegiIptal(widget.eslesmeKodu);
      widget.onOturumBitti?.call();
    } catch (e) {
      Guvenli.logla('akraba _baglan', e);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bağlantı kurulamadı. İnternetinizi kontrol edip tekrar deneyin.'),
            backgroundColor: Color(0xFFFF6F00),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _baglaniliyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final yasliIsmi = widget.yasliModel?.isim ?? 'Yakınınız';
    final pil = widget.yasliModel?.pilSeviyesi;
    final sarj = widget.yasliModel?.sarjOluyor == true;
    final cevrimici = widget.yasliModel?.cevrimici ?? true;

    return Column(
      children: [
        // Durum kartı — yaşlı bağlı (Zero-Friction Trusted Profile)
        GestureDetector(
          onTap: _baglaniliyor ? null : () => _baglan(context),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            width: double.infinity,
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF4A90D9).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(32),
              border: Border.all(
                  color: const Color(0xFF4A90D9).withValues(alpha: 0.35),
                  width: 1.5),
            ),
            child: Column(
              children: [
                const Icon(
                  Icons.shield_rounded,
                  size: 88,
                  color: Color(0xFF4A90D9),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: (cevrimici
                                ? const Color(0xFF4CAF50)
                                : const Color(0xFFFF6F00))
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        cevrimici
                            ? '● Çevrimiçi (Onaysız Tek Tıkla Bağlantı)'
                            : '● Arka Plan Beklemede (Wake-up Aktif)',
                        style: TextStyle(
                          color: cevrimici
                              ? const Color(0xFF4CAF50)
                              : const Color(0xFFFF6F00),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (pil != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              sarj
                                  ? Icons.battery_charging_full_rounded
                                  : Icons.battery_std_rounded,
                              color: pil < 20
                                  ? const Color(0xFFE53935)
                                  : const Color(0xFF4CAF50),
                              size: 15,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '%$pil',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '$yasliIsmi Bağlı',
                  style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      color: Colors.white),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Yaşlı yakınınızın tekrar kod söylemesine veya onay vermesine gerek kalmadan tek tıkla bağlanabilirsiniz.',
                  style: TextStyle(
                      fontSize: 15,
                      color: Color(0xFF8899BB)),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),

        // Bağlan butonu — her zaman aktif
        SizedBox(
          width: double.infinity,
          height: 64,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4A90D9),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
            ),
            onPressed: _baglaniliyor ? null : () => _baglan(context),
            icon: _baglaniliyor
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2.5),
                  )
                : const Icon(Icons.screen_share_rounded,
                    color: Colors.white, size: 26),
            label: const Text(
              'Ekranı Gör / Bağlan',
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}

class _AkrabaBaglantiGecmisiKarti extends StatelessWidget {
  final List<BaglantiGecmisiModel> gecmis;
  const _AkrabaBaglantiGecmisiKarti({required this.gecmis});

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
      padding: const EdgeInsets.all(18),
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
              Icon(Icons.history_rounded, color: Color(0xFF4A90D9), size: 18),
              SizedBox(width: 8),
              Text(
                'Son Bağlantılar',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final item in gecmis)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    item.relativeName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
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
