import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../../core/services/webrtc_service.dart';

/// Kontrol modu — akrabanın şu an ne yapacağını belirler
enum KontrolModu { dokunma, kaydirma, klavye }

/// Akraba Uzaktan Kontrol Ekranı
///
/// - Yaşlının ekranını canlı WebRTC video olarak gösterir
/// - GestureDetector ile dokunmaları yakalar ve ölçekleyerek iletir
/// - Toolbar: Dokunma / Kaydırma / Sistem tuşları / Klavye
class RemoteControlScreen extends StatefulWidget {
  final String eslesmeKodu;

  const RemoteControlScreen({super.key, required this.eslesmeKodu});

  @override
  State<RemoteControlScreen> createState() => _RemoteControlScreenState();
}

class _RemoteControlScreenState extends State<RemoteControlScreen> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _baglaniyor = true;
  bool _bagli = false;
  bool _araclariGoster = true;
  KontrolModu _mod = KontrolModu.dokunma;
  StreamSubscription<WebRtcDurum>? _durumSub;
  StreamSubscription<MediaStream?>? _streamSub;

  // Kaydırma için başlangıç noktası
  Offset? _swipeBaslangic;

  // Klavye göster/gizle
  final FocusNode _klavyeFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _initRenderer();
  }

  Future<void> _initRenderer() async {
    await _renderer.initialize();
    try {
      _renderer.muted = true; // Tarayıcıların otomatik oynatma (autoplay) engeline takılmamak için sesi kapatıyoruz
    } catch (_) {}
    if (mounted) {
      _baglan();
    }
  }

  Future<void> _baglan() async {
    // Bağlantı durumunu dinle
    _durumSub = WebRtcService.durumStream.listen((durum) {
      if (!mounted) return;
      setState(() {
        _baglaniyor = durum == WebRtcDurum.baglaniyor;
        _bagli = durum == WebRtcDurum.bagli;
      });
    });

    // Uzak stream gelince renderer'a bağla
    _streamSub = WebRtcService.uzakStreamStream.listen((stream) {
      if (stream != null && mounted) {
        _renderer.srcObject = stream;
        setState(() {
          _bagli = true;
          _baglaniyor = false;
        });
      }
    });

    // Akraba olarak bağlan
    final basarili = await WebRtcService.izleyiciOlarakBaglan(
      eslesmeKodu: widget.eslesmeKodu,
    );

    if (!basarili && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Yaşlı henüz ekran paylaşmıyor — lütfen bekleyin.'),
          backgroundColor: Color(0xFFFF6F00),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  void dispose() {
    _durumSub?.cancel();
    _streamSub?.cancel();
    _klavyeFocus.dispose();
    _renderer.dispose();
    super.dispose();
  }

  // ─── Dokunma → Komut ────────────────────────────────────────────────────────

  /// Widget koordinatlarını 0.0–1.0 oransal değerlere çevirir (siyah kenar boşluklarını yok sayar)
  Offset _normalizeOffset(Offset local, Size size) {
    // Gerçek video çözünürlüğünü al, yoksa varsayılan dikey ekran oranı kullan
    double vWidth = _renderer.videoWidth.toDouble();
    double vHeight = _renderer.videoHeight.toDouble();
    if (vWidth <= 0 || vHeight <= 0) {
      vWidth = 480;
      vHeight = 864;
    }

    final double rWidget = size.width / size.height;
    final double rVideo = vWidth / vHeight;

    double wRender, hRender;
    double xOffset, yOffset;

    if (rWidget > rVideo) {
      // Geniş ekran: Yanlarda siyah boşluklar (pillarbox) var
      hRender = size.height;
      wRender = size.height * rVideo;
      xOffset = (size.width - wRender) / 2;
      yOffset = 0;
    } else {
      // Dikey ekran: Üst/altta siyah boşluklar (letterbox) var
      wRender = size.width;
      hRender = size.width / rVideo;
      xOffset = 0;
      yOffset = (size.height - hRender) / 2;
    }

    final double xRelative = local.dx - xOffset;
    final double yRelative = local.dy - yOffset;

    return Offset(
      (xRelative / wRender).clamp(0.0, 1.0),
      (yRelative / hRender).clamp(0.0, 1.0),
    );
  }

  Future<void> _tap(Offset normalized) async {
    HapticFeedback.lightImpact();
    await WebRtcService.kontrolKomutuGonder({
      'type': 'tap',
      'x': normalized.dx,
      'y': normalized.dy,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _longTap(Offset normalized) async {
    HapticFeedback.mediumImpact();
    await WebRtcService.kontrolKomutuGonder({
      'type': 'long_tap',
      'x': normalized.dx,
      'y': normalized.dy,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _swipe(
      Offset startNorm, Offset endNorm, Duration duration) async {
    await WebRtcService.kontrolKomutuGonder({
      'type': 'swipe',
      'x1': startNorm.dx,
      'y1': startNorm.dy,
      'x2': endNorm.dx,
      'y2': endNorm.dy,
      'duration': duration.inMilliseconds,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _sistemTusu(String action) async {
    HapticFeedback.mediumImpact();
    await WebRtcService.kontrolKomutuGonder({
      'type': 'key',
      'action': action,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ─── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // ── Video Alanı ──────────────────────────────────────────────────
            Positioned.fill(
              child: _baglaniyor
                  ? const _BaglanigorEkrani()
                  : _bagli
                      ? _buildVideoView()
                      : const _BeklemeMesaji(),
            ),

            // ── Araçlar (üst) ────────────────────────────────────────────────
            if (_araclariGoster) ...[
              // Geri dön + başlık
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _UstBar(
                  onGeri: () async {
                    await WebRtcService.oturumuKapat(
                        eslesmeKodu: widget.eslesmeKodu);
                    if (mounted) {
                      // ignore: use_build_context_synchronously
                      Navigator.pop(context);
                    }
                  },
                ),
              ),

              // Alt araç çubuğu
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: _AracCubugu(
                  mod: _mod,
                  onModDegistir: (m) => setState(() => _mod = m),
                  onSistemTusu: _sistemTusu,
                ),
              ),
            ],

            // Araçları gizle/göster butonu
            Positioned(
              top: _araclariGoster ? 60 : 12,
              right: 12,
              child: _GorunurlukButonu(
                araclariGoster: _araclariGoster,
                onToggle: () =>
                    setState(() => _araclariGoster = !_araclariGoster),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoView() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);

        Widget videoWidget = RTCVideoView(
          _renderer,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
          mirror: false,
        );

        return GestureDetector(
          onTapUp: _mod == KontrolModu.dokunma
              ? (details) {
                  final n = _normalizeOffset(details.localPosition, size);
                  _tap(n);
                }
              : null,
          onLongPressEnd: _mod == KontrolModu.dokunma
              ? (details) {
                  final n =
                      _normalizeOffset(details.localPosition, size);
                  _longTap(n);
                }
              : null,
          onPanStart: _mod == KontrolModu.kaydirma
              ? (details) {
                  _swipeBaslangic = details.localPosition;
                }
              : null,
          onPanEnd: _mod == KontrolModu.kaydirma
              ? (details) {
                  if (_swipeBaslangic == null) return;
                  final velocity = details.velocity.pixelsPerSecond;
                  // Bitiş pozisyonunu hız vektöründen tahmin et
                  final estimatedEnd = Offset(
                    (_swipeBaslangic!.dx + velocity.dx * 0.1)
                        .clamp(0, size.width),
                    (_swipeBaslangic!.dy + velocity.dy * 0.1)
                        .clamp(0, size.height),
                  );
                  _swipe(
                    _normalizeOffset(_swipeBaslangic!, size),
                    _normalizeOffset(estimatedEnd, size),
                    const Duration(milliseconds: 250),
                  );
                  _swipeBaslangic = null;
                }
              : null,
          child: videoWidget,
        );
      },
    );
  }
}

// ─── Alt Parçalar ─────────────────────────────────────────────────────────────

class _UstBar extends StatelessWidget {
  final VoidCallback onGeri;
  const _UstBar({required this.onGeri});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0.8),
            Colors.transparent,
          ],
        ),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded,
                color: Colors.white, size: 22),
            onPressed: onGeri,
          ),
          const Expanded(
            child: Text(
              'Uzaktan Kontrol',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          // Bağlantı göstergesi
          const Padding(
            padding: EdgeInsets.only(right: 12),
            child: Row(
              children: [
                _CanliBadge(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CanliBadge extends StatefulWidget {
  const _CanliBadge();
  @override
  State<_CanliBadge> createState() => _CanliBadgeState();
}

class _CanliBadgeState extends State<_CanliBadge>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 1))
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        AnimatedBuilder(
          animation: _ctrl,
          builder: (_, child) => Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: Color.lerp(
                  const Color(0xFF4CAF50), Colors.green.shade900, _ctrl.value),
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 4),
        const Text('CANLI',
            style: TextStyle(
                color: Color(0xFF4CAF50),
                fontSize: 12,
                fontWeight: FontWeight.bold)),
      ],
    );
  }
}

class _AracCubugu extends StatelessWidget {
  final KontrolModu mod;
  final ValueChanged<KontrolModu> onModDegistir;
  final Future<void> Function(String) onSistemTusu;

  const _AracCubugu({
    required this.mod,
    required this.onModDegistir,
    required this.onSistemTusu,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withValues(alpha: 0.9),
            Colors.transparent,
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Mod seçimi
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ModButonu(
                ikon: Icons.touch_app_rounded,
                etiket: 'Dokun',
                aktif: mod == KontrolModu.dokunma,
                onTap: () => onModDegistir(KontrolModu.dokunma),
              ),
              const SizedBox(width: 8),
              _ModButonu(
                ikon: Icons.swipe_rounded,
                etiket: 'Kaydır',
                aktif: mod == KontrolModu.kaydirma,
                onTap: () => onModDegistir(KontrolModu.kaydirma),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Sistem tuşları
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _SistemTusuButonu(
                ikon: Icons.arrow_back_rounded,
                etiket: 'Geri',
                onTap: () => onSistemTusu('back'),
              ),
              _SistemTusuButonu(
                ikon: Icons.home_rounded,
                etiket: 'Ana',
                onTap: () => onSistemTusu('home'),
              ),
              _SistemTusuButonu(
                ikon: Icons.view_carousel_rounded,
                etiket: 'Uyg.',
                onTap: () => onSistemTusu('recents'),
              ),
              _SistemTusuButonu(
                ikon: Icons.notifications_none_rounded,
                etiket: 'Bildirim',
                onTap: () => onSistemTusu('notifications'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModButonu extends StatelessWidget {
  final IconData ikon;
  final String etiket;
  final bool aktif;
  final VoidCallback onTap;

  const _ModButonu({
    required this.ikon,
    required this.etiket,
    required this.aktif,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: aktif
              ? const Color(0xFF4A90D9).withValues(alpha: 0.9)
              : Colors.white.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: aktif
                ? const Color(0xFF4A90D9)
                : Colors.white.withValues(alpha: 0.2),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(ikon, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(etiket,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _SistemTusuButonu extends StatelessWidget {
  final IconData ikon;
  final String etiket;
  final VoidCallback onTap;

  const _SistemTusuButonu({
    required this.ikon,
    required this.etiket,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(ikon, color: Colors.white, size: 22),
          ),
          const SizedBox(height: 4),
          Text(etiket,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7), fontSize: 11)),
        ],
      ),
    );
  }
}

class _GorunurlukButonu extends StatelessWidget {
  final bool araclariGoster;
  final VoidCallback onToggle;

  const _GorunurlukButonu({
    required this.araclariGoster,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onToggle,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.5),
          shape: BoxShape.circle,
        ),
        child: Icon(
          araclariGoster
              ? Icons.visibility_off_rounded
              : Icons.visibility_rounded,
          color: Colors.white,
          size: 20,
        ),
      ),
    );
  }
}

class _BaglanigorEkrani extends StatelessWidget {
  const _BaglanigorEkrani();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircularProgressIndicator(
              color: Color(0xFF4A90D9), strokeWidth: 3),
          SizedBox(height: 24),
          Text(
            'Bağlanıyor...',
            style: TextStyle(
                color: Colors.white, fontSize: 20, fontWeight: FontWeight.w500),
          ),
          SizedBox(height: 8),
          Text(
            'Yaşlının ekranına bağlanılıyor',
            style: TextStyle(color: Color(0xFF888899), fontSize: 14),
          ),
        ],
      ),
    );
  }
}

class _BeklemeMesaji extends StatelessWidget {
  const _BeklemeMesaji();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.screen_share_outlined,
              color: Color(0xFF444466), size: 80),
          SizedBox(height: 24),
          Text(
            'Ekran Paylaşımı Bekleniyor',
            style: TextStyle(
                color: Colors.white, fontSize: 20, fontWeight: FontWeight.w500),
          ),
          SizedBox(height: 8),
          Text(
            'Yakınınızın "Ekranımı Paylaş" butonuna basmasını bekleyin.',
            style: TextStyle(color: Color(0xFF888899), fontSize: 14),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
