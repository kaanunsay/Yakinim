import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'remote_control_screen.dart';
import '../../../core/services/firebase_service.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/constants/app_constants.dart';
import '../../auth/screens/giris_ekrani.dart';

final kullaniciIsmiProvider = FutureProvider<String>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Akraba';
});

final eslesmeKoduProvider = FutureProvider<String>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(AppConstants.prefEslesmeKodu) ?? '';
});

final yasliVarMiProvider = StreamProvider<bool>((ref) {
  final kodAsync = ref.watch(eslesmeKoduProvider);
  final kod = kodAsync.valueOrNull ?? '';
  return FirebaseService.yasliVarMiStream(kod);
});

final cagriDetayProvider = StreamProvider<Map<String, dynamic>?>((ref) {
  final kodAsync = ref.watch(eslesmeKoduProvider);
  final kod = kodAsync.valueOrNull ?? '';
  return FirebaseService.cagriDetayDinle(kod);
});

class AkrabaAnaSayfa extends ConsumerWidget {
  const AkrabaAnaSayfa({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kullaniciIsmi = ref.watch(kullaniciIsmiProvider);
    final eslesmeKodu = ref.watch(eslesmeKoduProvider);
    final isim = kullaniciIsmi.value ?? 'Akraba';
    final kod = eslesmeKodu.value ?? '';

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
                  IconButton(
                    icon: const Icon(Icons.logout_rounded,
                        color: Color(0xFF444466), size: 28),
                    tooltip: 'Çıkış Yap',
                    onPressed: () => _cikisYap(context),
                  ),
                ],
              ),
              const Spacer(),
              _AkrabaIcerik(isim: isim, eslesmeKodu: kod),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _cikisYap(BuildContext context) async {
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
    final cagriDetay = ref.watch(cagriDetayProvider);

    return yasliVarMi.when(
      data: (varMi) {
        if (!varMi) {
          return _YasliYokEkrani(
            eslesmeKodu: eslesmeKodu,
            onPaylasit: _koduPaylasit,
          );
        }
        return cagriDetay.when(
          data: (detay) {
            final tehlikeVarMi =
                (detay?[AppConstants.cagriDurumuKey] as bool?) ?? false;
            return _DurumKarti(
              tehlikeVarMi: tehlikeVarMi,
              eslesmeKodu: eslesmeKodu,
            );
          },
          loading: () =>
              const CircularProgressIndicator(color: Color(0xFF4A90D9)),
          error: (e, _) => const Text('Bağlantı hatası',
              style: TextStyle(color: Colors.white)),
        );
      },
      loading: () =>
          const CircularProgressIndicator(color: Color(0xFF4A90D9)),
      error: (e, _) =>
          const Text('Hata oluştu', style: TextStyle(color: Colors.white)),
    );
  }
}

class _YasliYokEkrani extends StatelessWidget {
  final String eslesmeKodu;
  final VoidCallback onPaylasit;

  const _YasliYokEkrani({
    required this.eslesmeKodu,
    required this.onPaylasit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 1.5),
      ),
      child: Column(
        children: [
          Icon(Icons.person_search_rounded,
              size: 80, color: Colors.white.withValues(alpha: 0.3)),
          const SizedBox(height: 20),
          const Text(
            'Bağlı yakınınız yok',
            style: TextStyle(
                fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 12),
          Text(
            'Yakınınıza eşleşme kodunu verin.\nKodu girdiklerinde burada görünecekler.',
            style: TextStyle(
                fontSize: 15, color: Colors.white.withValues(alpha: 0.5)),
            textAlign: TextAlign.center,
          ),
          if (eslesmeKodu.isNotEmpty) ...[
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF4A90D9).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: const Color(0xFF4A90D9).withValues(alpha: 0.4)),
              ),
              child: Text(
                eslesmeKodu,
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF4A90D9),
                  letterSpacing: 6,
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4A90D9),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: onPaylasit,
                icon: const Icon(Icons.share_rounded, color: Colors.white),
                label: const Text(
                  'Kodu Paylaş',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.white),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DurumKarti extends StatefulWidget {
  final bool tehlikeVarMi;
  final String eslesmeKodu;

  const _DurumKarti({
    required this.tehlikeVarMi,
    required this.eslesmeKodu,
  });

  @override
  State<_DurumKarti> createState() => _DurumKartiState();
}

class _DurumKartiState extends State<_DurumKarti> {
  bool _istekGonderiliyor = false;

  /// Akraba "Uzaktan Kontrol Aç" butonuna basınca:
  /// 1. Firebase'e bağlantı isteği yaz
  /// 2. Yaşlının offer'ını bekleyerek RemoteControlScreen'e git
  Future<void> _uzaktanKontrolAc(BuildContext context) async {
    if (_istekGonderiliyor) return;
    HapticFeedback.mediumImpact();

    setState(() => _istekGonderiliyor = true);

    try {
      // Firebase'e bağlantı isteği gönder (yaşlı bunu dinliyor)
      await FirebaseService.baglantiIstegiGonder(widget.eslesmeKodu);

      if (!context.mounted) return;

      // RemoteControlScreen'e geç — ekran içinde offer beklenecek
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              RemoteControlScreen(eslesmeKodu: widget.eslesmeKodu),
        ),
      );

      // Geri dönünce isteği temizle
      await FirebaseService.baglantiIstegiIptal(widget.eslesmeKodu);
    } finally {
      if (mounted) setState(() => _istekGonderiliyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const tehlikeRenk = Color(0xFFE53935);
    const guvenliRenk = Color(0xFF4A90D9);
    final aktifRenk = widget.tehlikeVarMi ? tehlikeRenk : guvenliRenk;

    return Column(
      children: [
        // Durum kartı
        AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          width: double.infinity,
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: aktifRenk.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(32),
            border:
                Border.all(color: aktifRenk.withValues(alpha: 0.4), width: 1.5),
          ),
          child: Column(
            children: [
              Icon(
                widget.tehlikeVarMi
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline,
                size: 100,
                color: aktifRenk,
              ),
              const SizedBox(height: 20),
              Text(
                widget.tehlikeVarMi ? 'ACİL DURUM!' : 'Her Şey Yolunda',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: aktifRenk),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                widget.tehlikeVarMi
                    ? 'Yakınınız yardım bekliyor!'
                    : 'Yakınınız güvende.',
                style: TextStyle(
                    fontSize: 16,
                    color: Colors.white.withValues(alpha: 0.6)),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),

        const SizedBox(height: 24),

        // Uzaktan Kontrol Butonu — her zaman görünür
        SizedBox(
          width: double.infinity,
          height: 64,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: widget.tehlikeVarMi ? tehlikeRenk : guvenliRenk,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
            ),
            onPressed: _istekGonderiliyor
                ? null
                : () => _uzaktanKontrolAc(context),
            icon: _istekGonderiliyor
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2.5),
                  )
                : const Icon(Icons.screen_share_rounded,
                    color: Colors.white, size: 26),
            label: Text(
              widget.tehlikeVarMi
                  ? 'EKRANI GÖR VE YARDIM ET'
                  : 'Uzaktan Kontrol Aç',
              style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Colors.white),
            ),
          ),
        ),

        if (widget.tehlikeVarMi) ...[
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20)),
              ),
              onPressed: () async => await FirebaseService.sorunCozuldu(),
              child: const Text(
                'Sorun Çözüldü, Sıfırla',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
