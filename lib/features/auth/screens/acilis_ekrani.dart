import 'dart:async';

import 'package:flutter/material.dart';

/// Firebase ve oturum kontrolü tamamlanana kadar gösterilen açılış ekranı.
///
/// [onTekrarDene] verilirse başlatma başarısız olmuş demektir: hata mesajı ve
/// "Tekrar Dene" butonu gösterilir. Verilmezse bekleme göstergesi gösterilir;
/// bekleme uzarsa kullanıcıya bağlantı beklendiği söylenir.
class AcilisEkrani extends StatefulWidget {
  final VoidCallback? onTekrarDene;
  const AcilisEkrani({super.key, this.onTekrarDene});

  @override
  State<AcilisEkrani> createState() => _AcilisEkraniState();
}

class _AcilisEkraniState extends State<AcilisEkrani> {
  static const _uzunBekleme = Duration(seconds: 10);

  Timer? _zamanlayici;
  bool _uzunSurdu = false;

  @override
  void initState() {
    super.initState();
    _zamanlayici = Timer(_uzunBekleme, () {
      if (mounted) setState(() => _uzunSurdu = true);
    });
  }

  @override
  void dispose() {
    _zamanlayici?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hata = widget.onTekrarDene != null;

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Yakınım',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 44,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 40),
                if (hata) ...[
                  const Icon(Icons.wifi_off_rounded,
                      color: Color(0xFFFF8A65), size: 48),
                  const SizedBox(height: 20),
                  const Text(
                    'Uygulama başlatılamadı.\nİnternet bağlantınızı kontrol edin.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, fontSize: 20),
                  ),
                  const SizedBox(height: 28),
                  FilledButton.icon(
                    onPressed: widget.onTekrarDene,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Tekrar Dene',
                        style: TextStyle(fontSize: 20)),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 32, vertical: 16),
                    ),
                  ),
                ] else ...[
                  const SizedBox(
                    width: 44,
                    height: 44,
                    child: CircularProgressIndicator(strokeWidth: 4),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    _uzunSurdu
                        ? 'İnternet bağlantısı bekleniyor...'
                        : 'Açılıyor...',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 20),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
