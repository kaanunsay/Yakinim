import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../../core/models/kullanici_model.dart';
import '../../../core/services/firebase_service.dart';
import '../../../core/services/webrtc_service.dart';
import '../../../core/utils/guvenli.dart';

/// Kontrol modu — akrabanın şu an ne yapacağını belirler
enum KontrolModu { dokunma, kaydirma, klavye }

/// Akraba Uzaktan Kontrol Ekranı
///
/// - Yaşlının ekranını canlı WebRTC video olarak gösterir
/// - GestureDetector ile dokunmaları yakalar ve ölçekleyerek iletir
/// - Toolbar: Dokunma / Kaydırma (4 yönlü hızlı kaydırma) / Klavye / Sistem tuşları
/// - Üst bar: Bağlanılan yaşlı ismi + canlı pil rozeti, RTT gecikmesi (ms), SD / HD kalite seçimi
class RemoteControlScreen extends StatefulWidget {
  final String eslesmeKodu;
  final String? sessionId;
  final KullaniciModel? ilkYasliModel;

  const RemoteControlScreen({
    super.key,
    required this.eslesmeKodu,
    this.sessionId,
    this.ilkYasliModel,
  });

  @override
  State<RemoteControlScreen> createState() => _RemoteControlScreenState();
}

class _RemoteControlScreenState extends State<RemoteControlScreen>
    with WidgetsBindingObserver {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _baglaniyor = true;
  bool _bagli = false;
  bool _araclariGoster = true;
  KontrolModu _mod = KontrolModu.dokunma;
  VideoKalitesi _kalite = WebRtcService.kalite;
  int? _pingMs = WebRtcService.sonPingMs;
  KullaniciModel? _yasliModel;

  StreamSubscription<WebRtcDurum>? _durumSub;
  StreamSubscription<MediaStream?>? _streamSub;
  StreamSubscription<int?>? _pingSub;
  StreamSubscription<KullaniciModel?>? _yasliSub;
  Timer? _pingTimer;

  /// Yenile / kalite butonlarına arka arkaya basılmasını engeller
  final _yenidenBaglanKilidi = IslemKilidi(bekleme: const Duration(seconds: 2));
  bool _kapaniyor = false;

  // Kaydırma için başlangıç ve son konum
  Offset? _swipeBaslangic;
  Offset? _swipeSonKonum;
  DateTime? _swipeBaslangicZamani;

  // Dokunma görsel geri bildirimi (ripple indicator)
  Offset? _sonDokunmaKonumu;

  // Klavye metin gönderimi
  final FocusNode _klavyeFocus = FocusNode();
  final TextEditingController _klavyeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _yasliModel = widget.ilkYasliModel;
    WidgetsBinding.instance.addObserver(this);
    _initRenderer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sekme / uygulama geri gelince bağlantı kopmuşsa sessizce yeniden bağlan
    if (state == AppLifecycleState.resumed &&
        mounted &&
        !_kapaniyor &&
        !_bagli &&
        WebRtcService.durum != WebRtcDurum.baglaniyor) {
      _yenidenBaglan();
    }
  }

  Future<void> _initRenderer() async {
    try {
      await _renderer.initialize();
    } catch (e) {
      Guvenli.logla('renderer.initialize', e);
    }
    try {
      _renderer.muted = true; // Autoplay engeline takılmamak için sessize al
    } catch (_) {}
    if (mounted) {
      _baglan();
    }
  }

  Future<void> _baglan() async {
    _durumSub = WebRtcService.durumStream.listen((durum) {
      if (!mounted) return;
      setState(() {
        _baglaniyor = durum == WebRtcDurum.baglaniyor;
        _bagli = durum == WebRtcDurum.bagli;
      });
    });

    _streamSub = WebRtcService.uzakStreamStream.listen((stream) {
      if (stream != null && mounted) {
        _renderer.srcObject = stream;
        setState(() {
          _bagli = true;
          _baglaniyor = false;
        });
      }
    });

    _pingSub = WebRtcService.pingMsStream.listen((rtt) {
      if (mounted) setState(() => _pingMs = rtt);
    });

    try {
      _yasliSub = FirebaseService.bagliYasliModelStream(widget.eslesmeKodu)
          .listen((model) {
        if (mounted && model != null) {
          setState(() => _yasliModel = model);
        }
      });
    } catch (_) {}

    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_bagli) {
        WebRtcService.pingGonder();
      }
    });

    final basarili = await WebRtcService.izleyiciOlarakBaglan(
      eslesmeKodu: widget.eslesmeKodu,
      sessionId: widget.sessionId,
    );

    if (!basarili && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Yaşlı cihazına bağlanılıyor — lütfen bekleyin.'),
          backgroundColor: Color(0xFFFF6F00),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _yenidenBaglan() async {
    await _yenidenBaglanKilidi.calistir(_yenidenBaglanIc);
  }

  Future<void> _yenidenBaglanIc() async {
    if (!mounted || _kapaniyor) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _baglaniyor = true;
      _bagli = false;
    });
    try {
      final yeniSessionId = await FirebaseService.baglantiIstegiGonder(
        widget.eslesmeKodu,
        kalite: _kalite == VideoKalitesi.hd ? 'hd' : 'akici',
      );
      if (!mounted || _kapaniyor) return;
      await WebRtcService.izleyiciOlarakBaglan(
        eslesmeKodu: widget.eslesmeKodu,
        sessionId: yeniSessionId,
      );
    } catch (e) {
      Guvenli.logla('yenidenBaglan', e);
      if (mounted) {
        setState(() => _baglaniyor = false);
      }
    }
  }

  Future<void> _kaliteDegistir() async {
    if (_yenidenBaglanKilidi.mesgul) return;
    final yeni = _kalite == VideoKalitesi.akici
        ? VideoKalitesi.hd
        : VideoKalitesi.akici;
    WebRtcService.kaliteAyarla(yeni);
    setState(() => _kalite = yeni);
    await _yenidenBaglan();
  }

  /// Ekrandan hangi yolla çıkılırsa çıkılsın (geri butonu, sistem geri hareketi,
  /// tarayıcı geri tuşu) oturum kapatılır ve otomatik yeniden bağlanma durur.
  void _oturumuKapat() {
    if (_kapaniyor) return;
    _kapaniyor = true;
    Guvenli.arkaPlanda(
      'oturumuKapat',
      () => WebRtcService.oturumuKapat(eslesmeKodu: widget.eslesmeKodu),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _oturumuKapat();
    _pingTimer?.cancel();
    _durumSub?.cancel();
    _streamSub?.cancel();
    _pingSub?.cancel();
    _yasliSub?.cancel();
    _klavyeFocus.dispose();
    _klavyeController.dispose();
    _renderer.dispose();
    super.dispose();
  }

  // ─── Dokunma → Komut ────────────────────────────────────────────────────────

  /// Widget koordinatlarını 0.0–1.0 oransal değerlere çevirir (siyah kenar boşluklarını yok sayar)
  Offset _normalizeOffset(Offset local, Size size) {
    return WebRtcService.normalizeVideoCoordinate(
      localPosition: local,
      widgetSize: size,
      videoWidth: _renderer.videoWidth.toDouble(),
      videoHeight: _renderer.videoHeight.toDouble(),
    );
  }

  void _dokunmaEfektiGoster(Offset localPos) {
    setState(() => _sonDokunmaKonumu = localPos);
    Future.delayed(const Duration(milliseconds: 350), () {
      if (mounted && _sonDokunmaKonumu == localPos) {
        setState(() => _sonDokunmaKonumu = null);
      }
    });
  }

  Future<void> _tap(Offset normalized, Offset rawLocal) async {
    HapticFeedback.lightImpact();
    _dokunmaEfektiGoster(rawLocal);
    await WebRtcService.kontrolKomutuGonder({
      'type': 'tap',
      'x': normalized.dx,
      'y': normalized.dy,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _doubleTap(Offset normalized, Offset rawLocal) async {
    HapticFeedback.mediumImpact();
    _dokunmaEfektiGoster(rawLocal);
    await WebRtcService.kontrolKomutuGonder({
      'type': 'double_tap',
      'x': normalized.dx,
      'y': normalized.dy,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _longTap(Offset normalized, Offset rawLocal) async {
    HapticFeedback.mediumImpact();
    _dokunmaEfektiGoster(rawLocal);
    await WebRtcService.kontrolKomutuGonder({
      'type': 'long_tap',
      'x': normalized.dx,
      'y': normalized.dy,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _swipe(
      Offset startNorm, Offset endNorm, Duration duration) async {
    HapticFeedback.selectionClick();
    await WebRtcService.kontrolKomutuGonder({
      'type': 'swipe',
      'x1': startNorm.dx,
      'y1': startNorm.dy,
      'x2': endNorm.dx,
      'y2': endNorm.dy,
      'duration': duration.inMilliseconds.clamp(100, 1000),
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

  Future<void> _hizliKaydir(double dx, double dy) async {
    HapticFeedback.selectionClick();
    final komut = WebRtcService.hizliKaydirmaKomutuOlustur(dx: dx, dy: dy);
    await WebRtcService.kontrolKomutuGonder(komut);
  }

  Future<void> _metinGonder() async {
    final text = _klavyeController.text.trim();
    if (text.isEmpty) return;
    HapticFeedback.lightImpact();
    await WebRtcService.kontrolKomutuGonder({
      'type': 'text',
      'text': text,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    _klavyeController.clear();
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
                      : _BeklemeMesaji(onTekrarDene: _yenidenBaglan),
            ),

            // ── Araçlar (üst & alt) ──────────────────────────────────────────
            if (_araclariGoster) ...[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _UstBar(
                  yasliIsmi: _yasliModel?.isim,
                  pilSeviyesi: _yasliModel?.pilSeviyesi,
                  sarjOluyor: _yasliModel?.sarjOluyor == true,
                  kalite: _kalite,
                  pingMs: _pingMs,
                  onGeri: () {
                    _oturumuKapat();
                    Navigator.maybePop(context);
                  },
                  onYenile: _yenidenBaglan,
                  onKaliteDegistir: _kaliteDegistir,
                ),
              ),

              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: _AracCubugu(
                  mod: _mod,
                  klavyeController: _klavyeController,
                  klavyeFocus: _klavyeFocus,
                  onModDegistir: (m) {
                    setState(() => _mod = m);
                    if (m == KontrolModu.klavye) {
                      _klavyeFocus.requestFocus();
                    } else {
                      _klavyeFocus.unfocus();
                    }
                  },
                  onSistemTusu: _sistemTusu,
                  onHizliKaydir: _hizliKaydir,
                  onMetinGonder: _metinGonder,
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

        final videoWidget = RTCVideoView(
          _renderer,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
          mirror: false,
        );

        final dokunmaAktif = _mod != KontrolModu.kaydirma;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: dokunmaAktif
              ? (details) {
                  final n = _normalizeOffset(details.localPosition, size);
                  _tap(n, details.localPosition);
                }
              : null,
          onDoubleTapDown: dokunmaAktif
              ? (details) {
                  final n = _normalizeOffset(details.localPosition, size);
                  _doubleTap(n, details.localPosition);
                }
              : null,
          onLongPressEnd: dokunmaAktif
              ? (details) {
                  final n = _normalizeOffset(details.localPosition, size);
                  _longTap(n, details.localPosition);
                }
              : null,
          onPanStart: (details) {
            _swipeBaslangic = details.localPosition;
            _swipeSonKonum = details.localPosition;
            _swipeBaslangicZamani = DateTime.now();
          },
          onPanUpdate: (details) {
            _swipeSonKonum = details.localPosition;
          },
          onPanEnd: (details) {
            if (_swipeBaslangic == null) return;
            final endPos = _swipeSonKonum ??
                Offset(
                  (_swipeBaslangic!.dx +
                          details.velocity.pixelsPerSecond.dx * 0.1)
                      .clamp(0.0, size.width),
                  (_swipeBaslangic!.dy +
                          details.velocity.pixelsPerSecond.dy * 0.1)
                      .clamp(0.0, size.height),
                );
            final mesafe = (endPos - _swipeBaslangic!).distance;
            if (mesafe > 12) {
              final gecenSure = _swipeBaslangicZamani != null
                  ? DateTime.now().difference(_swipeBaslangicZamani!)
                  : const Duration(milliseconds: 250);
              _swipe(
                _normalizeOffset(_swipeBaslangic!, size),
                _normalizeOffset(endPos, size),
                gecenSure,
              );
            }
            _swipeBaslangic = null;
            _swipeSonKonum = null;
            _swipeBaslangicZamani = null;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              videoWidget,
              if (_sonDokunmaKonumu != null)
                Positioned(
                  left: _sonDokunmaKonumu!.dx - 22,
                  top: _sonDokunmaKonumu!.dy - 22,
                  child: IgnorePointer(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF4A90D9).withValues(alpha: 0.35),
                        border: Border.all(
                          color: Colors.white,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ─── Alt Parçalar ─────────────────────────────────────────────────────────────

class _UstBar extends StatelessWidget {
  final String? yasliIsmi;
  final int? pilSeviyesi;
  final bool sarjOluyor;
  final VideoKalitesi kalite;
  final int? pingMs;
  final VoidCallback onGeri;
  final VoidCallback onYenile;
  final VoidCallback onKaliteDegistir;

  const _UstBar({
    this.yasliIsmi,
    this.pilSeviyesi,
    this.sarjOluyor = false,
    required this.kalite,
    required this.pingMs,
    required this.onGeri,
    required this.onYenile,
    required this.onKaliteDegistir,
  });

  @override
  Widget build(BuildContext context) {
    final isHd = kalite == VideoKalitesi.hd;
    final baslik =
        (yasliIsmi != null && yasliIsmi!.isNotEmpty) ? yasliIsmi! : 'Uzaktan Kontrol';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0.85),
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
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    baslik,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (pilSeviyesi != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          sarjOluyor
                              ? Icons.battery_charging_full_rounded
                              : Icons.battery_std_rounded,
                          color: pilSeviyesi! < 20
                              ? const Color(0xFFE53935)
                              : const Color(0xFF4CAF50),
                          size: 13,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          '%$pilSeviyesi',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          // SD / HD Kalite Seçici
          GestureDetector(
            onTap: onKaliteDegistir,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isHd
                    ? const Color(0xFF4A90D9)
                    : Colors.white.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isHd ? 'HD' : 'SD',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded,
                color: Colors.white, size: 20),
            tooltip: 'Yeniden Bağlan',
            onPressed: onYenile,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: _CanliBadge(pingMs: pingMs),
          ),
        ],
      ),
    );
  }
}

class _CanliBadge extends StatefulWidget {
  final int? pingMs;
  const _CanliBadge({this.pingMs});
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
    final pingText = widget.pingMs != null ? ' ${widget.pingMs}ms' : '';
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
        Text(
          'CANLI$pingText',
          style: const TextStyle(
              color: Color(0xFF4CAF50),
              fontSize: 11,
              fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}

class _AracCubugu extends StatelessWidget {
  final KontrolModu mod;
  final TextEditingController klavyeController;
  final FocusNode klavyeFocus;
  final ValueChanged<KontrolModu> onModDegistir;
  final Future<void> Function(String) onSistemTusu;
  final Future<void> Function(double dx, double dy) onHizliKaydir;
  final VoidCallback onMetinGonder;

  const _AracCubugu({
    required this.mod,
    required this.klavyeController,
    required this.klavyeFocus,
    required this.onModDegistir,
    required this.onSistemTusu,
    required this.onHizliKaydir,
    required this.onMetinGonder,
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
            Colors.black.withValues(alpha: 0.92),
            Colors.transparent,
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mod == KontrolModu.klavye) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: klavyeController,
                    focusNode: klavyeFocus,
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                    onSubmitted: (_) => onMetinGonder(),
                    decoration: InputDecoration(
                      hintText: 'Yaşlının ekranındaki alana metin gönder...',
                      hintStyle: TextStyle(
                          color: Colors.white.withValues(alpha: 0.45),
                          fontSize: 13),
                      filled: true,
                      fillColor: const Color(0xFF16213E),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFF4A90D9),
                  ),
                  icon: const Icon(Icons.send_rounded,
                      color: Colors.white, size: 20),
                  onPressed: onMetinGonder,
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],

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
              const SizedBox(width: 8),
              _ModButonu(
                ikon: Icons.keyboard_alt_rounded,
                etiket: 'Klavye',
                aktif: mod == KontrolModu.klavye,
                onTap: () => onModDegistir(KontrolModu.klavye),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Sistem tuşları
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _SistemTusuButonu(
                  ikon: Icons.arrow_back_rounded,
                  etiket: 'Geri',
                  onTap: () => onSistemTusu('back'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.home_rounded,
                  etiket: 'Ana Ekran',
                  onTap: () => onSistemTusu('home'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.view_carousel_rounded,
                  etiket: 'Son Uyg.',
                  onTap: () => onSistemTusu('recents'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.notifications_none_rounded,
                  etiket: 'Bildirim',
                  onTap: () => onSistemTusu('notifications'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.tune_rounded,
                  etiket: 'Hızlı Ayar',
                  onTap: () => onSistemTusu('quick_settings'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.keyboard_arrow_up_rounded,
                  etiket: 'Yukarı',
                  onTap: () => onHizliKaydir(0.0, -0.35),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.keyboard_arrow_down_rounded,
                  etiket: 'Aşağı',
                  onTap: () => onHizliKaydir(0.0, 0.35),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.keyboard_arrow_left_rounded,
                  etiket: 'Sola',
                  onTap: () => onHizliKaydir(-0.35, 0.0),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.keyboard_arrow_right_rounded,
                  etiket: 'Sağa',
                  onTap: () => onHizliKaydir(0.35, 0.0),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.volume_up_rounded,
                  etiket: 'Ses +',
                  onTap: () => onSistemTusu('volume_up'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.volume_down_rounded,
                  etiket: 'Ses -',
                  onTap: () => onSistemTusu('volume_down'),
                ),
                const SizedBox(width: 12),
                _SistemTusuButonu(
                  ikon: Icons.lock_outline_rounded,
                  etiket: 'Kilitle',
                  onTap: () => onSistemTusu('lock_screen'),
                ),
              ],
            ),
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
            'Yaşlının ekranına otomatik bağlanılıyor',
            style: TextStyle(color: Color(0xFF888899), fontSize: 14),
          ),
        ],
      ),
    );
  }
}

class _BeklemeMesaji extends StatelessWidget {
  final VoidCallback onTekrarDene;
  const _BeklemeMesaji({required this.onTekrarDene});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.screen_share_outlined,
                color: Color(0xFF444466), size: 80),
            const SizedBox(height: 24),
            const Text(
              'Ekran Paylaşımı Başlatılıyor',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 8),
            const Text(
              'Yaşlı cihazdaki arka plan koruma servisine sinyal gönderildi.',
              style: TextStyle(color: Color(0xFF888899), fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4A90D9),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: onTekrarDene,
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              label: const Text(
                'Sinyali Yeniden Gönder',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
